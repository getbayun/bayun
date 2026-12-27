// SPDX-License-Identifier: AGPL-3.0-only

//! What the server does with a library now. It is only in memory (ADR-0073).

use std::sync::{
    Arc, Mutex, MutexGuard, PoisonError,
    atomic::{AtomicBool, AtomicUsize, Ordering::Relaxed},
};

use bayun_storage::{LibraryId, UnixMillis};
use tokio::sync::Notify;

use crate::ScanError;

/// A scan that hasn't finished.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ActiveJob {
    /// The library.
    pub library: LibraryId,
    /// The path of the folder inside the library. Empty for the whole library.
    pub folder: String,
    /// How far it is.
    pub state: ActiveState,
}

/// How far a scan is. Running ones are first in order, then waiting ones.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum ActiveState {
    /// It is reading the library.
    Running {
        /// When it started.
        started_at: UnixMillis,
        /// How many files it has checked.
        checked: usize,
        /// How many files it found. Unknown while it is still looking for them.
        total: Option<usize>,
    },
    /// It waits for its turn.
    Waiting {
        /// Since when.
        since: UnixMillis,
    },
    /// It will start on its own.
    Planned {
        /// When it should start.
        starts_at: UnixMillis,
    },
}

/// The scans of one library that haven't finished, and requests to it.
#[derive(Debug, Default)]
pub struct Live {
    state: Mutex<State>,
    wake: Notify,
}

#[derive(Debug, Default)]
struct State {
    is_stopped: bool,
    /// When someone asked for a full scan that hasn't started yet.
    requested_at: Option<UnixMillis>,
    waiting: Option<(String, UnixMillis)>,
    running: Option<(String, UnixMillis, Arc<Run>)>,
    planned: Option<UnixMillis>,
}

/// The progress of one scan.
#[derive(Debug, Default)]
pub(crate) struct Run {
    checked: AtomicUsize,
    /// One more than the number of files, so that 0 means unknown.
    total: AtomicUsize,
    is_stopped: AtomicBool,
}

impl Run {
    pub(crate) fn found(&self, total: usize) {
        self.total.store(total + 1, Relaxed);
    }

    pub(crate) fn checked(&self, files: usize) {
        self.checked.fetch_add(files, Relaxed);
    }

    pub(crate) fn is_stopped(&self) -> bool {
        self.is_stopped.load(Relaxed)
    }

    pub(crate) fn go_on(&self) -> Result<(), ScanError> {
        if self.is_stopped() {
            Err(ScanError::Stopped)
        } else {
            Ok(())
        }
    }
}

impl Live {
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Asks for a full scan. It joins one that waits, but not one that runs.
    pub fn request(&self, now: UnixMillis) {
        self.state().requested_at.get_or_insert(now);
        self.wake();
    }

    /// Stops the scan after the file it is reading and starts no other.
    pub fn stop(&self) {
        let mut state = self.state();
        state.is_stopped = true;
        if let Some((_, _, run)) = &state.running {
            run.is_stopped.store(true, Relaxed);
        }
        drop(state);
        self.wake();
    }

    /// Says that something about the library has changed.
    pub fn wake(&self) {
        self.wake.notify_one();
    }

    pub(crate) async fn woken(&self) {
        self.wake.notified().await;
    }

    pub(crate) fn is_requested(&self) -> bool {
        self.state().requested_at.is_some()
    }

    pub(crate) fn is_stopped(&self) -> bool {
        self.state().is_stopped
    }

    pub(crate) fn plan(&self, starts_at: UnixMillis) {
        self.state().planned = Some(starts_at);
    }

    pub(crate) fn wait(&self, folder: &str, now: UnixMillis) {
        self.state().waiting = Some((folder.to_owned(), now));
    }

    /// Notes that a scan got its turn. A request made from now on needs another scan.
    pub(crate) fn start(&self, folder: &str, now: UnixMillis) -> Result<Arc<Run>, ScanError> {
        let mut state = self.state();
        if state.is_stopped {
            return Err(ScanError::Stopped);
        }
        let run = Arc::new(Run::default());
        state.waiting = None;
        state.running = Some((folder.to_owned(), now, Arc::clone(&run)));
        if folder.is_empty() {
            state.requested_at = None;
            state.planned = None;
        }
        Ok(run)
    }

    pub(crate) fn end(&self) {
        self.state().running = None;
    }

    pub(crate) fn jobs(&self, library: LibraryId) -> Vec<ActiveJob> {
        let state = self.state();
        let job = |folder: &str, state| ActiveJob {
            library,
            folder: folder.to_owned(),
            state,
        };
        let running = state.running.as_ref().map(|(folder, started_at, run)| {
            let state = ActiveState::Running {
                started_at: *started_at,
                checked: run.checked.load(Relaxed),
                total: run.total.load(Relaxed).checked_sub(1),
            };
            job(folder, state)
        });
        let waiting = state.waiting.as_ref();
        let waiting = waiting.map(|(folder, since)| (folder.as_str(), *since));
        // A request joins a full scan that waits.
        let requested = state.requested_at.map(|since| ("", since));
        let requested = requested.filter(|_| waiting.is_none_or(|(folder, _)| !folder.is_empty()));
        let waiting = waiting.into_iter().chain(requested);
        let waiting = waiting.map(|(folder, since)| job(folder, ActiveState::Waiting { since }));
        let planned = state
            .planned
            .map(|starts_at| job("", ActiveState::Planned { starts_at }));
        running.into_iter().chain(waiting).chain(planned).collect()
    }
}
