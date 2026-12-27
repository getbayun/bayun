// SPDX-License-Identifier: AGPL-3.0-only

//! Keeps a library up to date: a scan at the start, periodic ones and one for
//! every change that the system reports (ADR-0042).

use std::{
    collections::BTreeSet,
    convert::Infallible,
    fs,
    path::{Path, PathBuf},
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use bayun_storage::{LibraryId, UnixMillis};
use notify::{
    Config, ErrorKind, Event, EventKind, EventKindMask, RecommendedWatcher, RecursiveMode, Watcher,
    event::{CreateKind, ModifyKind},
};
use tokio::{
    select,
    sync::{
        Notify,
        mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel},
    },
    task::spawn_blocking,
    time::{Instant, sleep_until, timeout_at},
};

use crate::{
    Problem, ScanError, ScanReport, Scanner,
    walk::{is_comic, is_ignored, is_inside},
};

/// How long changes can go on before they are scanned anyway.
const LONGEST_WAIT: Duration = Duration::from_secs(60);
/// The first repeated scan after a problem waits this many settle times. The next
/// ones wait twice as long each.
const RETRY_FACTOR: u32 = 15;
const LONGEST_DELAY: Duration = Duration::from_hours(24);

/// What happened while a library was kept up to date.
#[derive(Debug)]
#[non_exhaustive]
pub enum Notice {
    /// A folder was scanned. An empty path is the whole library.
    Scanned {
        /// The path inside the library.
        folder: String,
        /// What the scan did.
        report: ScanReport,
    },
    /// A scan or computing hashes failed. It will be repeated.
    Failed(ScanError),
    /// The system doesn't let the server watch so many folders. Changes in some of
    /// them wait for the periodic scan. On Linux, a higher
    /// `fs.inotify.max_user_watches` helps.
    WatchLimit,
    /// Some folders can't be watched. Their changes wait for the periodic scan.
    NotWatched(notify::Error),
}

/// A message from the system's watcher.
enum Signal {
    /// Something changed in this folder.
    Changed(String),
    Failed(notify::Error),
}

impl Scanner {
    /// Scans a library now, periodically and after every change in its folders, and
    /// computes the missing hashes in between. Runs until it is dropped or the
    /// library is deleted.
    ///
    /// The interval of the periodic scan is read before each one, so a shorter one
    /// needs a new call to work at once.
    ///
    /// # Errors
    ///
    /// When the library doesn't exist. Other problems are only reported.
    pub async fn keep_up_to_date(
        &self,
        library: LibraryId,
        report: impl Fn(Notice),
    ) -> Result<Infallible, ScanError> {
        let scanned = Notify::new();
        // The first hashes of a large library take hours, so scans don't wait for them.
        let hashes = async {
            loop {
                scanned.notified().await;
                if let Err(error) = self.hash_new_files(library).await {
                    report(Notice::Failed(error));
                }
            }
        };
        select! {
            result = self.keep_scanning(library, &report, &scanned) => result,
            never = hashes => never,
        }
    }

    async fn keep_scanning(
        &self,
        library: LibraryId,
        report: &impl Fn(Notice),
        scanned: &Notify,
    ) -> Result<Infallible, ScanError> {
        let (sender, mut signals) = unbounded_channel();
        let mut watcher = None;
        let mut folders = BTreeSet::from([String::new()]);
        let mut next_full = Instant::now();
        let mut retry = Retry::new(self.settle_time * RETRY_FACTOR);
        loop {
            for folder in outermost(&folders) {
                if folder.is_empty() {
                    let settings = self.database.library(library).await;
                    let interval = match settings {
                        Ok(Some(settings)) => {
                            // Watching starts before the scan, so that nothing is missed
                            // between them. It starts again every time, because it ends
                            // quietly when a disk is disconnected. The old one goes first,
                            // because the system limits their number.
                            drop(watcher.take());
                            watcher = watch(settings.root_path.into(), &sender, report).await?;
                            settings.scan_interval
                        }
                        Ok(None) => return Err(ScanError::NoLibrary),
                        Err(error) => {
                            report(Notice::Failed(error.into()));
                            LONGEST_WAIT
                        }
                    };
                    next_full = Instant::now() + interval;
                }
                match self.scan_folder(library, folder, now()).await {
                    Ok(result) => {
                        retry.scanned(folder, &result);
                        report(Notice::Scanned {
                            folder: folder.clone(),
                            report: result,
                        });
                    }
                    Err(ScanError::NoLibrary) => return Err(ScanError::NoLibrary),
                    Err(error) => {
                        retry.add(String::new());
                        report(Notice::Failed(error));
                    }
                }
                scanned.notify_one();
            }
            folders = self
                .next_folders(&mut signals, next_full, &mut retry, report)
                .await;
        }
    }

    /// Waits for something to scan.
    async fn next_folders(
        &self,
        signals: &mut UnboundedReceiver<Signal>,
        next_full: Instant,
        retry: &mut Retry,
        report: &impl Fn(Notice),
    ) -> BTreeSet<String> {
        let mut folders = BTreeSet::new();
        while folders.is_empty() {
            let retry_at = retry.at.unwrap_or(next_full);
            select! {
                signal = signals.recv() => match signal {
                    Some(Signal::Changed(folder)) => {
                        folders.insert(folder);
                    }
                    Some(Signal::Failed(error)) => {
                        report(notice(error));
                        retry.add_after_watch_error();
                    }
                    // Not possible, because `keep_scanning` holds a sender.
                    None => sleep_until(next_full).await,
                },
                () = sleep_until(next_full) => {
                    folders.insert(String::new());
                }
                () = sleep_until(retry_at) => folders.extend(retry.take()),
            }
        }
        // Copying a folder causes many changes. One scan after the last is enough.
        let latest = Instant::now() + LONGEST_WAIT;
        loop {
            let quiet = (Instant::now() + self.settle_time).min(latest);
            match timeout_at(quiet, signals.recv()).await {
                Ok(Some(Signal::Changed(folder))) => {
                    folders.insert(folder);
                }
                Ok(Some(Signal::Failed(error))) => {
                    report(notice(error));
                    retry.add_after_watch_error();
                }
                Ok(None) | Err(_) => return folders,
            }
            if Instant::now() >= latest {
                return folders;
            }
        }
    }
}

/// Folders to scan again, because something in them couldn't be read. There may be
/// no event when it can, for example at the end of a copy over a network.
struct Retry {
    folders: BTreeSet<String>,
    at: Option<Instant>,
    first_delay: Duration,
    delay: Duration,
    /// Grows until the server restarts. Watching starts again with every full scan,
    /// so a folder that can't be watched brings its error back after a good scan.
    watch_delay: Duration,
}

impl Retry {
    fn new(first_delay: Duration) -> Self {
        Self {
            folders: BTreeSet::new(),
            at: None,
            first_delay,
            delay: first_delay,
            watch_delay: first_delay,
        }
    }

    fn add_after_watch_error(&mut self) {
        // Many folders can fail at once, and one scan is enough for them.
        if self.folders.insert(String::new()) {
            let at = Instant::now() + self.watch_delay;
            self.at = Some(self.at.map_or(at, |earlier| earlier.min(at)));
            self.watch_delay = (self.watch_delay * 2).min(LONGEST_DELAY);
        }
    }

    fn add(&mut self, folder: String) {
        self.folders.insert(folder);
        if self.at.is_none() {
            self.at = Some(Instant::now() + self.delay);
            self.delay = (self.delay * 2).min(LONGEST_DELAY);
        }
    }

    fn take(&mut self) -> BTreeSet<String> {
        self.at = None;
        std::mem::take(&mut self.folders)
    }

    fn scanned(&mut self, folder: &str, report: &ScanReport) {
        self.folders.retain(|waiting| !is_inside(waiting, folder));
        for (path, problem) in &report.problems {
            if matches!(problem, Problem::Unreadable(_) | Problem::StillChanging) {
                self.add(parent(path).to_owned());
            }
        }
        if self.folders.is_empty() {
            self.at = None;
            self.delay = self.first_delay;
        }
    }
}

/// Starts watching. When that works only in part, the rest is still useful.
async fn watch(
    root: PathBuf,
    sender: &UnboundedSender<Signal>,
    report: &impl Fn(Notice),
) -> Result<Option<RecommendedWatcher>, ScanError> {
    let sender = sender.clone();
    let result = spawn_blocking(move || {
        // Some systems report real paths, without links.
        let root = fs::canonicalize(&root).unwrap_or(root);
        // Reading files isn't a change. Without this, every scan could cause another one.
        let config = Config::default()
            .with_event_kinds(EventKindMask::CORE)
            .with_follow_symlinks(false);
        let top = root.clone();
        let handler = move |event: notify::Result<Event>| {
            let signals = match event {
                Ok(event) => changed_folders(&root, &event)
                    .into_iter()
                    .map(Signal::Changed)
                    .collect(),
                Err(error) => vec![Signal::Failed(error)],
            };
            for signal in signals {
                // It fails only when nobody waits for changes any more.
                let _ = sender.send(signal);
            }
        };
        let mut watcher = RecommendedWatcher::new(handler, config)?;
        let result = watcher.watch(&top, RecursiveMode::Recursive);
        Ok::<_, notify::Error>((watcher, result))
    })
    .await?;
    let (watcher, problem) = match result {
        Ok((watcher, result)) => (Some(watcher), result.err()),
        Err(error) => (None, Some(error)),
    };
    if let Some(error) = problem {
        report(notice(error));
    }
    Ok(watcher)
}

fn notice(error: notify::Error) -> Notice {
    match error.kind {
        ErrorKind::MaxFilesWatch => Notice::WatchLimit,
        _ => Notice::NotWatched(error),
    }
}

/// The folders to scan after an event.
fn changed_folders(root: &Path, event: &Event) -> BTreeSet<String> {
    if event.need_rescan() {
        return BTreeSet::from([String::new()]);
    }
    let changed = event.paths.iter();
    changed
        .filter_map(|path| changed_folder(root, path, event.kind))
        .collect()
}

fn changed_folder(root: &Path, path: &Path, kind: EventKind) -> Option<String> {
    let relative = path.strip_prefix(root).ok().and_then(|path| {
        let parts: Option<Vec<_>> = path.iter().map(|part| part.to_str()).collect();
        parts
    });
    let Some(parts) = relative else {
        // The path is outside the folder or can't be written as text.
        return Some(String::new());
    };
    let Some(&name) = parts.last() else {
        // The library's own folder. When it is moved, deleted or unmounted, the
        // scan fails, and watching starts again when the folder is back.
        let is_content = matches!(
            kind,
            EventKind::Modify(ModifyKind::Data(_) | ModifyKind::Metadata(_) | ModifyKind::Any)
        );
        return (!is_content).then(String::new);
    };
    if parts.iter().any(|part| is_ignored(part)) {
        return None;
    }
    let relative = parts.join("/");
    let folder = parent(&relative).to_owned();
    if is_comic(name) {
        return Some(folder);
    }
    match kind {
        // A folder changes with every file in it, and those have their own events.
        EventKind::Access(_)
        | EventKind::Modify(ModifyKind::Data(_) | ModifyKind::Metadata(_) | ModifyKind::Any) => {
            None
        }
        EventKind::Create(CreateKind::File) => None,
        _ if path.is_file() => None,
        EventKind::Create(_) => Some(relative),
        // A renamed or deleted folder. Both its names are in the folder above.
        _ => Some(folder),
    }
}

/// Leaves out folders that lie in other ones.
fn outermost(folders: &BTreeSet<String>) -> impl Iterator<Item = &String> {
    folders.iter().filter(|folder| {
        !folders
            .iter()
            .any(|other| other != *folder && is_inside(folder, other))
    })
}

fn parent(path: &str) -> &str {
    path.rsplit_once('/').map_or("", |(parent, _)| parent)
}

fn now() -> UnixMillis {
    let time = SystemTime::now().duration_since(UNIX_EPOCH);
    let time = time.unwrap_or_default().as_millis();
    UnixMillis(i64::try_from(time).unwrap_or(i64::MAX))
}

#[cfg(test)]
mod tests {
    use notify::event::{DataChange, MetadataKind, RemoveKind, RenameMode};

    use super::*;

    #[test]
    fn an_event_leads_to_the_folder_to_scan() {
        let root = Path::new("library");
        let folder = |path: &str, kind| changed_folder(root, &root.join(path), kind);
        let created = EventKind::Create(CreateKind::Any);
        let written = EventKind::Modify(ModifyKind::Data(DataChange::Any));
        let renamed = EventKind::Modify(ModifyKind::Name(RenameMode::Any));
        let removed = EventKind::Remove(RemoveKind::Any);
        let touched = EventKind::Modify(ModifyKind::Metadata(MetadataKind::Any));
        for (path, kind, expected) in [
            ("A/Senvar/1.cbz", created, Some("A/Senvar")),
            ("A/Senvar/1.CBZ", written, Some("A/Senvar")),
            ("1.cbz", removed, Some("")),
            ("A/Senvar", created, Some("A/Senvar")),
            ("A/Senvar", renamed, Some("A")),
            ("A/Senvar", removed, Some("A")),
            ("A/Senvar", written, None),
            ("A/Senvar", touched, None),
            ("", renamed, Some("")),
            ("", removed, Some("")),
            ("", touched, None),
            ("A/.1.cbz", created, None),
            ("#recycle/1.cbz", created, None),
        ] {
            assert_eq!(folder(path, kind).as_deref(), expected, "{path} {kind:?}");
        }
        assert_eq!(
            changed_folder(root, Path::new("elsewhere/1.cbz"), created).as_deref(),
            Some("")
        );
    }

    #[test]
    fn a_folder_is_scanned_with_the_one_above() {
        let folders = ["Senvar", "Senvar Deluxe", "Senvar/Extra"].map(String::from);
        let folders = BTreeSet::from(folders);
        let outermost: Vec<_> = outermost(&folders).collect();
        assert_eq!(outermost, ["Senvar", "Senvar Deluxe"]);
    }

    #[test]
    fn problems_are_retried_less_and_less_often() {
        let first = Duration::from_secs(30);
        let mut retry = Retry::new(first);
        let failing = || ScanReport {
            problems: vec![("Senvar/1.cbz".into(), Problem::StillChanging)],
            ..ScanReport::default()
        };
        retry.scanned("", &failing());
        assert_eq!(retry.delay, first * 2);
        assert_eq!(retry.take(), BTreeSet::from(["Senvar".into()]));
        retry.scanned("Senvar", &failing());
        assert_eq!(retry.delay, first * 4);

        retry.scanned("Other", &ScanReport::default());
        assert!(retry.at.is_some(), "another folder doesn't matter");
        retry.scanned("Senvar", &ScanReport::default());
        assert!(retry.at.is_none());
        assert_eq!(retry.delay, first);
    }
    #[test]
    fn a_good_scan_does_not_hurry_up_a_failing_watcher() {
        let first = Duration::from_secs(30);
        let mut retry = Retry::new(first);
        for expected in [first, first * 2, first * 4] {
            let before = Instant::now();
            retry.add_after_watch_error();
            retry.add_after_watch_error();
            let wait = retry.at.map(|at| at - before);
            assert!(wait.is_some_and(|wait| wait >= expected && wait < expected * 3 / 2));
            assert_eq!(retry.take(), BTreeSet::from([String::new()]));
            retry.scanned("", &ScanReport::default());
        }
    }
}
