// SPDX-License-Identifier: AGPL-3.0-only

use serde::Serialize;

/// What the server saves about the inside of a CBZ, so that it can list the pages
/// without opening the file (ADR-0017).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CbzManifest {
    /// The pages in reading order.
    pub pages: Vec<ManifestPage>,
    /// Whether the pages go from right to left.
    pub right_to_left: bool,
}

/// An image in the archive.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct ManifestPage {
    /// The place in the archive's list of files, from 0.
    pub entry: u32,
    /// The path inside the archive.
    pub name: String,
}
