// SPDX-License-Identifier: AGPL-3.0-only

//! Keeps the catalogue in step with the files on disk. The files are only read.

mod compare;
mod covers;
mod live;
mod open;
mod page_sizes;
mod place;
mod quiet;
mod scan;
mod scans;
mod walk;
mod watch;

pub use covers::ThumbnailSize;
pub use live::{ActiveJob, ActiveState, Live};
pub use scan::{Problem, ScanError, ScanReport, Scanner};
pub use scans::Scans;
pub use watch::Notice;
