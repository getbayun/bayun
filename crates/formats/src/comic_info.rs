// SPDX-License-Identifier: AGPL-3.0-only

use std::fmt::Write;

use quick_xml::{Reader, escape::resolve_predefined_entity, events::Event};

/// What `ComicInfo.xml` says about a comic. An empty field means unknown.
///
/// The format: <https://anansi-project.github.io/docs/comicinfo/documentation>
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ComicInfo {
    /// The title of this comic, not of the series.
    pub title: Option<String>,
    /// The title of the series.
    pub series: Option<String>,
    /// The number in the series as text, for example "10.5".
    pub number: Option<String>,
    /// The number of a volume, or the number or year of a run of a US comic.
    pub volume: Option<i32>,
    /// The publisher.
    pub publisher: Option<String>,
    /// The language code.
    pub language: Option<String>,
    /// The date as precisely as it is known: "2012", "2012-03" or "2012-03-05".
    pub published: Option<String>,
    /// Whether the pages go from right to left.
    pub right_to_left: bool,
}

/// `ComicInfo.xml` can't be used. The comic itself can still be fine.
#[derive(Debug, thiserror::Error)]
#[non_exhaustive]
pub enum ComicInfoError {
    /// The file is larger than any real one.
    #[error("ComicInfo.xml is too large")]
    TooLarge,
    /// The file couldn't be unpacked.
    #[error("ComicInfo.xml can't be unpacked")]
    Unpack(#[source] std::io::Error),
    /// The text isn't UTF-8.
    #[error("ComicInfo.xml isn't UTF-8 text")]
    Encoding(#[from] std::str::Utf8Error),
    /// The text isn't valid XML.
    #[error("ComicInfo.xml isn't valid XML")]
    Xml(#[from] quick_xml::Error),
    /// The XML ends too early or describes something else.
    #[error("ComicInfo.xml doesn't hold a complete ComicInfo element")]
    NotComicInfo,
}

impl ComicInfo {
    /// Reads the contents of `ComicInfo.xml`.
    pub(crate) fn parse(bytes: &[u8]) -> Result<Self, ComicInfoError> {
        let text = std::str::from_utf8(bytes)?;
        let mut reader = Reader::from_str(text.trim_start_matches('\u{feff}'));
        reader.config_mut().expand_empty_elements = true;

        let mut fields = Fields::default();
        let mut open: Vec<String> = Vec::new();
        let mut value = String::new();
        let mut found = false;
        loop {
            match reader.read_event()? {
                Event::Start(element) => {
                    open.push(element.local_name().as_ref().to_owned());
                    found |= open == ["ComicInfo"];
                    value.clear();
                }
                Event::Text(text) => value.push_str(&text.xml10_content()),
                Event::CData(text) => value.push_str(&text.xml10_content()),
                Event::GeneralRef(entity) => {
                    if let Some(character) = entity.resolve_char_ref()? {
                        value.push(character);
                    } else if let Some(text) = resolve_predefined_entity(&entity) {
                        value.push_str(text);
                    }
                }
                Event::End(_) => {
                    if let [root, field] = open.as_slice()
                        && root == "ComicInfo"
                    {
                        fields.set(field, value.trim());
                    }
                    open.pop();
                    value.clear();
                }
                Event::Eof => break,
                Event::Empty(_)
                | Event::Comment(_)
                | Event::Decl(_)
                | Event::PI(_)
                | Event::DocType(_) => {}
            }
        }
        if found && open.is_empty() {
            Ok(fields.into_comic_info())
        } else {
            Err(ComicInfoError::NotComicInfo)
        }
    }
}

/// The fields as they are read, before the parts of the date are joined.
#[derive(Default)]
struct Fields {
    info: ComicInfo,
    year: Option<u16>,
    month: Option<u8>,
    day: Option<u8>,
}

impl Fields {
    fn set(&mut self, field: &str, value: &str) {
        // The schema uses empty text for unknown values, and -1 only where the
        // field is a whole number. `Number` is text, and -1 is a real issue.
        if value.is_empty() {
            return;
        }
        let text = || Some(value.to_owned());
        match field {
            "Title" => self.info.title = text(),
            "Series" => self.info.series = text(),
            "Number" => self.info.number = text(),
            "Volume" => self.info.volume = value.parse().ok().filter(|volume| *volume >= 0),
            "Publisher" => self.info.publisher = text(),
            "LanguageISO" => self.info.language = text(),
            "Manga" => self.info.right_to_left = value == "YesAndRightToLeft",
            "Year" => self.year = value.parse().ok().filter(|year| (1..=9999).contains(year)),
            "Month" => self.month = value.parse().ok().filter(|month| (1..=12).contains(month)),
            "Day" => self.day = value.parse().ok().filter(|day| (1..=31).contains(day)),
            _ => {}
        }
    }

    fn into_comic_info(self) -> ComicInfo {
        let published = self.year.map(|year| {
            let mut date = format!("{year:04}");
            for part in [self.month, self.month.and(self.day)].into_iter().flatten() {
                // Writing to a string can't fail.
                let _ = write!(date, "-{part:02}");
            }
            date
        });
        ComicInfo {
            published,
            ..self.info
        }
    }
}

#[cfg(test)]
mod tests {
    use proptest::prelude::*;

    use super::*;

    fn parse(fields: &str) -> ComicInfo {
        let xml = format!("<?xml version=\"1.0\"?>\n<ComicInfo>{fields}</ComicInfo>");
        ComicInfo::parse(xml.as_bytes()).unwrap()
    }

    #[test]
    fn known_fields_are_read() {
        let info = parse(
            "<Title>Tom &amp; Kot &#x142;</Title><Series><![CDATA[Senvar <1>]]></Series>
             <Number>10.5</Number><Volume>3</Volume><Publisher> Example Press </Publisher>
             <LanguageISO>pl</LanguageISO><Year>2012</Year><Month>3</Month><Day>5</Day>
             <Manga>YesAndRightToLeft</Manga>
             <Pages><Page Image=\"0\"/><Page><Title>not this one</Title></Page></Pages>",
        );
        let expected = ComicInfo {
            title: Some("Tom & Kot ł".into()),
            series: Some("Senvar <1>".into()),
            number: Some("10.5".into()),
            volume: Some(3),
            publisher: Some("Example Press".into()),
            language: Some("pl".into()),
            published: Some("2012-03-05".into()),
            right_to_left: true,
        };
        assert_eq!(info, expected);
    }

    #[test]
    fn default_values_of_the_schema_mean_unknown() {
        let info = parse(
            "<Title/><Series></Series><Number> </Number><Volume>-1</Volume>
             <Year>-1</Year><Month>4</Month><Manga>Unknown</Manga>",
        );
        assert_eq!(info, ComicInfo::default());
    }

    #[test]
    fn a_number_is_kept_as_written() {
        for number in ["-1", "0", "13½", "1,000,000", "A", "π", "?", "NaN", "∞"] {
            let info = parse(&format!("<Number>{number}</Number>"));
            assert_eq!(info.number.as_deref(), Some(number));
        }
    }

    #[test]
    fn a_date_is_as_precise_as_the_data() {
        for (fields, published) in [
            ("<Year>2012</Year>", "2012"),
            ("<Year>2012</Year><Month>11</Month>", "2012-11"),
            ("<Year>2012</Year><Day>5</Day>", "2012"),
            ("<Year>2012</Year><Month>13</Month><Day>5</Day>", "2012"),
        ] {
            assert_eq!(parse(fields).published.as_deref(), Some(published));
        }
    }

    #[test]
    fn a_byte_order_mark_and_a_namespace_are_accepted() {
        let xml = "\u{feff}<ComicInfo xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">\
                   <Title>A</Title></ComicInfo>";
        let info = ComicInfo::parse(xml.as_bytes()).unwrap();
        assert_eq!(info.title.as_deref(), Some("A"));
    }

    #[test]
    fn unusable_files_are_rejected() {
        for xml in [
            "",
            "text",
            "<Other><Title>A</Title></Other>",
            "<ComicInfo><Title>A</Title>",
            "<ComicInfo><Title>A</Series></ComicInfo>",
        ] {
            assert!(ComicInfo::parse(xml.as_bytes()).is_err(), "{xml}");
        }
        assert!(matches!(
            ComicInfo::parse(b"<ComicInfo>\xff\xfe</ComicInfo>"),
            Err(ComicInfoError::Encoding(_))
        ));
    }

    proptest! {
        #[test]
        fn any_bytes_are_read_without_a_panic(bytes: Vec<u8>) {
            let _ = ComicInfo::parse(&bytes);
        }

        #[test]
        fn any_markup_is_read_without_a_panic(
            parts in prop::collection::vec("<ComicInfo>|</ComicInfo>|<Year>|</Year>|<|&|&#0;|.", 0..12)
        ) {
            let _ = ComicInfo::parse(parts.concat().as_bytes());
        }
    }
}
