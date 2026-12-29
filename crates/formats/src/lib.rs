// SPDX-License-Identifier: AGPL-3.0-only

//! Readers for the file formats that Bayun supports. Files come from untrusted
//! sources, so every reader has limits and unpacks nothing to disk.

mod cbz;
mod comic_info;
mod natural;
mod thumbnail;

pub use cbz::{
    Cbz, CbzContent, CbzError, CbzPage, PageError, image_type, page_sizes, read_cbz, read_page,
};
pub use comic_info::{ComicInfo, ComicInfoError};
pub use thumbnail::{
    THUMBNAIL_RULES, ThumbnailError, Thumbnails, image_size, make_page_thumbnail, make_thumbnails,
    page_to_jpeg,
};
