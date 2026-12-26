// SPDX-License-Identifier: AGPL-3.0-only

use std::collections::HashMap;

use bayun_storage::{FileId, KnownFile};

use crate::walk::{FoundFile, Stamp, is_inside};

/// How the files on disk differ from the last scan. No file was opened to tell.
#[derive(Debug, Default, PartialEq, Eq)]
pub(crate) struct Difference {
    /// How many files are the same.
    pub(crate) unchanged: usize,
    /// Files that were missing and are back as they were.
    pub(crate) returned: Vec<FileId>,
    /// Known paths with a different size or time.
    pub(crate) changed: Vec<(FileId, FoundFile)>,
    /// New paths.
    pub(crate) added: Vec<FoundFile>,
    /// Files that are no longer there.
    pub(crate) gone: Vec<FileId>,
}

/// Compares the files of the last scan with the files on disk (ADR-0008).
/// A file at an unreadable path isn't gone, because nothing is known about it.
pub(crate) fn compare(
    known: &[KnownFile],
    found: Vec<FoundFile>,
    unreadable: &[&str],
) -> Difference {
    let mut known_by_path: HashMap<&str, &KnownFile> = known
        .iter()
        .map(|file| (file.relative_path.as_str(), file))
        .collect();

    let mut difference = Difference::default();
    for file in found {
        match known_by_path.remove(file.relative_path.as_str()) {
            None => difference.added.push(file),
            Some(known) if stamp(known) != file.stamp => {
                difference.changed.push((known.id, file));
            }
            Some(known) if known.is_missing => difference.returned.push(known.id),
            Some(_) => difference.unchanged += 1,
        }
    }
    let is_unreadable = |path| unreadable.iter().any(|folder| is_inside(path, folder));
    difference.gone = known_by_path
        .into_values()
        .filter(|file| !file.is_missing && !is_unreadable(&file.relative_path))
        .map(|file| file.id)
        .collect();
    difference
}

fn stamp(file: &KnownFile) -> Stamp {
    Stamp {
        size: file.size,
        mtime_ns: file.mtime_ns,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn known(id: i64, path: &str, is_missing: bool) -> KnownFile {
        KnownFile {
            id: FileId(id),
            relative_path: path.into(),
            size: 10,
            mtime_ns: 100,
            is_missing,
        }
    }

    fn found(path: &str, size: i64, mtime_ns: i64) -> FoundFile {
        FoundFile {
            relative_path: path.into(),
            stamp: Stamp { size, mtime_ns },
        }
    }

    #[test]
    fn every_file_gets_one_answer() {
        let known = [
            known(1, "same", false),
            known(2, "larger", false),
            known(3, "touched", false),
            known(4, "gone", false),
            known(5, "back", true),
            known(6, "back and larger", true),
            known(7, "still missing", true),
        ];
        let on_disk = vec![
            found("same", 10, 100),
            found("larger", 11, 100),
            found("touched", 10, 101),
            found("back", 10, 100),
            found("back and larger", 11, 100),
            found("new", 10, 100),
        ];

        let expected = Difference {
            unchanged: 1,
            returned: vec![FileId(5)],
            changed: vec![
                (FileId(2), found("larger", 11, 100)),
                (FileId(3), found("touched", 10, 101)),
                (FileId(6), found("back and larger", 11, 100)),
            ],
            added: vec![found("new", 10, 100)],
            gone: vec![FileId(4)],
        };
        assert_eq!(compare(&known, on_disk, &[]), expected);
    }

    #[test]
    fn files_in_an_unreadable_folder_are_not_gone() {
        let known = [
            known(1, "Locked/1.cbz", false),
            known(2, "Locked too/1.cbz", false),
        ];
        let difference = compare(&known, Vec::new(), &["Locked"]);
        assert_eq!(difference.gone, [FileId(2)]);
    }
}
