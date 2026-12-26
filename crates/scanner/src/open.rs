// SPDX-License-Identifier: AGPL-3.0-only

use std::{
    fs::File,
    io::{self, BufReader},
    path::Path,
};

use bayun_domain::{CbzManifest, FileState, ManifestPage};
use bayun_formats::{CbzError, ComicInfo, read_cbz};
use bayun_storage::{ComicDescription, Publication};

use crate::{Problem, walk::file_name};

/// A comic after opening its file.
pub(crate) struct OpenedComic {
    pub(crate) state: FileState,
    /// Missing when the comic can't be shown.
    pub(crate) manifest: Option<CbzManifest>,
    /// Missing when the file or its metadata is damaged.
    pub(crate) description: Option<ComicDescription>,
    pub(crate) problem: Option<Problem>,
}

/// Opens a file. A damaged one is a result too, so that it is saved and not opened
/// again in every scan. Only a failing disk is an error.
pub(crate) fn open(path: &Path, relative_path: &str) -> io::Result<OpenedComic> {
    let content = match read_cbz(BufReader::new(File::open(path)?)) {
        Ok(content) => content,
        Err(CbzError::Io(error)) => return Err(error),
        Err(error) => {
            return Ok(OpenedComic {
                state: match error {
                    CbzError::Encrypted => FileState::Password,
                    _ => FileState::Corrupt,
                },
                manifest: None,
                description: None,
                problem: Some(Problem::Comic(error)),
            });
        }
    };
    let pages = content.pages.into_iter().map(|page| ManifestPage {
        entry: page.entry,
        name: page.name,
    });
    let manifest = CbzManifest::V1 {
        pages: pages.collect(),
    };
    let (description, problem) = match content.info {
        Ok(info) => (Some(describe(relative_path, info)), None),
        Err(error) => (None, Some(Problem::Metadata(error))),
    };
    Ok(OpenedComic {
        state: FileState::Ok,
        manifest: Some(manifest),
        description,
        problem,
    })
}

// shortcut: the title is always the file name and there is no series, use the
// other fields of ComicInfo.xml when ADR-0065 is accepted
pub(crate) fn describe(relative_path: &str, info: Option<ComicInfo>) -> ComicDescription {
    let name = file_name(relative_path);
    let title = name.rsplit_once('.').map_or(name, |(stem, _)| stem);
    let info = info.unwrap_or_default();
    ComicDescription {
        title: title.to_owned(),
        sort_title: title.to_lowercase(),
        publication: Publication {
            language: info.language,
            publisher: info.publisher,
            published: info.published,
        },
    }
}
