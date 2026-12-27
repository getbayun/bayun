// SPDX-License-Identifier: AGPL-3.0-only

/// Declares row identifiers as separate types, so that the compiler catches
/// a work passed where an edition is expected.
macro_rules! ids {
    ($($name:ident: $what:literal,)*) => {
        $(
            #[doc = concat!("Identifier of ", $what, ".")]
            #[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, sqlx::Type)]
            #[sqlx(transparent)]
            pub struct $name(pub i64);
        )*
    };
}

ids! {
    LibraryId: "a library",
    SeriesId: "a series",
    TitleId: "an additional title of a series",
    SeriesLineId: "a publication line of a series",
    WorkId: "a work",
    EditionId: "an edition",
    RenditionId: "a rendition",
    FileId: "a file",
    UserId: "an account",
    ProfileId: "a profile",
    RunId: "a reading run",
    TokenId: "a device token",
    JobId: "a finished job",
}

/// A moment as Unix time in milliseconds, UTC.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, sqlx::Type)]
#[sqlx(transparent)]
pub struct UnixMillis(pub i64);
