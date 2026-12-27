// SPDX-License-Identifier: AGPL-3.0-only

use std::{
    collections::HashSet,
    error::Error,
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
    time::Duration,
};

use bayun_domain::Kind;
use bayun_formats::{CbzError, ComicInfoError};
use bayun_storage::{
    Database, FileContents, FileId, FileProblem, KnownFile, LibraryId, MissingFile, UnixMillis,
};
use tokio::{
    sync::Mutex,
    task::{JoinError, spawn_blocking},
    time::sleep,
};

use crate::{
    compare::{Difference, compare},
    covers::Cache,
    live::Run,
    open::{OpenedComic, open},
    place::place_comics,
    walk::{FoundFile, Stamp, Walk, file_name, is_inside, walk},
};

/// How long a new file has to stay the same before it is read (ADR-0042).
const SETTLE_TIME: Duration = Duration::from_secs(2);

/// Scans libraries, one at a time.
#[derive(Debug)]
pub struct Scanner {
    pub(crate) database: Database,
    pub(crate) settle_time: Duration,
    pub(crate) one_at_a_time: Mutex<()>,
    pub(crate) cache: Option<Cache>,
}

/// What a scan did.
#[derive(Debug, Default)]
pub struct ScanReport {
    /// Files that are the same as before.
    pub unchanged: usize,
    /// New comics.
    pub added: usize,
    /// Files with new contents in the same place.
    pub changed: usize,
    /// Files recognised in a new place.
    pub moved: usize,
    /// Files that were missing and are back.
    pub returned: usize,
    /// Files that are gone from their place. Some of them may be counted as moved too.
    pub gone: usize,
    /// Files that are gone and weren't recognised in another place.
    pub missing: usize,
    /// CBR files, which Bayun doesn't open. They have to be converted to CBZ first.
    pub skipped_cbr: usize,
    /// Paths inside the library that need attention. They don't stop the scan.
    pub problems: Vec<(String, Problem)>,
    /// Whether the previous scan of the folder didn't know some of the problems.
    pub has_new_problems: bool,
}

impl ScanReport {
    /// Whether the scan is worth keeping in the history (ADR-0073).
    pub(crate) fn found_something(&self) -> bool {
        self.has_new_problems
            || self.added + self.changed + self.moved + self.returned + self.gone > 0
    }
}

/// What needs attention in a file or folder.
#[derive(Debug, thiserror::Error)]
#[non_exhaustive]
pub enum Problem {
    /// The disk or permissions don't let the server read it. What is known about
    /// it stays, and the next scan tries again.
    #[error("it can't be read")]
    Unreadable(#[source] io::Error),
    /// The name can't be saved as text.
    #[error("the name isn't valid Unicode")]
    NameNotUnicode,
    /// Something is still writing the file. The next scan reads it.
    #[error("the file is still changing")]
    StillChanging,
    /// The file is in the catalogue, but it can't be opened.
    #[error("the comic can't be opened")]
    Comic(#[source] CbzError),
    /// The comic can be opened, but its metadata was left out.
    #[error("the metadata can't be read")]
    Metadata(#[source] ComicInfoError),
    /// A newer revision of the same scan is shown instead.
    #[error("a newer revision replaced it: {by}")]
    Replaced {
        /// The path of the newer file.
        by: String,
    },
    /// The name has a number without `c`, but other files in the folder are marked
    /// as chapters. The comic is shown among them.
    #[error("the number has no chapter marker, unlike in other files of the folder")]
    NoChapterMarker,
    /// Another comic in the series has the same number. Both are shown.
    #[error("another comic has the same number: {other}")]
    SameNumber {
        /// The path of the other file.
        other: String,
    },
}

impl Problem {
    /// The name in the database and the API.
    fn name(&self) -> &'static str {
        match self {
            Self::Unreadable(_) => "unreadable",
            Self::NameNotUnicode => "name_not_unicode",
            Self::StillChanging => "still_changing",
            Self::Comic(CbzError::Encrypted) => "password",
            Self::Comic(_) => "damaged",
            Self::Metadata(_) => "metadata",
            Self::Replaced { .. } => "replaced",
            Self::NoChapterMarker => "no_chapter_marker",
            Self::SameNumber { .. } => "same_number",
        }
    }

    /// The path of the other file or the cause.
    fn detail(&self) -> Option<String> {
        match self {
            Self::Replaced { by: other } | Self::SameNumber { other } => Some(other.clone()),
            problem => problem.source().map(with_causes),
        }
    }

    /// Whether only opening the file shows it. Such a problem is saved with the file,
    /// because an unchanged file isn't opened again.
    const fn is_in_contents(&self) -> bool {
        matches!(self, Self::Comic(_) | Self::Metadata(_))
    }
}

/// An error with everything that caused it.
pub(crate) fn with_causes(error: &(dyn Error + 'static)) -> String {
    let mut text = error.to_string();
    let mut source = error.source();
    while let Some(cause) = source {
        text = format!("{text}: {cause}");
        source = cause.source();
    }
    text
}

/// Why a scan stopped.
#[derive(Debug, thiserror::Error)]
#[non_exhaustive]
pub enum ScanError {
    /// There is no such library.
    #[error("the library doesn't exist")]
    NoLibrary,
    /// The library's folder can't be opened. Nothing was marked as missing.
    #[error("the library's folder isn't available")]
    RootUnavailable(#[source] io::Error),
    /// The library had files and now has none, so its disk is probably not
    /// mounted. Nothing was marked as missing.
    #[error("the library's folder is unexpectedly empty")]
    UnexpectedlyEmpty,
    /// The database failed. What was saved before stays, and the next scan does the rest.
    #[error("the database failed")]
    Database(#[from] bayun_storage::Error),
    /// A task that reads files crashed.
    #[error("reading files failed")]
    Task(#[from] JoinError),
    /// The server is stopping or the library was removed.
    #[error("the scan was stopped")]
    Stopped,
}

impl ScanError {
    /// The name in the history and the API.
    pub(crate) const fn name(&self) -> &'static str {
        match self {
            Self::NoLibrary => "no_library",
            Self::RootUnavailable(_) => "folder_unavailable",
            Self::UnexpectedlyEmpty => "folder_empty",
            Self::Database(_) | Self::Task(_) => "internal",
            Self::Stopped => "stopped",
        }
    }
}

type Result<T> = std::result::Result<T, ScanError>;

/// The library that is being scanned.
struct Target {
    id: LibraryId,
    root: PathBuf,
    /// The kind of every comic found here.
    kind: Kind,
}

impl Scanner {
    /// Creates a scanner that saves to the database.
    #[must_use]
    pub fn new(database: Database) -> Self {
        Self {
            database,
            settle_time: SETTLE_TIME,
            one_at_a_time: Mutex::new(()),
            cache: None,
        }
    }

    /// Changes how long a new file has to stay the same before it is read.
    #[must_use]
    pub fn with_settle_time(self, settle_time: Duration) -> Self {
        Self {
            settle_time,
            ..self
        }
    }

    /// Makes thumbnails and keeps them in this folder, which can be deleted. Without it,
    /// comics have no covers.
    #[must_use]
    pub fn with_cache_dir(self, folder: &Path) -> Self {
        Self {
            cache: Some(Cache::new(folder)),
            ..self
        }
    }

    /// Scans a whole library.
    ///
    /// # Errors
    ///
    /// When the library's folder is unavailable or unexpectedly empty, or the
    /// database fails.
    pub async fn scan_library(&self, library: LibraryId, now: UnixMillis) -> Result<ScanReport> {
        self.scan_folder(library, "", now).await
    }

    /// Scans one folder of a library with everything below it. The path is
    /// relative to the library, with `/` between folders.
    ///
    /// # Errors
    ///
    /// As in [`Scanner::scan_library`].
    pub async fn scan_folder(
        &self,
        library: LibraryId,
        folder: &str,
        now: UnixMillis,
    ) -> Result<ScanReport> {
        let _turn = self.one_at_a_time.lock().await;
        self.scan(library, folder, now, &Arc::default()).await
    }

    /// Scans a folder. The caller holds `one_at_a_time`.
    pub(crate) async fn scan(
        &self,
        library: LibraryId,
        folder: &str,
        now: UnixMillis,
        run: &Arc<Run>,
    ) -> Result<ScanReport> {
        let target = self.target(library).await?;
        let known = self.database.known_files(library).await?;

        let mut folder = folder;
        let mut found = walk_library(&target.root, folder, run).await?;
        if found.files.is_empty() && !folder.is_empty() {
            // The folder is gone or a disk isn't mounted. The whole library tells which.
            folder = "";
            found = walk_library(&target.root, folder, run).await?;
        }
        if found.files.is_empty() && known.iter().any(|file| !file.is_missing) {
            return Err(ScanError::UnexpectedlyEmpty);
        }

        let (inside, outside): (Vec<_>, Vec<_>) = known
            .into_iter()
            .partition(|file| is_inside(&file.relative_path, folder));
        let total = found.files.len();
        run.found(total);
        let unreadable: Vec<_> = found.problems.iter().map(|(path, _)| &**path).collect();
        let mut difference = compare(&inside, found.files, &unreadable);
        let mut report = ScanReport {
            skipped_cbr: found.skipped_cbr,
            problems: found.problems,
            ..ScanReport::default()
        };
        self.wait_until_settled(&target.root, &mut difference, &mut report)
            .await?;
        let moved_out = moved_out(&target.root, outside, &difference.added).await?;
        difference.gone.extend(moved_out);
        run.checked(total - difference.added.len() - difference.changed.len());
        self.save(&target, difference, now, &mut report, run)
            .await?;
        place_comics(&self.database, target.id, folder, now, &mut report.problems).await?;
        let problems = report.problems.iter();
        let problems: Vec<_> = problems
            .filter(|(_, problem)| !problem.is_in_contents())
            .map(|(path, problem)| FileProblem {
                relative_path: path.clone(),
                problem: problem.name().into(),
                detail: problem.detail(),
            })
            .collect();
        report.has_new_problems = self
            .database
            .save_scan_problems(target.id, folder, &problems)
            .await?;
        Ok(report)
    }

    async fn target(&self, id: LibraryId) -> Result<Target> {
        let library = self.database.library(id).await?;
        let library = library.ok_or(ScanError::NoLibrary)?;
        Ok(Target {
            id,
            root: library.root_path.into(),
            kind: match library.default_kind {
                Kind::Magazine => Kind::Magazine,
                _ => Kind::Comic,
            },
        })
    }

    /// Leaves out the files that something is still writing.
    async fn wait_until_settled(
        &self,
        root: &Path,
        difference: &mut Difference,
        report: &mut ScanReport,
    ) -> Result<()> {
        let changed = difference.changed.iter().map(|(_, file)| file);
        let files: Vec<_> = difference.added.iter().chain(changed).cloned().collect();
        if files.is_empty() {
            return Ok(());
        }
        sleep(self.settle_time).await;
        let root = root.to_owned();
        let changing: HashSet<String> = spawn_blocking(move || {
            // A file that can't be read is reported when it is opened.
            let is_changing = |file: &FoundFile| {
                Stamp::read(&root.join(&file.relative_path)).is_ok_and(|stamp| stamp != file.stamp)
            };
            files
                .into_iter()
                .filter(is_changing)
                .map(|file| file.relative_path)
                .collect()
        })
        .await?;
        let is_settled = |file: &FoundFile| !changing.contains(&file.relative_path);
        difference.added.retain(is_settled);
        difference.changed.retain(|(_, file)| is_settled(file));
        let problems = changing
            .into_iter()
            .map(|path| (path, Problem::StillChanging));
        report.problems.extend(problems);
        Ok(())
    }

    async fn save(
        &self,
        target: &Target,
        difference: Difference,
        now: UnixMillis,
        report: &mut ScanReport,
        run: &Run,
    ) -> Result<()> {
        // Missing files go first, so that a new path can be recognised as a move.
        self.database.mark_missing(&difference.gone, now).await?;
        self.database.mark_found(&difference.returned).await?;
        report.unchanged = difference.unchanged;
        report.returned = difference.returned.len();
        report.gone = difference.gone.len();
        let mut gone: HashSet<_> = difference.gone.into_iter().collect();

        for (id, file) in difference.changed {
            run.go_on()?;
            self.save_changed(target, id, &file, report).await?;
            run.checked(1);
        }
        if !difference.added.is_empty() {
            let mut missing = self.database.missing_files().await?;
            for file in difference.added {
                run.go_on()?;
                let origin = self
                    .save_added(target, &file, &mut missing, now, report)
                    .await?;
                if let Some(origin) = origin {
                    gone.remove(&origin);
                }
                run.checked(1);
            }
        }
        report.missing = gone.len();
        Ok(())
    }

    async fn save_changed(
        &self,
        target: &Target,
        id: FileId,
        file: &FoundFile,
        report: &mut ScanReport,
    ) -> Result<()> {
        let Some((comic, problem)) = open_comic(target, file, report).await? else {
            return Ok(());
        };
        self.database
            .replace_contents(id, &contents(file, comic, problem))
            .await?;
        report.changed += 1;
        Ok(())
    }

    /// Saves a new file. When it was moved, returns the file it was.
    async fn save_added(
        &self,
        target: &Target,
        file: &FoundFile,
        missing: &mut Vec<MissingFile>,
        now: UnixMillis,
        report: &mut ScanReport,
    ) -> Result<Option<FileId>> {
        let path = &file.relative_path;
        let Some((comic, problem)) = open_comic(target, file, report).await? else {
            return Ok(None);
        };
        let origin = comic
            .fingerprint
            .as_deref()
            .and_then(|fingerprint| take_origin(missing, fingerprint, file));
        if let Some(origin) = origin {
            self.database
                .move_file(origin.id, target.id, path, file.stamp.mtime_ns, now)
                .await?;
            report.moved += 1;
            return Ok(Some(origin.id));
        }
        // The final title comes with the place in the series.
        let title = file_name(path);
        self.database
            .add_comic(
                target.id,
                path,
                target.kind,
                title,
                &contents(file, comic, problem),
            )
            .await?;
        report.added += 1;
        Ok(None)
    }
}

/// Finds the missing file with the same contents and takes it off the list, so that
/// a second copy becomes a new comic. Of several, one with the same name wins.
fn take_origin(
    missing: &mut Vec<MissingFile>,
    fingerprint: &str,
    new: &FoundFile,
) -> Option<MissingFile> {
    let is_same =
        |file: &MissingFile| file.size == new.stamp.size && file.fingerprint == fingerprint;
    let has_name =
        |file: &MissingFile| file_name(&file.relative_path) == file_name(&new.relative_path);
    let index = missing
        .iter()
        .position(|file| is_same(file) && has_name(file))
        .or_else(|| missing.iter().position(is_same))?;
    Some(missing.remove(index))
}

/// Finds files outside the scanned folder that are gone and may be the origin of
/// a new file. Without this, a file moved between folders would look like a copy
/// until its old folder is scanned.
async fn moved_out(
    root: &Path,
    outside: Vec<KnownFile>,
    added: &[FoundFile],
) -> Result<Vec<FileId>> {
    let sizes: HashSet<i64> = added.iter().map(|file| file.stamp.size).collect();
    let root = root.to_owned();
    let gone = spawn_blocking(move || {
        let is_gone = |file: &KnownFile| {
            fs::metadata(root.join(&file.relative_path))
                .is_err_and(|error| error.kind() == io::ErrorKind::NotFound)
        };
        outside
            .into_iter()
            .filter(|file| !file.is_missing && sizes.contains(&file.size) && is_gone(file))
            .map(|file| file.id)
            .collect()
    });
    Ok(gone.await?)
}

async fn walk_library(root: &Path, folder: &str, run: &Arc<Run>) -> Result<Walk> {
    let (root, folder) = (root.to_owned(), folder.to_owned());
    let run = Arc::clone(run);
    spawn_blocking(move || {
        fs::read_dir(&root).map_err(ScanError::RootUnavailable)?;
        let found = walk(&root, &folder, &run);
        run.go_on()?;
        Ok(found)
    })
    .await?
}

/// The name and detail of a problem in the contents of a file.
type SavedProblem = (String, String);

/// Opens a comic and reports its problems. Returns nothing when the disk failed.
async fn open_comic(
    target: &Target,
    file: &FoundFile,
    report: &mut ScanReport,
) -> Result<Option<(OpenedComic, Option<SavedProblem>)>> {
    let path = target.root.join(&file.relative_path);
    let (comic, problem) = match spawn_blocking(move || open(&path)).await? {
        Ok(mut comic) => {
            let problem = comic.problem.take();
            (Some(comic), problem)
        }
        Err(error) => (None, Some(Problem::Unreadable(error))),
    };
    let saved = problem.as_ref().map(|problem| {
        (
            problem.name().to_owned(),
            problem.detail().unwrap_or_default(),
        )
    });
    let problem = problem.map(|problem| (file.relative_path.clone(), problem));
    report.problems.extend(problem);
    Ok(comic.map(|comic| (comic, saved)))
}

fn contents(file: &FoundFile, comic: OpenedComic, problem: Option<SavedProblem>) -> FileContents {
    FileContents {
        problem,
        size: file.stamp.size,
        mtime_ns: file.stamp.mtime_ns,
        fingerprint: comic.fingerprint,
        state: comic.state,
        manifest: comic.manifest,
        metadata: comic.metadata,
    }
}
