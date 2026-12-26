// SPDX-License-Identifier: AGPL-3.0-only

use serde::{Deserialize, Serialize};

use crate::{Format, Fraction};

/// A place in a rendition, stored and sent as JSON (ADR-0009).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "lowercase")]
pub enum Position {
    /// A page of a CBZ or PDF.
    Page {
        /// The page number, from 0.
        index: u32,
    },
    /// A character in the text of an EPUB, never a place on the screen.
    Locator {
        /// The chapter file inside the EPUB.
        href: String,
        /// The number of the character divided by the length of the chapter.
        progression: Fraction,
        /// The text around the character. Missing only when the chapter has no text.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        text: Option<TextContext>,
        /// An EPUB CFI, if the reader supports it.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        cfi: Option<String>,
    },
    /// A moment in a recording.
    Time {
        /// Milliseconds from the start of the whole rendition, not of one file.
        ms: u64,
    },
}

impl Position {
    /// Whether this variant can describe a place in the given format.
    #[must_use]
    pub const fn fits(&self, format: Format) -> bool {
        match self {
            Self::Page { .. } => matches!(format, Format::Cbz | Format::Pdf),
            Self::Locator { .. } => matches!(format, Format::Epub),
            Self::Time { .. } => matches!(format, Format::Audio),
        }
    }
}

/// About 40 characters on each side of a place in the text.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TextContext {
    /// The text before the place.
    pub before: String,
    /// The text from the place on.
    pub after: String,
}

#[cfg(test)]
mod tests {
    use proptest::{option, prelude::*};
    use serde_json::json;

    use super::*;

    #[test]
    fn json_looks_as_the_adr_describes() {
        let locator = json!({
            "type": "locator",
            "href": "text/ch3.xhtml",
            "progression": 0.42,
            "text": { "before": "once upon ", "after": "a time" },
        });
        for example in [
            json!({ "type": "page", "index": 12 }),
            json!({ "type": "time", "ms": 734_000 }),
            locator,
        ] {
            let position: Position = serde_json::from_value(example.clone()).unwrap();
            assert_eq!(serde_json::to_value(position).unwrap(), example);
        }
    }

    #[test]
    fn malformed_json_is_rejected() {
        for text in [
            "",
            "{}",
            r#"{"type":"page"}"#,
            r#"{"type":"page","index":-1}"#,
            r#"{"type":"page","index":1.5}"#,
            r#"{"type":"scroll","index":1}"#,
            r#"{"type":"locator","href":"a.xhtml","progression":1.1}"#,
        ] {
            assert!(serde_json::from_str::<Position>(text).is_err(), "{text}");
        }
    }

    #[test]
    fn each_format_accepts_one_variant() {
        let page = Position::Page { index: 0 };
        let time = Position::Time { ms: 0 };
        let locator = Position::Locator {
            href: "a.xhtml".into(),
            progression: Fraction::try_from(0.0).unwrap(),
            text: None,
            cfi: None,
        };
        for (format, fitting) in [
            (Format::Cbz, &page),
            (Format::Pdf, &page),
            (Format::Epub, &locator),
            (Format::Audio, &time),
        ] {
            for position in [&page, &time, &locator] {
                assert_eq!(position.fits(format), position == fitting, "{format:?}");
            }
        }
    }

    fn any_position() -> impl Strategy<Value = Position> {
        let text = (".*", ".*").prop_map(|(before, after)| TextContext { before, after });
        prop_oneof![
            any::<u32>().prop_map(|index| Position::Page { index }),
            any::<u64>().prop_map(|ms| Position::Time { ms }),
            (".*", 0.0..=1.0, option::of(text), option::of(".*")).prop_map(
                |(href, progression, text, cfi)| Position::Locator {
                    href,
                    progression: Fraction::try_from(progression).unwrap(),
                    text,
                    cfi,
                }
            ),
        ]
    }

    proptest! {
        #[test]
        fn json_round_trip_keeps_the_place(position in any_position()) {
            let json = serde_json::to_string(&position).unwrap();
            prop_assert_eq!(serde_json::from_str::<Position>(&json).unwrap(), position);
        }

        #[test]
        fn any_text_is_read_without_a_panic(text in ".*") {
            let _ = serde_json::from_str::<Position>(&text);
        }
    }
}
