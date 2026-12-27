// SPDX-License-Identifier: AGPL-3.0-only

//! Keeps the catalogue in step with the files on disk. The files are only read.

mod compare;
mod hash;
mod open;
mod place;
mod scan;
mod walk;
mod watch;

pub use scan::{Problem, ScanError, ScanReport, Scanner};
pub use watch::Notice;
