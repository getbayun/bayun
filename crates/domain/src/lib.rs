// SPDX-License-Identifier: AGPL-3.0-only

//! Types and rules of Bayun. Nothing here reads files, the network or a clock.

mod coverage;
mod fraction;
mod kind;
mod manifest;
mod position;

pub use coverage::{Coverage, CoverageUnit, InvalidCoverage};
pub use fraction::{Fraction, FractionOutOfRange};
pub use kind::{FileState, Format, Kind, UnknownName};
pub use manifest::{CbzManifest, ManifestPage};
pub use position::{Position, TextContext};
