// SPDX-License-Identifier: AGPL-3.0-only

use std::{
    fs::{self, DirEntry, Metadata},
    io,
    path::Path,
    time::{SystemTime, UNIX_EPOCH},
};

use crate::{Problem, live::Run};

/// Folders where systems keep deleted files.
const BIN_FOLDERS: [&str; 2] = ["#recycle", "$RECYCLE.BIN"];

/// A file on disk.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct FoundFile {
    /// The path inside the library, with `/` between folders on every system.
    pub(crate) relative_path: String,
    pub(crate) stamp: Stamp,
}

/// What changes when the contents of a file change.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct Stamp {
    pub(crate) size: i64,
    pub(crate) mtime_ns: i64,
}

impl Stamp {
    pub(crate) fn read(path: &Path) -> io::Result<Self> {
        Self::from_metadata(&fs::metadata(path)?)
    }

    fn from_metadata(metadata: &Metadata) -> io::Result<Self> {
        Ok(Self {
            size: i64::try_from(metadata.len()).unwrap_or(i64::MAX),
            mtime_ns: unix_nanos(metadata.modified()?),
        })
    }
}

/// The comics in a folder and everything that couldn't be checked.
#[derive(Debug, Default)]
pub(crate) struct Walk {
    pub(crate) files: Vec<FoundFile>,
    pub(crate) skipped_cbr: usize,
    /// Paths that couldn't be read. Nothing is known about the files there.
    pub(crate) problems: Vec<(String, Problem)>,
}

/// Lists the comics in a folder of a library and below it. An empty `folder` is
/// the whole library. When the scan is stopped, the list isn't complete.
pub(crate) fn walk(root: &Path, folder: &str, run: &Run) -> Walk {
    let is_gone =
        fs::metadata(root.join(folder)).is_err_and(|error| error.kind() == io::ErrorKind::NotFound);
    if is_gone {
        return Walk::default();
    }
    walk_existing(root, vec![folder.to_owned()], run)
}

/// Lists folders that were there a moment ago. If one is gone now, its disk may
/// have been disconnected, so that is a problem and not an empty folder.
fn walk_existing(root: &Path, mut folders: Vec<String>, run: &Run) -> Walk {
    let mut walk = Walk::default();
    while let Some(folder) = folders.pop() {
        if run.is_stopped() {
            break;
        }
        if let Err(error) = list(root, &folder, &mut folders, &mut walk) {
            walk.problems.push((folder, Problem::Unreadable(error)));
        }
    }
    walk
}

fn list(root: &Path, folder: &str, folders: &mut Vec<String>, walk: &mut Walk) -> io::Result<()> {
    for entry in fs::read_dir(root.join(folder))? {
        let entry = entry?;
        let name = entry.file_name();
        let Some(name) = name.to_str() else {
            let path = join(folder, &name.to_string_lossy());
            walk.problems.push((path, Problem::NameNotUnicode));
            continue;
        };
        if is_ignored(name) {
            continue;
        }
        let path = join(folder, name);
        match inspect(&entry, name) {
            Ok(Entry::Folder) => folders.push(path),
            Ok(Entry::Comic(stamp)) => walk.files.push(FoundFile {
                relative_path: path,
                stamp,
            }),
            Ok(Entry::Cbr) => walk.skipped_cbr += 1,
            Ok(Entry::Other) => {}
            Err(error) => walk.problems.push((path, Problem::Unreadable(error))),
        }
    }
    Ok(())
}

enum Entry {
    Folder,
    Comic(Stamp),
    Cbr,
    Other,
}

fn inspect(entry: &DirEntry, name: &str) -> io::Result<Entry> {
    // Links to folders aren't followed, because they can lead in a circle.
    if entry.file_type()?.is_dir() {
        return Ok(Entry::Folder);
    }
    if has_extension(name, "cbr") {
        return Ok(Entry::Cbr);
    }
    if !is_comic(name) {
        return Ok(Entry::Other);
    }
    // Unlike the entry, this follows a link to a file.
    let metadata = fs::metadata(entry.path())?;
    if metadata.is_file() {
        Ok(Entry::Comic(Stamp::from_metadata(&metadata)?))
    } else {
        Ok(Entry::Other)
    }
}

/// Whether a file or folder is left out with everything in it. Hidden files include
/// unfinished downloads and the `._` files of macOS.
pub(crate) fn is_ignored(name: &str) -> bool {
    name.starts_with('.') || BIN_FOLDERS.contains(&name)
}

pub(crate) fn is_comic(name: &str) -> bool {
    has_extension(name, "cbz")
}

fn has_extension(name: &str, wanted: &str) -> bool {
    Path::new(name)
        .extension()
        .is_some_and(|extension| extension.eq_ignore_ascii_case(wanted))
}

fn join(folder: &str, name: &str) -> String {
    if folder.is_empty() {
        name.to_owned()
    } else {
        format!("{folder}/{name}")
    }
}

/// Whether a path is a folder's own path or lies below it. An empty `folder` is
/// the whole library.
pub(crate) fn is_inside(path: &str, folder: &str) -> bool {
    folder.is_empty()
        || path
            .strip_prefix(folder)
            .is_some_and(|rest| rest.is_empty() || rest.starts_with('/'))
}

/// The last part of a path inside a library.
pub(crate) fn file_name(path: &str) -> &str {
    path.rsplit('/').next().unwrap_or(path)
}

fn unix_nanos(time: SystemTime) -> i64 {
    match time.duration_since(UNIX_EPOCH) {
        Ok(after) => i64::try_from(after.as_nanos()).unwrap_or(i64::MAX),
        Err(before) => i64::try_from(before.duration().as_nanos()).map_or(i64::MIN, |nanos| -nanos),
    }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use super::*;

    #[test]
    fn a_folder_with_a_similar_name_is_not_inside() {
        assert!(is_inside("Senvar/1.cbz", "Senvar"));
        assert!(is_inside("Senvar", "Senvar"));
        assert!(is_inside("Senvar/1.cbz", ""));
        assert!(!is_inside("Senvar Deluxe/1.cbz", "Senvar"));
        assert!(!is_inside("Senva", "Senvar"));
    }

    #[test]
    fn a_folder_that_disappears_during_the_walk_is_a_problem() -> io::Result<()> {
        let root = tempfile::tempdir()?;
        fs::create_dir(root.path().join("Here"))?;
        fs::write(root.path().join("Here/1.cbz"), "")?;

        let walk = walk_existing(
            root.path(),
            vec!["Here".into(), "Gone".into()],
            &Run::default(),
        );

        assert_eq!(walk.files.len(), 1);
        assert!(matches!(
            walk.problems.as_slice(),
            [(path, Problem::Unreadable(_))] if path == "Gone"
        ));
        Ok(())
    }

    #[test]
    fn times_before_1970_are_negative() {
        let second = Duration::from_secs(1);
        assert_eq!(unix_nanos(UNIX_EPOCH + second), 1_000_000_000);
        assert_eq!(unix_nanos(UNIX_EPOCH - second), -1_000_000_000);
    }
}
