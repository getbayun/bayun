// SPDX-License-Identifier: AGPL-3.0-only

//! Types and rules of Bayun. Nothing here reads files, the network or a clock.

mod coverage;
mod fraction;
mod kind;
mod manifest;
mod metadata;
mod names;
mod position;
mod quiet_hours;
mod ranges;

pub use coverage::{Coverage, CoverageUnit, InvalidCoverage};
pub use fraction::{Fraction, FractionOutOfRange};
pub use kind::{FileState, Format, Kind, ReadingMode, UnknownName};
pub use manifest::{CbzManifest, ManifestPage};
pub use metadata::FileMetadata;
pub use names::{
    ComicFile, ComicInFolder, FolderSeries, SequenceNumber, read_folder, search_key, sort_key,
};
pub use position::{Position, TextContext};
pub use quiet_hours::QuietHours;
pub use ranges::split_into_ranges;
