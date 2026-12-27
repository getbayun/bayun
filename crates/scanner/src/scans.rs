// SPDX-License-Identifier: AGPL-3.0-only

//! Keeps all libraries up to date while the server runs (ADR-0073).

use std::{
    collections::{BTreeMap, HashSet},
    fmt, fs, io,
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::Duration,
};

use bayun_storage::{FileId, LibraryId};
use tokio::{
    select,
    sync::watch,
    task::{JoinHandle, spawn_blocking},
    time::sleep,
};
use tracing::{error, info, warn};

use crate::{
    ActiveJob, Live, Notice, ScanError, Scanner, ThumbnailSize, covers::News, scan::with_causes,
    watch::now,
};

/// How long to wait before starting again after a crash.
const BREAK: Duration = Duration::from_mins(1);

/// The scans of all libraries. Copies share them.
#[derive(Clone)]
pub struct Scans(Arc<Inner>);

struct Inner {
    scanner: Scanner,
    libraries: Mutex<Libraries>,
    /// Wakes the task that makes thumbnails.
    news: watch::Sender<News>,
    covers: Mutex<Option<JoinHandle<()>>>,
    /// Files whose pages are being measured or wait for it.
    opened: Mutex<HashSet<FileId>>,
    /// Lets only one of them wait for its turn, so that a scan never waits for them all.
    measuring: tokio::sync::Mutex<()>,
}

#[derive(Default)]
struct Libraries {
    is_stopped: bool,
    kept: BTreeMap<LibraryId, (Arc<Live>, JoinHandle<()>)>,
}

impl fmt::Debug for Scans {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.debug_struct("Scans").finish_non_exhaustive()
    }
}

impl Inner {
    fn opened(&self) -> MutexGuard<'_, HashSet<FileId>> {
        self.opened.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

impl Scans {
    /// Creates it without starting anything.
    #[must_use]
    pub fn new(scanner: Scanner) -> Self {
        Self(Arc::new(Inner {
            scanner,
            libraries: Mutex::default(),
            news: watch::Sender::default(),
            covers: Mutex::default(),
            opened: Mutex::default(),
            measuring: tokio::sync::Mutex::default(),
        }))
    }

    /// Starts a full scan of every library and keeps them and their covers up to date from
    /// now on.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn start(&self) -> Result<(), bayun_storage::Error> {
        let database = &self.0.scanner.database;
        for library in database.libraries(None, u32::MAX).await? {
            self.refresh(library.id);
        }
        if let Some(cache) = self.0.scanner.cache.clone() {
            let (inner, news) = (Arc::clone(&self.0), self.0.news.subscribe());
            let task = tokio::spawn(async move { inner.scanner.keep_covers(cache, news).await });
            *self.covers() = Some(task);
        }
        Ok(())
    }

    /// Has to be called after a library is added or changed. Scans it when it is new or
    /// has another folder.
    pub fn refresh(&self, library: LibraryId) {
        if let Some(live) = self.live(library) {
            live.wake();
        }
    }

    /// Asks for a full scan of a library (ADR-0073).
    pub fn request(&self, library: LibraryId) {
        if let Some(live) = self.live(library) {
            live.request(now());
        }
    }

    /// Has to be called after a library is removed.
    pub fn remove(&self, library: LibraryId) {
        if let Some((live, _)) = self.libraries().kept.remove(&library) {
            live.stop();
        }
    }

    /// Scans that run, wait or are planned, in this order.
    #[must_use]
    pub fn active_jobs(&self) -> Vec<ActiveJob> {
        let libraries = self.libraries();
        let kept = libraries.kept.iter();
        let mut jobs: Vec<_> = kept.flat_map(|(id, (live, _))| live.jobs(*id)).collect();
        jobs.sort_by_key(|job| job.state);
        jobs
    }

    /// Has to be called when someone opens a comic whose pages aren't measured. Reads their
    /// dimensions in the background (ADR-0070).
    pub fn measure_pages(&self, file: FileId) {
        if !self.0.opened().insert(file) {
            return;
        }
        let (inner, news) = (Arc::clone(&self.0), self.0.news.subscribe());
        tokio::spawn(async move {
            let queue = inner.measuring.lock().await;
            let turn = inner.scanner.one_at_a_time.lock().await;
            let result = inner.scanner.measure_pages(file, None, news).await;
            drop((turn, queue));
            inner.opened().remove(&file);
            if let Err(error) = result {
                warn!(error = with_causes(&error), "measuring pages failed");
            }
        });
    }

    /// Reads a thumbnail from the cache folder. When it isn't there, it will be made again.
    ///
    /// # Errors
    ///
    /// When it can't be read.
    pub async fn thumbnail(&self, version: &str, size: ThumbnailSize) -> io::Result<Vec<u8>> {
        let cache = self.0.scanner.cache.as_ref();
        let path = cache.ok_or(io::ErrorKind::NotFound)?.path(version, size);
        let image = spawn_blocking(move || fs::read(path)).await?;
        if image.is_err() {
            self.0.news.send_modify(|news| news.cache_checks += 1);
        }
        image
    }

    /// Stops all scans and thumbnails, each after the file it is reading, and waits for
    /// them.
    pub async fn stop(&self) {
        let kept = {
            let mut libraries = self.libraries();
            libraries.is_stopped = true;
            std::mem::take(&mut libraries.kept)
        };
        for (live, _) in kept.values() {
            live.stop();
        }
        self.0.news.send_modify(|news| news.is_stopped = true);
        let covers = self.covers().take();
        if let Some(covers) = covers
            && let Err(error) = covers.await
        {
            error!(error = with_causes(&error), "making thumbnails crashed");
        }
        for (_, task) in kept.into_values() {
            if let Err(error) = task.await {
                error!(
                    error = with_causes(&error),
                    "keeping a library up to date crashed"
                );
            }
        }
    }

    fn covers(&self) -> MutexGuard<'_, Option<JoinHandle<()>>> {
        let covers = self.0.covers.lock();
        covers.unwrap_or_else(PoisonError::into_inner)
    }

    fn libraries(&self) -> MutexGuard<'_, Libraries> {
        let libraries = self.0.libraries.lock();
        libraries.unwrap_or_else(PoisonError::into_inner)
    }

    /// The state of a library, which is kept up to date from now on. Nothing after the
    /// server was asked to stop.
    fn live(&self, library: LibraryId) -> Option<Arc<Live>> {
        let mut libraries = self.libraries();
        if libraries.is_stopped {
            return None;
        }
        let (live, _) = libraries.kept.entry(library).or_insert_with(|| {
            let live = Arc::new(Live::default());
            let task = keep(Arc::clone(&self.0), library, Arc::clone(&live));
            (live, tokio::spawn(task))
        });
        Some(Arc::clone(live))
    }
}

async fn keep(inner: Arc<Inner>, library: LibraryId, live: Arc<Live>) {
    loop {
        let report = |notice| {
            if let Notice::Scanned { folder, .. } = &notice {
                let is_full = u64::from(folder.is_empty());
                inner.news.send_modify(|news| news.cache_checks += is_full);
            }
            log(library, notice);
        };
        let result = inner.scanner.keep_up_to_date(library, &live, report).await;
        live.end();
        match result {
            Err(ScanError::Stopped) => return,
            Err(ScanError::NoLibrary) => {
                // It was removed at the same moment as someone asked for a scan.
                let libraries = inner.libraries.lock();
                let mut libraries = libraries.unwrap_or_else(PoisonError::into_inner);
                libraries.kept.remove(&library);
                return;
            }
            Err(error) => {
                error!(
                    library = library.0,
                    error = with_causes(&error),
                    "scanning crashed"
                );
            }
        }
        select! {
            () = sleep(BREAK) => {}
            () = live.woken() => {}
        }
    }
}

fn log(library: LibraryId, notice: Notice) {
    let library = library.0;
    match notice {
        Notice::Scanned { folder, report } => info!(
            library,
            folder,
            added = report.added,
            changed = report.changed,
            moved = report.moved,
            returned = report.returned,
            missing = report.missing,
            problems = report.problems.len(),
            "scanned"
        ),
        Notice::Failed(error) => {
            warn!(
                library,
                error = with_causes(&error),
                "a scan failed, it will be repeated"
            );
        }
        Notice::WatchLimit => warn!(
            library,
            "the system doesn't let the server watch all folders, so new files in some of them \
             wait for a full scan; on Linux, raise fs.inotify.max_user_watches"
        ),
        Notice::NotWatched(error) => warn!(
            library,
            error = with_causes(&error),
            "some folders can't be watched, so new files in them wait for a full scan"
        ),
    }
}
