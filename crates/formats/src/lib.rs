// SPDX-License-Identifier: AGPL-3.0-only

//! Readers for the file formats that Bayun supports. Files come from untrusted
//! sources, so every reader has limits and unpacks nothing to disk.

mod cbz;
mod comic_info;
mod natural;

pub use cbz::{Cbz, CbzContent, CbzError, CbzPage, read_cbz};
pub use comic_info::{ComicInfo, ComicInfoError};
