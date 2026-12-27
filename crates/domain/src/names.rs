// SPDX-License-Identifier: AGPL-3.0-only

//! What a folder and the names of its files say about a series (ADR-0065,
//! ADR-0067, ADR-0068).
//!
//! The folder already decided which files belong together. Names are messy, so
//! anything ambiguous is left empty instead of guessed.

use std::{
    collections::{HashMap, HashSet},
    fmt::Write,
    ops::RangeInclusive,
};

use unicode_normalization::{UnicodeNormalization, char::is_combining_mark};

use crate::CoverageUnit;

/// Numbers in this range are taken for years.
const YEARS: RangeInclusive<u32> = 1900..=2100;
const CHAPTER_MARKERS: [&str; 4] = ["chapter", "ch.", "ch", "c"];
const NUMBER_MARKERS: [&str; 5] = ["no.", "no", "nr.", "nr", "#"];
const VOLUME_MARKERS: [&str; 5] = ["volume", "vol.", "vol", "v.", "v"];
/// Beginnings of tags that describe a scan. Text in such brackets is never in a title.
const SCAN_TAGS: [&str; 7] = [
    "digital",
    "c2c",
    "scan",
    "fixed",
    "omnibus",
    "colored",
    "colorized",
];

/// A number in a series or a publication line.
#[derive(Debug, Clone, PartialEq)]
pub struct SequenceNumber {
    /// The number as printed, for example "10.5" or "Special".
    pub text: String,
    /// The number to sort by, if it has one.
    pub sort: Option<f64>,
}

impl SequenceNumber {
    /// Reads a number that a person or a file states. Text that isn't one is kept, such as
    /// "Special".
    #[must_use]
    pub fn read(text: &str) -> Self {
        parse_signed_number(text).unwrap_or_else(|| Self {
            text: text.to_owned(),
            sort: None,
        })
    }
}

/// A comic in a folder: its name and what its metadata says.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ComicFile {
    /// The file name without the extension.
    pub name: String,
    /// The title of the series from the metadata.
    pub series: Option<String>,
    /// The number from the metadata.
    pub number: Option<String>,
    /// The volume from the metadata, which can also be a year.
    pub volume: Option<i32>,
    /// Whether the file is gone. It can still be an older revision of another
    /// one, but it says nothing about the series.
    pub is_missing: bool,
}

/// What the files of one folder say together.
#[derive(Debug, Clone, PartialEq)]
pub struct FolderSeries {
    /// The title of the series.
    pub title: String,
    /// One entry for each file, in the order they were given.
    pub comics: Vec<ComicInFolder>,
}

/// The place of a comic among the others in its folder.
#[derive(Debug, Clone, PartialEq)]
pub struct ComicInFolder {
    /// The number, unless it is unknown or ambiguous.
    pub number: Option<SequenceNumber>,
    /// What the number counts, if it is known.
    pub unit: Option<CoverageUnit>,
    /// The only year in brackets in the file name.
    pub year: Option<String>,
    /// Whether the name has a number without a marker, although other files in the
    /// folder are marked as chapters.
    pub lacks_marker: bool,
    /// The index of a newer revision of the same scan, which is shown instead.
    pub replaced_by: Option<usize>,
}

/// Reads the title and the numbers of a series from its folder and files.
#[must_use]
pub fn read_folder(folder: &str, files: &[ComicFile]) -> FolderSeries {
    let folder_words = lowercase_words(&split_brackets(folder).0);
    let title_words = title_with_number(files, &folder_words);
    let names: Vec<Name> = files
        .iter()
        .map(|file| Name::parse(&file.name, &folder_words, &title_words))
        .collect();
    let replaced_by = newer_revisions(files, &names);

    let present: Vec<usize> = (0..files.len())
        .filter(|&index| !files[index].is_missing)
        .collect();
    let has_chapters = present
        .iter()
        .any(|&index| names[index].unit == Some(CoverageUnit::Chapter));
    let mut numbers: Vec<_> = files
        .iter()
        .zip(&names)
        .map(|(file, name)| number_with_unit(file, name, has_chapters))
        .collect();
    if has_chapters
        || (present.iter().all(|&index| {
            let number = numbers[index].as_ref();
            number.is_none_or(|(_, unit)| *unit == Some(CoverageUnit::Volume))
        }) && are_distinct_volumes(&names, &present, &replaced_by))
    {
        for (number, name) in numbers.iter_mut().zip(&names) {
            if number.is_none() {
                let volume = name.lone_volume.clone();
                *number = volume.map(|volume| (volume, Some(CoverageUnit::Volume)));
            }
        }
    }

    let title = metadata_title(present.iter().map(|&index| &files[index]))
        .or_else(|| longer_title(present.iter().map(|&index| &names[index]), &folder_words))
        .unwrap_or_else(|| folder_title(folder));
    let comics = numbers
        .into_iter()
        .zip(replaced_by)
        .zip(names)
        .map(|((number, replaced_by), name)| {
            let (number, unit) = number.unzip();
            ComicInFolder {
                number,
                unit: unit.flatten(),
                year: name.year,
                lacks_marker: has_chapters && name.has_plain_number,
                replaced_by,
            }
        })
        .collect();
    FolderSeries { title, comics }
}

/// Text that sorts titles in natural order when it is compared as plain text:
/// "Senvar 2" before "Senvar 10", and "Übung" among the titles with "U".
/// Punctuation at the beginning doesn't count, unless there is nothing else.
#[must_use]
pub fn sort_key(title: &str) -> String {
    let lowercase = without_accents(&title.to_lowercase());
    let mut key = String::with_capacity(lowercase.len() + 10);
    let mut rest = lowercase.trim_start_matches(|character: char| !character.is_alphanumeric());
    if rest.is_empty() {
        rest = &lowercase;
    }
    while let Some(start) = rest.find(|character: char| character.is_ascii_digit()) {
        let (text, from_digits) = rest.split_at(start);
        let end = from_digits
            .find(|character: char| !character.is_ascii_digit())
            .unwrap_or(from_digits.len());
        let (digits, after) = from_digits.split_at(end);
        key.push_str(text);
        // shortcut: numbers above ten digits sort by their first digits, pad more
        // if a real title ever needs it
        // Writing to a string can't fail.
        let _ = write!(key, "{:0>10}", digits.trim_start_matches('0'));
        rest = after;
    }
    key.push_str(rest);
    key
}

/// Text for finding a title however it is written: "Moon-Lantern", "moon lantern" and
/// "MOONLANTERN" are the same, and so are "Übung" and "ubung" (ADR-0076). A title made
/// only of punctuation keeps it.
#[must_use]
pub fn search_key(title: &str) -> String {
    // Full-width and half-width characters become normal ones first.
    let normal: String = title.nfkc().collect();
    let plain = without_accents(&normal.to_lowercase());
    let key: String = plain
        .chars()
        .filter(|character| character.is_alphanumeric() || is_combining_mark(*character))
        .collect();
    if key.is_empty() {
        plain.trim().to_owned()
    } else {
        key
    }
}

/// A file name taken apart.
#[derive(Debug)]
struct Name {
    /// The only number that can be the number in the series.
    number: Option<SequenceNumber>,
    /// What the number counts, when its marker says it.
    unit: Option<CoverageUnit>,
    /// Whether the number has no marker at all.
    has_plain_number: bool,
    /// The only year in brackets.
    year: Option<String>,
    /// The volume, when the name has one volume and no other number.
    lone_volume: Option<SequenceNumber>,
    /// The text before the number or volume.
    title: Option<String>,
    revision: Option<Revision>,
    /// The name without the revision. Files that share it are the same comic.
    without_revision: String,
}

/// A version of a scan, such as `r2`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Revision {
    marker: char,
    number: u32,
}

/// A number found in a name, with the words it takes.
struct Found {
    meaning: Meaning,
    first_word: usize,
    last_word: usize,
}

enum Meaning {
    Plain(SequenceNumber),
    Marked(SequenceNumber),
    Chapter(SequenceNumber),
    Volume(SequenceNumber),
    Revision(Revision),
}

impl Name {
    /// The words of the folder and of the title are left out from the beginning.
    fn parse(name: &str, folder_words: &[String], title_words: &[String]) -> Self {
        let (plain, tags) = split_brackets(name);
        let words: Vec<&str> = words(&plain).collect();
        let lowercase = lowercase_words(&plain);
        let in_title = [folder_words, title_words]
            .into_iter()
            .filter(|title| lowercase.starts_with(title))
            .map(<[String]>::len)
            .fold(0, usize::max);
        let found = find_numbers(&words, &lowercase, in_title);

        let with_meaning = |matches: fn(&Meaning) -> bool| -> Vec<&Found> {
            found
                .iter()
                .filter(|found| matches(&found.meaning))
                .collect()
        };
        // The first marked number counts, the later ones belong to a subtitle.
        let marked = found
            .iter()
            .find(|found| matches!(found.meaning, Meaning::Marked(_) | Meaning::Chapter(_)));
        let plain = with_meaning(|meaning| matches!(meaning, Meaning::Plain(_)));
        let volumes = with_meaning(|meaning| matches!(meaning, Meaning::Volume(_)));
        let has_word_between = |first: &Found, second: &Found| {
            lowercase[first.last_word + 1..second.first_word]
                .iter()
                .any(|word| word.contains(char::is_alphabetic))
        };
        let certain_volume = volumes.first().copied().filter(|volume| {
            let is_followed_by_number = plain.iter().any(|plain| {
                plain.first_word > volume.last_word && !has_word_between(volume, plain)
            });
            match marked {
                // Several chapters in one file make a volume.
                // With one digit after them, it is a version of the scan.
                Some(marked) => {
                    marked.is_range()
                        && (volume.first_word < marked.first_word
                            || is_certain_volume(&lowercase[volume.last_word]))
                }
                None => is_certain_volume(&lowercase[volume.last_word]) && !is_followed_by_number,
            }
        });
        let chosen = certain_volume.or(marked).or_else(|| only(&plain));
        let lone_volume = only(&volumes).filter(|_| marked.is_none() && plain.is_empty());

        let anchor = chosen.or(lone_volume);
        let title = anchor.map(|anchor| {
            let end = volumes
                .iter()
                .map(|volume| volume.first_word)
                .fold(anchor.first_word, usize::min);
            words[..end]
                .join(" ")
                .trim_end_matches([' ', '-', '–', ',', ':'])
                .to_owned()
        });
        let (revision, revision_word) = anchor.map_or((None, None), |anchor| {
            find_revision(&found, anchor, &lowercase, &tags)
        });

        let mut parts: Vec<&str> = lowercase
            .iter()
            .enumerate()
            .filter(|(index, _)| Some(*index) != revision_word)
            .map(|(_, word)| word.as_str())
            .collect();
        parts.extend(
            tags.iter()
                .filter(|tag| revision_word.is_some() || parse_revision_tag(tag, true).is_none())
                .map(String::as_str),
        );
        Self {
            number: chosen.and_then(Found::number),
            unit: chosen.and_then(|found| match found.meaning {
                Meaning::Chapter(_) => Some(CoverageUnit::Chapter),
                Meaning::Volume(_) => Some(CoverageUnit::Volume),
                _ => None,
            }),
            has_plain_number: chosen
                .is_some_and(|found| matches!(found.meaning, Meaning::Plain(_))),
            year: only_year(&tags),
            lone_volume: lone_volume.and_then(Found::number),
            title,
            revision,
            without_revision: parts.join(" "),
        }
    }
}

impl Found {
    /// Whether it is a range, such as `c012-018`.
    fn is_range(&self) -> bool {
        let number = self.number();
        number.is_some_and(|number| number.text.trim_start_matches('-').contains('-'))
    }

    fn is_marked(&self) -> bool {
        matches!(
            self.meaning,
            Meaning::Marked(_) | Meaning::Chapter(_) | Meaning::Volume(_)
        )
    }

    fn number(&self) -> Option<SequenceNumber> {
        match &self.meaning {
            Meaning::Plain(number)
            | Meaning::Marked(number)
            | Meaning::Chapter(number)
            | Meaning::Volume(number) => Some(number.clone()),
            Meaning::Revision(_) => None,
        }
    }
}

fn only<'a>(matching: &[&'a Found]) -> Option<&'a Found> {
    match matching {
        [found] => Some(found),
        _ => None,
    }
}

/// The last revision marker after the number, and its word if it isn't in brackets.
fn find_revision(
    found: &[Found],
    anchor: &Found,
    words: &[String],
    tags: &[String],
) -> (Option<Revision>, Option<usize>) {
    let after_a_number = !matches!(anchor.meaning, Meaning::Volume(_));
    let in_words = found
        .iter()
        .rev()
        .filter(|found| found.first_word > anchor.last_word)
        .find_map(|found| {
            let revision = match &found.meaning {
                Meaning::Revision(revision) => *revision,
                Meaning::Volume(_) => parse_revision(&words[found.first_word], after_a_number)?,
                _ => return None,
            };
            // Only a marker in one word, such as `v2`, can be left out of the name.
            (found.first_word == found.last_word).then_some((revision, found.first_word))
        });
    if let Some((revision, word)) = in_words {
        return (Some(revision), Some(word));
    }
    let in_tags = tags
        .iter()
        .rev()
        .find_map(|tag| parse_revision_tag(tag, after_a_number));
    (in_tags, None)
}

/// In brackets, the first revision can have no digit, as in `(f)`.
fn parse_revision_tag(tag: &str, allow_volume: bool) -> Option<Revision> {
    match tag {
        "r" | "f" => parse_revision(&format!("{tag}1"), false),
        _ => parse_revision(tag, allow_volume),
    }
}

fn parse_revision(word: &str, allow_volume: bool) -> Option<Revision> {
    let marker = word.chars().next()?;
    let is_marker =
        matches!(marker, 'r' | 'f') || (allow_volume && marker == 'v' && !is_certain_volume(word));
    let digits = word.get(1..).filter(|_| is_marker)?;
    let only_digits = digits.bytes().all(|byte| byte.is_ascii_digit());
    let number = digits.parse().ok().filter(|_| only_digits)?;
    Some(Revision { marker, number })
}

/// The beginning of the names up to a number that belongs to the title, as in
/// "Level 99 Cook v01". Such a number has an ordinary word and then a marked number
/// or a volume after it. It isn't in the title when the files count with it, or
/// when a name without the volume shows that `v2` is only a revision.
fn title_with_number(files: &[ComicFile], folder_words: &[String]) -> Vec<String> {
    let names: Vec<(Vec<String>, Vec<Found>)> = files
        .iter()
        .filter(|file| !file.is_missing)
        .map(|file| {
            let plain = split_brackets(&file.name).0;
            let lowercase = lowercase_words(&plain);
            let original: Vec<&str> = words(&plain).collect();
            let in_folder = if lowercase.starts_with(folder_words) {
                folder_words.len()
            } else {
                0
            };
            let found = find_numbers(&original, &lowercase, in_folder);
            (lowercase, found)
        })
        .collect();
    let mut checked = HashSet::new();
    let mut longest: &[String] = &[];
    for (words, found) in &names {
        for (index, number) in found.iter().enumerate() {
            let title = &words[..=number.last_word];
            let Some(marker) = found[index + 1..].iter().find(|found| found.is_marked()) else {
                break;
            };
            // Most files share one title, so it is compared with all names only once.
            if title.len() > longest.len()
                && can_be_in_title(words, &found[..=index], marker)
                && checked.insert((title.len(), &words[..marker.first_word]))
                && is_shared_title(&names, words, &found[..=index], marker)
            {
                longest = title;
            }
        }
    }
    longest.to_vec()
}

/// Whether the last of the numbers looks like a part of the title. `marker` is the
/// marked number or the volume after it.
fn can_be_in_title(words: &[String], numbers: &[Found], marker: &Found) -> bool {
    let Some(number) = numbers.last() else {
        return false;
    };
    let is_ordinary = |word: &String| word != "of" && word.contains(char::is_alphabetic);
    let has_word_after = words[number.last_word + 1..marker.first_word]
        .iter()
        .any(is_ordinary);
    match &number.meaning {
        // Nothing is numbered with a fraction alone, so "Senvar ½ v01" is a volume.
        Meaning::Plain(plain) => has_word_after || ["¼", "½", "¾"].contains(&&*plain.text),
        // Scans mark chapters with `c`. The full word can be in a title.
        Meaning::Chapter(_) => has_word_after && words[number.first_word] == "chapter",
        Meaning::Marked(_) | Meaning::Volume(_) | Meaning::Revision(_) => false,
    }
}

/// Whether the other names agree that the last of the numbers is in the title.
fn is_shared_title(
    names: &[(Vec<String>, Vec<Found>)],
    words: &[String],
    numbers: &[Found],
    marker: &Found,
) -> bool {
    let Some(number) = numbers.last() else {
        return false;
    };
    let title = &words[..=number.last_word];
    let before = &words[..number.first_word];
    let before_marker = &words[..marker.first_word];
    let counts_or_revises = names.iter().any(|(other, found)| {
        let has_other_number = other.starts_with(before)
            && !other.starts_with(title)
            && found.iter().any(|found| found.first_word == before.len());
        has_other_number || other[..] == *before_marker
    });
    if counts_or_revises || !numbers.iter().any(Found::is_marked) {
        return !counts_or_revises;
    }
    // "Chapter 2" usually is the number, so every numbered file has to repeat it, and
    // the volumes or chapters after it have to differ.
    names
        .iter()
        .all(|(other, found)| found.is_empty() || other.starts_with(title))
        && names.iter().any(|(other, _)| {
            other.starts_with(before_marker) && !other.starts_with(&words[..=marker.last_word])
        })
}

/// Reads the numbers after the title. The title is skipped first, because its last
/// word can look like a marker, as in "V 01".
fn find_numbers(original: &[&str], words: &[String], title_length: usize) -> Vec<Found> {
    let mut found = Vec::new();
    let mut index = title_length;
    let in_brackets = words_in_brackets(words);
    while index < words.len() {
        if in_brackets[index] {
            index += 1;
            continue;
        }
        let next = words
            .get(index + 1)
            .and_then(|word| parse_signed_number(word));
        let word =
            read_word(&words[index]).or_else(|| read_symbol(original[index]).map(Meaning::Marked));
        let (meaning, length) = match (word, next) {
            (Some(meaning), _) => (Some(meaning), 1),
            // The total in "3 of 6".
            (None, Some(_)) if words[index] == "of" => (None, 2),
            (None, Some(number)) if CHAPTER_MARKERS.contains(&words[index].as_str()) => {
                (Some(Meaning::Chapter(number)), 2)
            }
            (None, Some(number)) if NUMBER_MARKERS.contains(&words[index].as_str()) => {
                (Some(Meaning::Marked(number)), 2)
            }
            (None, Some(number)) if VOLUME_MARKERS.contains(&words[index].as_str()) => {
                (Some(Meaning::Volume(number)), 2)
            }
            _ => (None, 1),
        };
        if let Some(meaning) = meaning {
            found.push(Found {
                meaning,
                first_word: index,
                last_word: index + length - 1,
            });
        }
        index += length;
    }
    found
}

/// The meaning of a word that holds a number, such as `12`, `#12`, `c012` or `v2`.
/// A tag such as `c2c` isn't one.
fn read_word(word: &str) -> Option<Meaning> {
    if let Some(number) = parse_signed_number(word) {
        let is_year = word.parse().is_ok_and(|number| YEARS.contains(&number));
        return (!is_year).then_some(Meaning::Plain(number));
    }
    let after = |markers: &[&str]| {
        markers.iter().find_map(|marker| {
            let number = word.strip_prefix(marker)?;
            parse_number(number)
                .or_else(|| parse_range(number))
                .or_else(|| parse_extra(number))
        })
    };
    after(&NUMBER_MARKERS)
        .or_else(|| parse_signed_number(word.strip_prefix('#')?))
        .map(Meaning::Marked)
        .or_else(|| after(&CHAPTER_MARKERS).map(Meaning::Chapter))
        .or_else(|| after(&VOLUME_MARKERS).map(Meaning::Volume))
        .or_else(|| parse_revision(word, false).map(Meaning::Revision))
}

/// Reads a number that isn't one, such as `#A`, `#π` or `#NaN`. Longer texts are
/// more likely ordinary tags.
/// Whether a word such as `v05` can only be a volume. With one digit it can also be a
/// run of the series or a version of the scan. A year is a run.
fn is_certain_volume(word: &str) -> bool {
    let digits = word.trim_start_matches(|character: char| !character.is_ascii_digit());
    let length = digits.bytes().take_while(u8::is_ascii_digit).count();
    length > 1 && !is_year(digits)
}

/// Reads "01-02", which is sorted by its first number.
fn parse_range(text: &str) -> Option<SequenceNumber> {
    let (first, last) = text.split_once('-')?;
    let (first, last) = (parse_number(first)?, parse_number(last)?);
    (first.sort < last.sort).then(|| SequenceNumber {
        text: format!("{}-{}", first.text, last.text),
        sort: first.sort,
    })
}

/// Reads "017x1", the first extra of chapter 17. It is sorted right after it, before
/// "17.1".
fn parse_extra(text: &str) -> Option<SequenceNumber> {
    let (chapter, extra) = text.split_once('x')?;
    let chapter = parse_number(chapter)?;
    let extra: u8 = extra.parse().ok()?;
    Some(SequenceNumber {
        text: format!("{}x{extra}", chapter.text),
        sort: chapter.sort.map(|sort| sort + f64::from(extra) / 10_000.0),
    })
}

fn read_symbol(word: &str) -> Option<SequenceNumber> {
    let text = word.strip_prefix('#')?.trim_end_matches([',', ';', ':']);
    (1..=3)
        .contains(&text.chars().count())
        .then(|| SequenceNumber {
            text: text.to_owned(),
            sort: None,
        })
}

/// Reads a number that can have a minus, such as "-1".
fn parse_signed_number(text: &str) -> Option<SequenceNumber> {
    let Some(digits) = text.strip_prefix(['-', '\u{2212}']) else {
        return parse_number(text);
    };
    let number = parse_number(digits)?;
    Some(SequenceNumber {
        text: format!("-{}", number.text),
        sort: number.sort.map(|sort| -sort),
    })
}

/// Reads "007", "10.5", "13½" or "1,000,000". Longer numbers are identifiers, not
/// numbers of comics.
fn parse_number(text: &str) -> Option<SequenceNumber> {
    let is_number = |text: &str| {
        (1..=9).contains(&text.len()) && text.bytes().all(|byte| byte.is_ascii_digit())
    };
    let vulgar = [('¼', "25"), ('½', "5"), ('¾', "75")]
        .into_iter()
        .find_map(|(sign, decimals)| Some((text.strip_suffix(sign)?, sign, decimals)));
    let (whole, ending, decimals) = if let Some((whole, sign, decimals)) = vulgar {
        (whole, sign.to_string(), decimals)
    } else if let Some((whole, decimals)) = text.split_once('.') {
        (whole, format!(".{decimals}"), decimals)
    } else {
        (text, String::new(), "0")
    };
    let mut thousands = whole.split(',');
    let first = thousands.next()?;
    let has_thousands = first.len() <= 3 && thousands.all(|digits| digits.len() == 3);
    let digits = if has_thousands {
        whole.replace(',', "")
    } else {
        whole.to_owned()
    };
    let is_only_fraction = whole.is_empty() && vulgar.is_some();
    if !(is_only_fraction || is_number(&digits)) || !is_number(decimals) {
        return None;
    }
    let whole = match whole.trim_start_matches('0') {
        "" if !is_only_fraction => "0",
        whole => whole,
    };
    Some(SequenceNumber {
        text: format!("{whole}{ending}"),
        sort: format!("0{digits}.{decimals}").parse().ok(),
    })
}

/// The number of a comic, except for a lone volume in the name, which depends on
/// the other files.
fn number_with_unit(
    file: &ComicFile,
    name: &Name,
    has_chapters: bool,
) -> Option<(SequenceNumber, Option<CoverageUnit>)> {
    if let Some(number) = metadata_number(file) {
        // The metadata doesn't say what it counts, but the name may.
        let unit = if name.number.as_ref() == Some(&number) {
            name.unit
        } else if name.lone_volume.as_ref() == Some(&number) {
            Some(CoverageUnit::Volume)
        } else {
            None
        };
        return Some((number, unit));
    }
    let in_name = name.number.clone().map(|number| (number, name.unit));
    let volume = metadata_volume(file).map(|volume| (volume, Some(CoverageUnit::Volume)));
    // Next to marked chapters, a number alone is most likely a chapter too.
    if name.unit == Some(CoverageUnit::Chapter) || (has_chapters && name.has_plain_number) {
        in_name
    } else {
        volume.or(in_name)
    }
}

fn metadata_number(file: &ComicFile) -> Option<SequenceNumber> {
    Some(SequenceNumber::read(file.number.as_ref()?))
}

fn metadata_volume(file: &ComicFile) -> Option<SequenceNumber> {
    let volume = u32::try_from(file.volume?).ok()?;
    (!YEARS.contains(&volume)).then(|| SequenceNumber {
        text: volume.to_string(),
        sort: Some(volume.into()),
    })
}

/// The revisions of one comic whose order is known.
#[derive(Default)]
struct Revisions {
    marker: Option<char>,
    numbers: HashSet<Option<u32>>,
}

impl Revisions {
    /// Adds a revision, unless it has another marker or a number that is taken.
    fn accepts(&mut self, revision: Option<Revision>) -> bool {
        let marker = revision.map(|revision| revision.marker);
        let number = revision.map(|revision| revision.number);
        let same_marker = self.marker.is_none() || marker.is_none() || self.marker == marker;
        let is_accepted = same_marker && !self.numbers.contains(&number);
        if is_accepted {
            self.marker = self.marker.or(marker);
            self.numbers.insert(number);
        }
        is_accepted
    }
}

/// For each file, the newest revision of the same comic that is still there, if
/// it is another file.
fn newer_revisions(files: &[ComicFile], names: &[Name]) -> Vec<Option<usize>> {
    let mut groups: HashMap<&str, Vec<usize>> = HashMap::new();
    for (index, name) in names.iter().enumerate() {
        groups
            .entry(&name.without_revision)
            .or_default()
            .push(index);
    }
    let mut replaced_by = vec![None; names.len()];
    for group in groups.into_values() {
        let (missing, present): (Vec<_>, Vec<_>) = group
            .into_iter()
            .partition(|&index| files[index].is_missing);
        // The order of `r2` and `f1`, or of two equal revisions, isn't known. Files
        // that are gone don't cause such a doubt, they only stay out of it.
        let mut comic = Revisions::default();
        if !present
            .iter()
            .all(|&index| comic.accepts(names[index].revision))
        {
            continue;
        }
        let number = |index: &&usize| names[**index].revision.map(|revision| revision.number);
        let Some(&newest) = present.iter().max_by_key(number) else {
            continue;
        };
        let older = missing
            .into_iter()
            .filter(|&index| comic.accepts(names[index].revision));
        for index in older.chain(present.iter().copied()) {
            if index != newest {
                replaced_by[index] = Some(newest);
            }
        }
    }
    replaced_by
}

/// `v01`, `v02` are volumes only when they are the only number in every file and
/// all differ. In comics they often mean something else.
fn are_distinct_volumes(names: &[Name], present: &[usize], replaced_by: &[Option<usize>]) -> bool {
    let volumes: Option<Vec<f64>> = present
        .iter()
        .filter(|&&index| replaced_by[index].is_none())
        .map(|&index| names[index].lone_volume.as_ref()?.sort)
        .collect();
    let Some(mut volumes) = volumes else {
        return false;
    };
    volumes.sort_unstable_by(f64::total_cmp);
    volumes.len() > 1 && volumes.windows(2).all(|pair| pair[0] < pair[1])
}

fn metadata_title<'a>(files: impl Iterator<Item = &'a ComicFile>) -> Option<String> {
    let mut titles = files.filter_map(|file| file.series.as_ref());
    let first = titles.next()?;
    titles.all(|title| title == first).then(|| first.clone())
}

/// The title from the files when it is the folder's name with something added.
/// People shorten folder names, because Windows limits the length of a path.
fn longer_title<'a>(
    mut names: impl Iterator<Item = &'a Name>,
    folder_words: &[String],
) -> Option<String> {
    let first = names.next()?.title.as_ref()?;
    let title = lowercase_words(first);
    let is_longer = !folder_words.is_empty()
        && title.len() > folder_words.len()
        && title.starts_with(folder_words);
    let is_shared = names.all(|name| {
        name.title
            .as_ref()
            .is_some_and(|other| lowercase_words(other) == title)
    });
    (is_longer && is_shared).then(|| first.clone())
}

/// The folder's name without tags. A year in brackets stays, because it tells
/// apart series with the same title. A range gives its first year.
fn folder_title(folder: &str) -> String {
    let (plain, tags) = split_brackets(folder);
    let mut title = words(&plain).collect::<Vec<_>>().join(" ");
    if title.is_empty() {
        return folder.trim().to_owned();
    }
    for year in tags.iter().filter_map(|tag| first_year(tag)) {
        let _ = write!(title, " ({year})");
    }
    title
}

/// Whether text in brackets is a part of the title: tags stand at the end, so text of
/// the title follows it. `before` has no tags any more.
fn is_in_title(before: &str, tag: &str, after: &str) -> bool {
    let read = |word: &str| read_word(&word.to_lowercase());
    let is_after_number = before
        .split_whitespace()
        .next_back()
        .is_some_and(|word| read(word).is_some())
        || words(before)
            .filter_map(read)
            .any(|meaning| !matches!(meaning, Meaning::Plain(_)));
    let tag = tag.trim().to_lowercase();
    let is_scan_tag = SCAN_TAGS.iter().any(|known| tag.starts_with(known))
        || tag.ends_with("edition")
        || parse_revision_tag(&tag, true).is_some();
    if before.trim().is_empty() || is_after_number || is_scan_tag || first_year(&tag).is_some() {
        return false;
    }
    let mut depth = 0_usize;
    let after: String = after
        .chars()
        .filter(|character| {
            match character {
                '(' | '[' | '{' => depth += 1,
                ')' | ']' | '}' => {
                    depth = depth.saturating_sub(1);
                    return false;
                }
                _ => {}
            }
            depth == 0
        })
        .collect();
    let after = after.to_lowercase();
    let is_marker = |word: &str| {
        word == "of"
            || [&CHAPTER_MARKERS[..], &NUMBER_MARKERS, &VOLUME_MARKERS]
                .iter()
                .any(|markers| markers.contains(&word))
    };
    words(&after)
        .take_while(|word| read_word(word).is_none())
        .any(|word| !is_marker(word) && word.contains(char::is_alphabetic))
}

/// For every word, whether it is in brackets that belong to the title.
fn words_in_brackets(words: &[String]) -> Vec<bool> {
    let count = |word: &str, brackets: [char; 3]| word.matches(brackets).count();
    let mut depth = 0;
    let in_brackets = words
        .iter()
        .map(|word| {
            let opened = depth + count(word, ['(', '[', '{']);
            depth = opened.saturating_sub(count(word, [')', ']', '}']));
            opened > 0
        })
        .collect();
    // A name with an unclosed bracket is read as it is.
    if depth == 0 {
        in_brackets
    } else {
        vec![false; words.len()]
    }
}

fn is_year(text: &str) -> bool {
    text.parse().is_ok_and(|year| YEARS.contains(&year))
}

/// The year in "2018", "2018-2026" or "2018-".
fn first_year(tag: &str) -> Option<&str> {
    let (first, last) = tag.split_once(['-', '–']).unwrap_or((tag, ""));
    let (first, last) = (first.trim(), last.trim());
    (is_year(first) && (last.is_empty() || is_year(last))).then_some(first)
}

fn only_year(tags: &[String]) -> Option<String> {
    let mut years = tags.iter().filter(|tag| is_year(tag));
    let year = years.next()?;
    years.next().is_none().then(|| year.clone())
}

/// Splits a name into the text outside brackets and the lowercase texts inside.
/// Brackets inside a word, as in "Borrow-a-(Very Loud!)-Lighthouse", belong to the
/// title (ADR-0067). A name with a bracket that is never closed stays whole.
fn split_brackets(name: &str) -> (String, Vec<String>) {
    // macOS writes "ü" as "u" and a separate mark.
    let name: String = name.nfc().collect();
    let name = name.as_str();
    let is_text = |character: Option<char>| {
        character.is_some_and(|character| {
            !character.is_whitespace()
                && !matches!(character, '_' | '(' | '[' | '{' | ')' | ']' | '}')
        })
    };
    let mut plain = String::with_capacity(name.len());
    let mut tags = Vec::new();
    let mut opened = 0;
    let mut depth = 0_usize;
    for (index, character) in name.char_indices() {
        match character {
            '(' | '[' | '{' => {
                if depth == 0 {
                    opened = index;
                }
                depth += 1;
            }
            ')' | ']' | '}' if depth > 0 => {
                depth -= 1;
                if depth == 0 {
                    // Every bracket here is one byte long.
                    let after = &name[index + 1..];
                    let is_inside_a_word = is_text(name[..opened].chars().next_back())
                        && is_text(after.chars().next());
                    let tag = &name[opened + 1..index];
                    if is_inside_a_word || is_in_title(&plain, tag, after) {
                        plain.push_str(&name[opened..=index]);
                    } else {
                        plain.push(' ');
                        tags.push(tag.trim().to_lowercase());
                    }
                }
            }
            character if depth == 0 => plain.push(character),
            _ => {}
        }
    }
    if depth > 0 {
        return (name.to_owned(), Vec::new());
    }
    (plain, tags)
}

/// Replaces letters such as "ü" and "ł" with the ones they are sorted with. Marks of
/// other scripts stay, because there they can change the whole sound.
fn without_accents(text: &str) -> String {
    let mut plain = String::with_capacity(text.len());
    for character in text.nfd() {
        match character {
            '\u{300}'..='\u{36f}' => {}
            // These have no decomposition in Unicode.
            'ł' => plain.push('l'),
            'ø' => plain.push('o'),
            'đ' | 'ð' => plain.push('d'),
            'ħ' => plain.push('h'),
            'ı' => plain.push('i'),
            'ß' => plain.push_str("ss"),
            'æ' => plain.push_str("ae"),
            'œ' => plain.push_str("oe"),
            'þ' => plain.push_str("th"),
            _ => plain.push(straight_quote(character)),
        }
    }
    plain.nfc().collect()
}

fn words(text: &str) -> impl Iterator<Item = &str> {
    text.split(|character: char| character.is_whitespace() || character == '_')
        .filter(|word| !word.is_empty())
}

/// Words for comparing, without the punctuation that ends them.
fn lowercase_words(text: &str) -> Vec<String> {
    words(text)
        .map(|word| {
            let word = word.trim_end_matches([',', ';', ':']).to_lowercase();
            word.chars().map(straight_quote).collect()
        })
        .collect()
}

/// Typographic and straight quotes mean the same in names.
fn straight_quote(character: char) -> char {
    match character {
        '‘' | '’' | 'ʼ' => '\'',
        '“' | '”' => '"',
        _ => character,
    }
}

#[cfg(test)]
mod tests {
    use proptest::prelude::*;

    use super::*;

    fn files(names: &[&str]) -> Vec<ComicFile> {
        names
            .iter()
            .map(|name| ComicFile {
                name: (*name).into(),
                ..ComicFile::default()
            })
            .collect()
    }

    fn numbers(folder: &str, names: &[&str]) -> Vec<Option<String>> {
        read_folder(folder, &files(names))
            .comics
            .into_iter()
            .map(|comic| comic.number.map(|number| number.text))
            .collect()
    }

    fn replaced_by(names: &[&str]) -> Vec<Option<usize>> {
        read_folder("Senvar", &files(names))
            .comics
            .into_iter()
            .map(|comic| comic.replaced_by)
            .collect()
    }

    fn title(folder: &str, names: &[&str]) -> String {
        read_folder(folder, &files(names)).title
    }

    #[test]
    fn a_name_gives_a_number_only_when_it_is_clear() {
        for (name, number) in [
            ("Senvar 003 (2012) (c2c)", Some("3")),
            ("Senvar #10.5", Some("10.5")),
            ("Senvar v2 003", Some("3")),
            ("Senvar c012 v03", Some("12")),
            ("Senvar 003 r1", Some("3")),
            ("Senvar 003 f2", Some("3")),
            ("Senvar 03 (of 06)", Some("3")),
            ("Senvar 03 of 06", Some("3")),
            ("Senvar c001.2", Some("1.2")),
            ("Senvar_004_[Digital]", Some("4")),
            ("Senvar - Ch. 12 - The End", Some("12")),
            ("Senvar 000", Some("0")),
            ("003", Some("3")),
            ("SENVAR #2000", Some("2000")),
            ("Senvar c2c", None),
            ("Senvar v3", None),
            ("Senvar v03", Some("3")),
            ("Senvar r3", None),
            ("Senvar f3", None),
            ("Senvar 2016 Annual", None),
            ("Senvar 1 2", None),
            ("Senvar c1 c2", Some("1")),
            ("Senvar 9781234567890", None),
            ("Senvar", None),
            ("", None),
        ] {
            assert_eq!(
                numbers("Senvar", &[name]),
                [number.map(str::to_owned)],
                "{name}"
            );
        }
    }

    #[test]
    fn numbers_in_the_title_do_not_count() {
        assert_eq!(
            numbers("100 Lanterns", &["100 Lanterns 05"]),
            [Some("5".into())]
        );
        assert_eq!(
            numbers("100 Lanterns (2016)", &["100 lanterns"]),
            [None::<String>]
        );
    }

    #[test]
    fn a_folder_name_cut_short_gets_its_full_title_from_the_files() {
        let folder = "Marooned in a Lighthouse Kitchen (Digital) (Scan, Group)";
        let full = "Marooned in a Lighthouse Kitchen - My Crew Sailed Off Without Me, But Thanks \
                    to an Endless Pantry I Got LVL 9999 Soup and Am Out For Dessert";
        let first = format!("{full} c098 (2024) (Digital) (Group)");
        let second = format!("{full} c099 (2024) (Digital) (Group)");
        let names = [first.as_str(), second.as_str()];

        assert_eq!(title(folder, &names), full);
        assert_eq!(
            numbers(folder, &names),
            [Some("98".into()), Some("99".into())]
        );

        let mixed = [names[0], "Marooned in a Lighthouse Kitchen c099"];
        assert_eq!(title(folder, &mixed), "Marooned in a Lighthouse Kitchen");
    }

    #[test]
    fn the_title_loses_tags_but_keeps_the_year() {
        assert_eq!(
            title("Harborwatch (2016) (Digital)", &["Harborwatch 001"]),
            "Harborwatch (2016)"
        );
        assert_eq!(title("Senvar [c2c]", &["Other 001"]), "Senvar");
        assert_eq!(title("(Untitled)", &["1"]), "(Untitled)");
        assert_eq!(title("Smile :(", &["1"]), "Smile :(");
    }

    #[test]
    fn metadata_wins_when_the_files_agree() {
        let comic = |series: &str, number: Option<&str>, volume| ComicFile {
            name: "Senvar 7".into(),
            series: Some(series.into()),
            number: number.map(Into::into),
            volume,
            is_missing: false,
        };
        let agreed = [
            comic("Full Title", Some("003"), None),
            comic("Full Title", Some("Special"), None),
            comic("Full Title", None, Some(4)),
            comic("Full Title", None, Some(2016)),
        ];
        let series = read_folder("Senvar", &agreed);
        assert_eq!(series.title, "Full Title");
        let numbers: Vec<_> = series
            .comics
            .into_iter()
            .filter_map(|comic| comic.number)
            .map(|number| (number.text, number.sort))
            .collect();
        assert_eq!(
            numbers,
            [
                ("3".into(), Some(3.0)),
                ("Special".into(), None),
                ("4".into(), Some(4.0)),
                ("7".into(), Some(7.0)),
            ]
        );

        let different = [comic("One", None, None), comic("Two", None, None)];
        assert_eq!(read_folder("Senvar", &different).title, "Senvar");
    }

    #[test]
    fn volumes_count_only_when_every_file_has_a_different_one() {
        let one_and_two = [Some("1".to_owned()), Some("2".to_owned())];
        assert_eq!(
            numbers("Senvar", &["Senvar v01", "Senvar v02"]),
            one_and_two
        );
        assert_eq!(
            numbers("Senvar", &["Senvar Vol. 1", "Senvar Vol. 2"]),
            one_and_two
        );
        for names in [
            ["Senvar v1", "Senvar v1 (Other)"],
            ["Senvar v1", "Senvar Special"],
        ] {
            assert_eq!(numbers("Senvar", &names), [None, None], "{names:?}");
        }
        assert_eq!(
            numbers("Senvar", &["Senvar v1", "Senvar 5"]),
            [None, Some("5".into())]
        );
        assert_eq!(
            numbers("Senvar", &["Senvar v01", "Senvar v01 r2", "Senvar v02"]),
            [Some("1".into()), Some("1".into()), Some("2".into())]
        );
    }

    #[test]
    fn the_newest_revision_wins() {
        for names in [
            ["Senvar 003", "Senvar 003 r2"],
            ["Senvar 003 r1", "Senvar 003 r2"],
            ["Senvar 003 f1", "Senvar 003 f2"],
            ["Senvar 003 v1", "Senvar 003 v2"],
            ["Senvar 003 (Digital)", "senvar 003 (Digital) (r2)"],
            ["Senvar 003 r2", "Senvar 003 r10"],
        ] {
            assert_eq!(replaced_by(&names), [Some(1), None], "{names:?}");
        }
        assert_eq!(
            replaced_by(&["Senvar 003 r3", "Senvar 003", "Senvar 003 r2"]),
            [None, Some(0), Some(0)]
        );
    }

    #[test]
    fn brackets_inside_a_word_belong_to_the_title() {
        for title in [
            "Borrow-a-❨Very Loud!❩-Lighthouse",
            "Borrow-a-(Very Loud!)-Lighthouse",
        ] {
            let folder = format!("{title} (Digital) (Group)");
            let names = [
                format!("{title} v01 (2022) (Digital) (Group)"),
                format!("{title} v02 (2022) (Digital) (Group)"),
            ];
            let series = read_folder(&folder, &files(&[&names[0], &names[1]]));
            assert_eq!(series.title, title);
            let numbers = series.comics.into_iter().map(|comic| comic.number);
            let numbers: Vec<_> = numbers.flatten().map(|number| number.text).collect();
            assert_eq!(numbers, ["1", "2"]);
        }
        for name in [
            "Senvar 003(Digital)(Group)",
            "Senvar_003_(c2c)_[x]",
            "[x]Senvar 003",
        ] {
            assert_eq!(numbers("Senvar", &[name]), [Some("3".into())], "{name}");
        }
    }

    fn units(files: &[ComicFile]) -> Vec<(String, Option<CoverageUnit>)> {
        let comics = read_folder("Senvar", files).comics;
        comics
            .into_iter()
            .map(|comic| {
                let text = comic.number.map(|number| number.text);
                (text.unwrap_or_default(), comic.unit)
            })
            .collect()
    }

    #[test]
    fn volumes_and_chapters_are_told_apart() {
        let (volume, chapter) = (Some(CoverageUnit::Volume), Some(CoverageUnit::Chapter));
        let names = [
            "Senvar v01 (2022) (Digital)",
            "Senvar v12 (2026) (Digital)",
            "Senvar c012 (2026)",
            "Senvar 213",
            "Senvar #214",
            "Senvar Special",
        ];
        let mixed = files(&names);
        let expected = [
            ("1".into(), volume),
            ("12".into(), volume),
            ("12".into(), chapter),
            ("213".into(), None),
            ("214".into(), None),
            (String::new(), None),
        ];
        assert_eq!(units(&mixed), expected);
        let comics = read_folder("Senvar", &mixed).comics;
        let lacks_marker: Vec<_> = comics.iter().map(|comic| comic.lacks_marker).collect();
        assert_eq!(lacks_marker, [false, false, false, true, false, false]);

        // Without marked chapters, a number alone is normal and `v1` is doubtful.
        let comics = read_folder("Senvar", &files(&["Senvar v1", "Senvar 2"])).comics;
        assert!(comics.iter().all(|comic| !comic.lacks_marker));
        assert_eq!(comics[0].number, None);
        assert_eq!(
            units(&files(&["Senvar v1", "Senvar v2"])),
            [("1".into(), volume), ("2".into(), volume)]
        );
    }

    #[test]
    fn a_number_can_belong_to_the_title() {
        let (volume, chapter) = (Some(CoverageUnit::Volume), Some(CoverageUnit::Chapter));
        // "Special" and "213" don't have a marker, but they share the title.
        let names = [
            "Senvar LVL 99 Cook v01 (2022)",
            "Senvar LVL 99 Cook v02 (2022)",
            "Senvar LVL 99 Cook c012 (2022)",
            "Senvar LVL 99 Cook 213 (2022)",
            "Senvar LVL 99 Cook Special (2022)",
        ];
        let expected = [
            ("1".into(), volume),
            ("2".into(), volume),
            ("12".into(), chapter),
            ("213".into(), None),
            (String::new(), None),
        ];
        assert_eq!(units(&files(&names)), expected);
        assert_eq!(replaced_by(&names), [None; 5]);
        assert_eq!(units(&files(&names[..2])), expected[..2]);

        // Here it is the number of the comic, and `v2` is a revision.
        for names in [
            &[
                "Senvar 003 The End v1",
                "Senvar 003 The End v2",
                "Senvar 004",
            ][..],
            &["Senvar 003 The End", "Senvar 003 The End v2"],
            &["Senvar 003 v1", "Senvar 003 v2"],
            &["Senvar 003 - v1", "Senvar 003 - v2"],
            &["Senvar 3 of 6 v1", "Senvar 3 of 6 v2"],
        ] {
            assert_eq!(replaced_by(names)[0], Some(1), "{names:?}");
            assert_eq!(numbers("Senvar", names)[0].as_deref(), Some("3"));
        }
    }

    #[test]
    fn titles_with_numbers_keep_their_volumes() {
        let volume = Some(CoverageUnit::Volume);
        let arc = "KeTTLE -Opening a Tea Shop in Another Harbor- Chapter 2 - A Week at the Pier";
        for (folder, title) in [
            (arc, arc),
            ("KeTTLE", arc),
            ("Tidal ½ (2-in-1 Edition)", "Tidal ½"),
            ("Tidal", "Tidal ½"),
            ("Moss-Runner Tavi", "Moss-Runner Tavi"),
            ("Moss-Runner Tavi 2", "Moss-Runner Tavi 2"),
        ] {
            let names = [
                format!("{title} v01 (2017) (Digital)"),
                format!("{title} v02 (2017) (Digital)"),
                format!("{title} v05 (2018) (Digital)"),
            ];
            let names = names.each_ref().map(String::as_str);
            let read = read_folder(&format!("{folder} (2017-2018) (Digital)"), &files(&names));
            assert!(read.title.starts_with(title), "{folder}: {}", read.title);
            let mut comics = read.comics.iter();
            assert!(comics.all(|comic| comic.replaced_by.is_none()), "{folder}");
            let comics: Vec<_> = read
                .comics
                .into_iter()
                .map(|comic| (comic.number.map(|number| number.text), comic.unit))
                .collect();
            let expected = ["1", "2", "5"].map(|number| (Some(number.into()), volume));
            assert_eq!(comics, expected, "{folder}");
        }
    }

    #[test]
    fn volumes_with_two_digits_are_certain() {
        let (volume, chapter) = (Some(CoverageUnit::Volume), Some(CoverageUnit::Chapter));
        for (name, number, unit) in [
            ("Senvar v05", "5", volume),
            ("Senvar vol 12", "12", volume),
            ("Senvar v06.5 - Booklet 2", "6.5", volume),
            ("Senvar v04 - Tea Part 2", "4", volume),
            ("Senvar 3 v02", "2", volume),
            ("Senvar v01-02 (Digital)", "1-2", volume),
            ("Senvar v03 c012-018", "3", volume),
            ("Senvar v3 c012-018", "3", volume),
            ("Senvar c012 v03", "12", chapter),
            ("Senvar c001-002", "1-2", chapter),
            ("Senvar c017x1", "17x1", chapter),
            ("Senvar c004 - No. 4 Tea", "4", chapter),
            ("Senvar c015 - #015 Tea", "15", chapter),
            ("Senvar v01 003", "3", None),
            ("Senvar v2 003", "3", None),
            ("Senvar v2012 003", "3", None),
            ("Senvar v2012", "", None),
            ("Senvar c02-01", "", None),
        ] {
            assert_eq!(units(&files(&[name])), [(number.into(), unit)], "{name}");
        }
        let names = ["Senvar v01", "Senvar v02", "Senvar 211"];
        let mixed = files(&names);
        let expected = [("1", volume), ("2", volume), ("211", None)];
        assert_eq!(
            units(&mixed),
            expected.map(|(text, unit)| (text.into(), unit))
        );
        let comics = read_folder("Senvar", &mixed).comics;
        assert!(comics.iter().all(|comic| !comic.lacks_marker));
        // Every volume of a series with a number in its title stays visible.
        assert_eq!(replaced_by(&["Senvar 3 v02", "Senvar 3 v03"]), [None, None]);
        assert_eq!(
            replaced_by(&["Senvar c019", "Senvar c019 (f)"]),
            [Some(1), None]
        );

        let order = ["017", "017x1", "017x2", "017.1", "018"];
        let sorts = order.map(|text| {
            let number = parse_number(text).or_else(|| parse_extra(text));
            number.and_then(|number| number.sort)
        });
        assert!(sorts.is_sorted(), "{sorts:?}");
    }

    #[test]
    fn volumes_do_not_need_a_leading_zero() {
        let names: Vec<_> = (1..=12).map(|volume| format!("Senvar v{volume}")).collect();
        let mut names: Vec<_> = names.iter().map(String::as_str).collect();
        let expected: Vec<_> = (1..=12)
            .map(|volume| (volume.to_string(), Some(CoverageUnit::Volume)))
            .collect();
        assert_eq!(units(&files(&names)), expected);
        // Now `v1` can also be a run of the series.
        names.push("Senvar 5");
        assert_eq!(units(&files(&names))[0], (String::new(), None));
    }

    #[test]
    fn a_volume_with_two_digits_is_not_a_revision() {
        for names in [
            ["Senvar c001 v01", "Senvar c001 v02"],
            ["Senvar c001 (v01)", "Senvar c001 (v02)"],
            ["Senvar 001 - Tea (v01)", "Senvar 001 - Tea (v02)"],
        ] {
            assert_eq!(replaced_by(&names), [None, None], "{names:?}");
        }
        for names in [
            ["Senvar c001-002 v1", "Senvar c001-002 v2"],
            ["Senvar c001 (v1)", "Senvar c001 (v2)"],
        ] {
            assert_eq!(replaced_by(&names), [Some(1), None], "{names:?}");
            let chapter = Some(CoverageUnit::Chapter);
            assert!(
                units(&files(&names))
                    .iter()
                    .all(|(_, unit)| *unit == chapter)
            );
        }
    }

    #[test]
    fn brackets_before_more_text_belong_to_the_title() {
        for (folder, title) in [
            (
                "The (Loud) Lighthouse Club (2022) (Digital) (Group)",
                "The (Loud) Lighthouse Club (2022)",
            ),
            (
                "A (Small) Harbor of (My 2) Cats (Digital)",
                "A (Small) Harbor of (My 2) Cats",
            ),
            ("[Group] Senvar (Digital)", "Senvar"),
            ("Senvar (2012) Deluxe", "Senvar Deluxe (2012)"),
            ("Senvar (Digital) Deluxe", "Senvar Deluxe"),
            ("Senvar (2-in-1 Edition) Deluxe", "Senvar Deluxe"),
            ("Senvar (Group) v01-05", "Senvar v01-05"),
            ("Senvar (Group) Vol 2", "Senvar Vol 2"),
            ("Senvar (Group) (Other)", "Senvar"),
        ] {
            assert_eq!(read_folder(folder, &[]).title, title, "{folder}");
        }
        let folder = "A (Small) Harbor of (My 2) Cats";
        for names in [
            ["v01 (2020)", "v02 (Digital)"],
            ["001 (Group) The End", "002 (Group)"],
        ] {
            let names = names.map(|name| format!("{folder} {name}"));
            let names = names.each_ref().map(String::as_str);
            for folder in [folder, "A", "Other"] {
                let expected = [Some("1".to_owned()), Some("2".to_owned())];
                assert_eq!(numbers(folder, &names), expected, "{folder}");
            }
        }
        // "(Group)" is a tag in both, although only one has text after it.
        let names = [
            "Senvar 003 (Group) The End",
            "Senvar 003 The End (Group) (r2)",
        ];
        assert_eq!(replaced_by(&names), [Some(1), None]);
    }

    #[test]
    fn short_titles_are_not_markers() {
        let (volume, chapter) = (Some(CoverageUnit::Volume), Some(CoverageUnit::Chapter));
        for title in ["X", "Q", "V", "C", "R", "F", "No", "Vol", "#", "Area C"] {
            let folder = format!("{title} (3-in-1 Edition) (2011-2013) (Digital)");
            for (names, expected) in [
                (["v01 (2011)", "v02 (2011)"], [("1", volume), ("2", volume)]),
                (["01", "02"], [("1", None), ("2", None)]),
                (["c01", "v02"], [("1", chapter), ("2", volume)]),
            ] {
                let names = names.map(|name| format!("{title} {name}"));
                let read = read_folder(&folder, &files(&names.each_ref().map(String::as_str)));
                assert_eq!(read.title, format!("{title} (2011)"));
                let mut comics = read.comics.iter();
                assert!(comics.all(|comic| comic.replaced_by.is_none()), "{names:?}");
                let comics: Vec<_> = read
                    .comics
                    .into_iter()
                    .map(|comic| (comic.number.map(|number| number.text), comic.unit))
                    .collect();
                let expected = expected.map(|(number, unit)| (Some(number.into()), unit));
                assert_eq!(comics, expected, "{names:?}");
            }
        }
    }

    #[test]
    fn a_chapter_with_a_title_is_still_a_chapter() {
        for names in [
            &[
                "Senvar Chapter 2 - The End v1",
                "Senvar Chapter 2 - The End v2",
                "Senvar Chapter 3 - The Start",
            ][..],
            &["Senvar c002 - The End v1", "Senvar c002 - The End v2"],
            &[
                "Senvar Chapter 2 - The End",
                "Senvar Chapter 2 - The End v2",
            ],
        ] {
            assert_eq!(replaced_by(names)[0], Some(1), "{names:?}");
            assert_eq!(numbers("Senvar", names)[0].as_deref(), Some("2"));
        }
        let names = ["Senvar Chapter 2 - The End v03"];
        assert_eq!(numbers("Senvar", &names)[0].as_deref(), Some("2"));
    }

    #[test]
    fn the_name_says_what_the_metadata_counts() {
        let (volume, chapter) = (Some(CoverageUnit::Volume), Some(CoverageUnit::Chapter));
        for (name, number, stated_volume, expected) in [
            ("Senvar c212", None, Some(12), ("212", chapter)),
            ("Senvar c212", Some("212"), Some(12), ("212", chapter)),
            ("Senvar c212", Some("5"), None, ("5", None)),
            ("Senvar v03", Some("3"), None, ("3", volume)),
            ("Senvar", None, Some(3), ("3", volume)),
            ("Senvar 003", Some("3"), None, ("3", None)),
        ] {
            let file = ComicFile {
                name: name.into(),
                number: number.map(Into::into),
                volume: stated_volume,
                ..ComicFile::default()
            };
            let (text, unit) = expected;
            assert_eq!(units(&[file]), [(text.into(), unit)], "{name}");
        }
        // Next to marked chapters, `Volume` says only where a chapter belongs.
        let mut mixed = files(&["Senvar c212", "Senvar 213"]);
        mixed[1].volume = Some(12);
        assert_eq!(units(&mixed)[1], ("213".into(), None));
    }

    #[test]
    fn years_in_brackets_are_read() {
        for (folder, title) in [
            ("Harbor Chronicle (2018-2026)", "Harbor Chronicle (2018)"),
            ("Harbor Chronicle (2018–2026)", "Harbor Chronicle (2018)"),
            (
                "Harbor Chronicle (2018-) (Digital)",
                "Harbor Chronicle (2018)",
            ),
            ("Harbor Chronicle (2018-05)", "Harbor Chronicle"),
            ("Harbor Chronicle (100-200)", "Harbor Chronicle"),
        ] {
            assert_eq!(read_folder(folder, &files(&["1"])).title, title);
        }
        for (name, year) in [
            ("Senvar v10 (2025) (Digital)", Some("2025")),
            ("Senvar 2025", None),
            ("Senvar v10 (2024) (2025)", None),
            ("Senvar v10 (2024-2025)", None),
        ] {
            let comics = read_folder("Senvar", &files(&[name])).comics;
            assert_eq!(comics[0].year.as_deref(), year, "{name}");
        }
    }

    #[test]
    fn unusual_numbers_are_kept_as_written() {
        let read = |number: Option<SequenceNumber>| number.map(|number| (number.text, number.sort));
        for (name, text, sort) in [
            ("#-1", "-1", Some(-1.0)),
            ("#0", "0", Some(0.0)),
            ("#13½", "13½", Some(13.5)),
            ("#½", "½", Some(0.5)),
            ("#1,000,000", "1,000,000", Some(1_000_000.0)),
            ("#883", "883", Some(883.0)),
            ("#A", "A", None),
            ("#π (Pi)", "π", None),
            ("#?", "?", None),
            ("#NaN", "NaN", None),
            ("#∞", "∞", None),
            ("-108", "-108", Some(-108.0)),
            ("- 108", "108", Some(108.0)),
        ] {
            let mut files = files(&[&format!("Senvar {name}")]);
            let expected = Some((text.to_owned(), sort));
            let comics = read_folder("Senvar", &files).comics;
            assert_eq!(read(comics[0].number.clone()), expected, "{name}");

            // The same number from the metadata.
            files[0].name = "Senvar".into();
            files[0].number = Some(text.into());
            let comics = read_folder("Senvar", &files).comics;
            assert_eq!(read(comics[0].number.clone()), expected, "{name}");
        }
        assert_eq!(
            numbers("Senvar", &["Senvar #colors 3", "Senvar 1,00", "Senvar-108"]),
            [Some("3".into()), None, None]
        );
        for number in ["inf", "infinity", "-NaN", "1e5"] {
            let file = ComicFile {
                number: Some(number.into()),
                ..ComicFile::default()
            };
            assert_eq!(
                read(metadata_number(&file)),
                Some((number.to_owned(), None))
            );
        }
    }

    #[test]
    fn a_missing_file_only_counts_as_an_older_revision() {
        let read = |missing: usize| {
            let mut files = files(&["Senvar 003", "Senvar 003 r2", "Senvar 003 r3"]);
            files[missing].is_missing = true;
            let comics = read_folder("Senvar", &files).comics;
            comics
                .iter()
                .map(|comic| comic.replaced_by)
                .collect::<Vec<_>>()
        };
        assert_eq!(read(0), [Some(2), Some(2), None]);
        assert_eq!(read(2), [Some(1), None, Some(1)], "the next newest wins");

        let mut doubtful = files(&["Senvar 3", "Senvar 3 r2", "Senvar 3 f1"]);
        let read = |files: &[ComicFile]| -> Vec<_> {
            let comics = read_folder("Senvar", files).comics;
            comics.iter().map(|comic| comic.replaced_by).collect()
        };
        assert_eq!(read(&doubtful), [None, None, None]);
        doubtful[2].is_missing = true;
        assert_eq!(read(&doubtful), [Some(1), None, None], "no longer a doubt");

        let mut files = files(&["Senvar v01", "Senvar v02", "Senvar 7"]);
        files[2].is_missing = true;
        files[2].series = Some("Other".into());
        let series = read_folder("Senvar", &files);
        assert_eq!(series.title, "Senvar");
        assert_eq!(
            series.comics[1].number.as_ref().map(|number| &*number.text),
            Some("2")
        );
    }

    #[test]
    fn uncertain_revisions_stay_separate() {
        for names in [
            ["Senvar v1 003", "Senvar v2 003"],
            ["Senvar v1", "Senvar v2"],
            ["Senvar 003 r2", "Senvar 003 f1"],
            ["Senvar 003 r2", "Senvar 003 r02"],
            ["Senvar 003 (Digital)", "Senvar 003 (c2c)"],
            ["Senvar 003", "Senvar 004 r2"],
            ["Senvar", "Senvar r2"],
        ] {
            assert_eq!(replaced_by(&names), [None, None], "{names:?}");
        }
    }

    #[test]
    fn sort_keys_are_in_natural_order() {
        let sorted = [
            "Senvar",
            "senvar 2",
            "Senvar 003",
            "Senvar 10",
            "Senvar 10 b",
            "Tom",
        ];
        let keys: Vec<_> = sorted.iter().map(|title| sort_key(title)).collect();
        assert!(keys.is_sorted(), "{keys:?}");
    }

    #[test]
    fn accents_do_not_change_the_order() {
        let sorted = [
            "Łąka",
            "Lama",
            "Ödland",
            "Olive",
            "Øre",
            "Tom",
            "Übung 2",
            "Übung 10",
            "Ulme",
            "Zebra",
        ];
        let mut keys: Vec<_> = sorted.iter().map(|title| sort_key(title)).collect();
        assert_eq!(keys[0], "laka");
        assert_eq!(keys[6], "ubung 0000000002");
        keys.swap(0, 1);
        keys.sort();
        let order = ["laka", "lama", "odland", "olive", "ore", "tom"];
        assert_eq!(keys[..6], order);
        assert_eq!(sort_key("U\u{308}bung"), sort_key("Übung"));
        assert_eq!(sort_key("がく 한글"), "がく 한글");
    }

    #[test]
    fn quotes_do_not_matter() {
        let straight = "'Twas Tea for 'Sailors,' Captain";
        let curly = "’Twas Tea for ‘Sailors,’ Captain";
        for (folder, file) in [(straight, curly), (curly, straight), (curly, curly)] {
            let names = [format!("{file} 9 Lives v01"), format!("{file} 9 Lives v02")];
            let folder = format!("{folder} 9 Lives");
            let read = read_folder(&folder, &files(&names.each_ref().map(String::as_str)));
            assert_eq!(read.title, folder);
            let numbers = read.comics.into_iter().map(|comic| comic.number);
            let numbers: Vec<_> = numbers.flatten().map(|number| number.text).collect();
            assert_eq!(numbers, ["1", "2"]);
        }
        assert_eq!(sort_key(straight), sort_key(curly));
        assert_eq!(sort_key(straight), "twas tea for 'sailors,' captain");
        assert_eq!(sort_key("...?!"), "...?!");
        assert_eq!(sort_key("½ Harbor"), "½ harbor");
    }

    #[test]
    fn search_ignores_how_a_title_is_written() {
        for (title, key) in [
            ("Moon-Lantern", "moonlantern"),
            ("  MOON   lantern! ", "moonlantern"),
            ("Übel & Łąka: Straße", "ubellakastrasse"),
            ("U\u{308}bel", "ubel"),
            ("Tōkō", "toko"),
            ("Ｓｅｎｖａｒ　２", "senvar2"),
            ("ﾀｶﾞ・ミ", "タガミ"),
            ("灯港", "灯港"),
            ("...?!", "...?!"),
            ("  ", ""),
        ] {
            assert_eq!(search_key(title), key, "{title}");
        }
        // The mark changes the sound.
        assert_ne!(search_key("がく"), search_key("かく"));
    }

    #[test]
    fn letters_with_a_separate_mark_are_the_same() {
        // The folder comes from macOS and the files don't, or the other way round.
        let (joined, separate) = ("Übung 7 II", "U\u{308}bung 7 II");
        for (folder, file) in [(joined, separate), (separate, joined), (joined, joined)] {
            let names = [format!("{file} v01"), format!("{file} v02 (2020)")];
            let names = names.each_ref().map(String::as_str);
            assert_eq!(
                numbers(folder, &names),
                [Some("1".into()), Some("2".into())]
            );
            assert_eq!(read_folder(folder, &files(&names)).title, joined);
        }
        let names = ["Übung 003", "U\u{308}bung 003 r2"];
        let read = read_folder("Übung", &files(&names));
        assert_eq!(read.comics[0].replaced_by, Some(1));
    }

    proptest! {
        #[test]
        fn any_names_are_read_without_a_panic(
            folder in ".*",
            names in prop::collection::vec(".*", 0..5),
        ) {
            let names: Vec<_> = names.iter().map(String::as_str).collect();
            prop_assert_eq!(read_folder(&folder, &files(&names)).comics.len(), names.len());
            let _ = sort_key(&folder);
        }

        #[test]
        fn a_replaced_file_points_to_one_that_is_shown(
            names in prop::collection::vec("Senvar 00[12]( [rfv][0-3])?( \\(r2\\))?", 0..6),
        ) {
            let names: Vec<_> = names.iter().map(String::as_str).collect();
            let replaced_by = replaced_by(&names);
            for newest in replaced_by.iter().flatten() {
                prop_assert_eq!(replaced_by[*newest], None);
            }
        }
    }
}
