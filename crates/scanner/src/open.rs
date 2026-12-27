// SPDX-License-Identifier: AGPL-3.0-only

use std::{
    fs::File,
    io::{self, BufReader},
    path::Path,
};

use bayun_domain::{CbzManifest, FileMetadata, FileState, ManifestPage};
use bayun_formats::{Cbz, CbzError, ComicInfo, read_cbz};

use crate::Problem;

/// A comic after opening its file.
pub(crate) struct OpenedComic {
    pub(crate) state: FileState,
    pub(crate) fingerprint: Option<String>,
    /// Missing when the comic can't be shown.
    pub(crate) manifest: Option<CbzManifest>,
    /// Missing when the file or its metadata is damaged.
    pub(crate) metadata: Option<FileMetadata>,
    pub(crate) problem: Option<Problem>,
}

/// Opens a file. A damaged one is a result too, so that it is saved and not opened
/// again in every scan. Only a failing disk is an error.
pub(crate) fn open(path: &Path) -> io::Result<OpenedComic> {
    let Cbz {
        fingerprint,
        content,
    } = read_cbz(BufReader::new(File::open(path)?));
    let content = match content {
        Ok(content) => content,
        Err(CbzError::Io(error)) => return Err(error),
        Err(error) => {
            return Ok(OpenedComic {
                state: match error {
                    CbzError::Encrypted => FileState::Password,
                    _ => FileState::Corrupt,
                },
                fingerprint,
                manifest: None,
                metadata: None,
                problem: Some(Problem::Comic(error)),
            });
        }
    };
    let pages = content.pages.into_iter().map(|page| ManifestPage {
        entry: page.entry,
        name: page.name,
    });
    let pages = pages.collect();
    let (info, problem) = match content.info {
        Ok(info) => (Some(info.unwrap_or_default()), None),
        Err(error) => (None, Some(Problem::Metadata(error))),
    };
    Ok(OpenedComic {
        state: FileState::Ok,
        fingerprint,
        manifest: Some(CbzManifest {
            pages,
            right_to_left: info.as_ref().is_some_and(|info| info.right_to_left),
        }),
        metadata: info.map(metadata),
        problem,
    })
}

fn metadata(info: ComicInfo) -> FileMetadata {
    FileMetadata {
        title: info.title,
        series: info.series,
        number: info.number,
        volume: info.volume,
        language: info.language,
        publisher: info.publisher,
        published: info.published,
    }
}
