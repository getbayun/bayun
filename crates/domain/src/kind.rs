// SPDX-License-Identifier: AGPL-3.0-only

use std::str::FromStr;

/// What the content is. Independent of the file format (ADR-0021).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    /// A comic or manga.
    Comic,
    /// A book to read.
    Ebook,
    /// A book to listen to.
    Audiobook,
    /// An issue of a magazine.
    Magazine,
    /// An episode of a podcast.
    Podcast,
}

impl Kind {
    const ALL: [Self; 5] = [
        Self::Comic,
        Self::Ebook,
        Self::Audiobook,
        Self::Magazine,
        Self::Podcast,
    ];

    /// The name used in the database and the API.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Comic => "comic",
            Self::Ebook => "ebook",
            Self::Audiobook => "audiobook",
            Self::Magazine => "magazine",
            Self::Podcast => "podcast",
        }
    }
}

impl FromStr for Kind {
    type Err = UnknownName;

    fn from_str(name: &str) -> Result<Self, Self::Err> {
        find_by_name(&Self::ALL, Self::as_str, name)
    }
}

/// How the content is opened. Independent of the kind (ADR-0021).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Format {
    /// Images in a ZIP archive.
    Cbz,
    /// A reflowable or fixed-layout EPUB.
    Epub,
    /// A PDF document.
    Pdf,
    /// One or more audio files played in order.
    Audio,
}

impl Format {
    const ALL: [Self; 4] = [Self::Cbz, Self::Epub, Self::Pdf, Self::Audio];

    /// The name used in the database and the API.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Cbz => "cbz",
            Self::Epub => "epub",
            Self::Pdf => "pdf",
            Self::Audio => "audio",
        }
    }

    /// Whether it has pages of a fixed size, which can follow each other in different ways
    /// (ADR-0044).
    #[must_use]
    pub const fn has_fixed_pages(self) -> bool {
        matches!(self, Self::Cbz | Self::Pdf)
    }
}

impl FromStr for Format {
    type Err = UnknownName;

    fn from_str(name: &str) -> Result<Self, Self::Err> {
        find_by_name(&Self::ALL, Self::as_str, name)
    }
}

/// Whether a file can be opened.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FileState {
    /// Nothing is wrong.
    Ok,
    /// The file is damaged or isn't what its extension says.
    Corrupt,
    /// The file needs a password.
    Password,
    /// The file has copy protection.
    Drm,
}

impl FileState {
    const ALL: [Self; 4] = [Self::Ok, Self::Corrupt, Self::Password, Self::Drm];

    /// The name used in the database and the API.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Ok => "ok",
            Self::Corrupt => "corrupt",
            Self::Password => "password",
            Self::Drm => "drm",
        }
    }
}

impl FromStr for FileState {
    type Err = UnknownName;

    fn from_str(name: &str) -> Result<Self, Self::Err> {
        find_by_name(&Self::ALL, Self::as_str, name)
    }
}

/// How fixed pages follow each other (ADR-0044).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReadingMode {
    /// Pages from left to right.
    LeftToRight,
    /// Pages from right to left.
    RightToLeft,
    /// Pages below each other without gaps.
    VerticalStrip,
}

impl ReadingMode {
    const ALL: [Self; 3] = [Self::LeftToRight, Self::RightToLeft, Self::VerticalStrip];

    /// The name used in the database and the API.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::LeftToRight => "left_to_right",
            Self::RightToLeft => "right_to_left",
            Self::VerticalStrip => "vertical_strip",
        }
    }
}

impl FromStr for ReadingMode {
    type Err = UnknownName;

    fn from_str(name: &str) -> Result<Self, Self::Err> {
        find_by_name(&Self::ALL, Self::as_str, name)
    }
}

/// A name that doesn't match any known value.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
#[error("unknown name: {0:?}")]
pub struct UnknownName(pub String);

pub(crate) fn find_by_name<T: Copy>(
    all: &[T],
    name_of: impl Fn(T) -> &'static str,
    name: &str,
) -> Result<T, UnknownName> {
    all.iter()
        .copied()
        .find(|value| name_of(*value) == name)
        .ok_or_else(|| UnknownName(name.to_owned()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_are_read_back_as_the_same_value() {
        for kind in Kind::ALL {
            assert_eq!(kind.as_str().parse(), Ok(kind));
        }
        for format in Format::ALL {
            assert_eq!(format.as_str().parse(), Ok(format));
        }
        for mode in ReadingMode::ALL {
            assert_eq!(mode.as_str().parse(), Ok(mode));
        }
        for state in FileState::ALL {
            assert_eq!(state.as_str().parse(), Ok(state));
        }
    }

    #[test]
    fn unknown_names_are_rejected() {
        assert_eq!("CBZ".parse::<Format>(), Err(UnknownName("CBZ".into())));
        assert_eq!("".parse::<Kind>(), Err(UnknownName(String::new())));
    }
}
