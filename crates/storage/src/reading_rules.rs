// SPDX-License-Identifier: AGPL-3.0-only

//! How the places that clients report become readings (ADR-0077). Nothing here uses the
//! database.

use bayun_domain::{Fraction, Position};

use crate::{ReadingRun, RunId, UnixMillis};

/// Going back to this share of a finished rendition can begin a new reading.
const START: f64 = 0.10;
/// Getting this far from the start makes it a reading.
const READING_AGAIN: f64 = 0.25;
/// Times this far ahead become the current one, so the same request can get two times.
const CLOCK_TOLERANCE: i64 = 5 * 60 * 1000;

/// What the rules have to know about a place.
#[derive(Debug, Clone, Copy)]
pub(crate) struct Place {
    share: f64,
    is_first: bool,
}

impl Place {
    pub(crate) fn new(position: &Position, fraction: Fraction) -> Self {
        let share = fraction.get();
        let is_first = matches!(position, Position::Page { index: 0 }) || share == 0.0;
        Self { share, is_first }
    }

    fn is_start(self) -> bool {
        self.is_first || self.share <= START
    }

    fn is_last(self) -> bool {
        self.share >= 1.0
    }
}

/// Everything saved about one profile and one rendition.
#[derive(Debug, Clone, Default)]
pub(crate) struct State {
    /// Nothing before the first report and after marking as not read.
    pub(crate) place: Option<Place>,
    pub(crate) is_read: bool,
    pub(crate) updated_at: Option<UnixMillis>,
    /// The last moment at the start of a read rendition, while no reading is open.
    pub(crate) returned_at: Option<UnixMillis>,
    /// Reports up to this moment don't count.
    pub(crate) unread_at: Option<UnixMillis>,
    /// From the oldest. New ones have no ID yet.
    pub(crate) runs: Vec<(Option<RunId>, Times)>,
    /// Whether the profile saves its history.
    pub(crate) has_history: bool,
}

/// The times of a reading. An open one has neither end.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct Times {
    pub(crate) started: UnixMillis,
    pub(crate) finished: Option<UnixMillis>,
    pub(crate) abandoned: Option<UnixMillis>,
}

impl From<&ReadingRun> for Times {
    fn from(run: &ReadingRun) -> Self {
        Self {
            started: run.started_at,
            finished: run.finished_at,
            abandoned: run.abandoned_at,
        }
    }
}

impl State {
    /// Applies a report and returns whether the place moves.
    pub(crate) fn report(&mut self, place: Place, at: UnixMillis) -> bool {
        if self.unread_at.is_some_and(|unread| at <= unread) {
            return false;
        }
        if self.updated_at.is_some_and(|updated| at < updated) {
            if place.is_last() {
                self.finish_late(at);
            }
            return false;
        }

        if self.has_history {
            if self.open().is_none() {
                let started = if !self.is_read {
                    Some(at)
                } else if place.is_start() {
                    self.returned_at = Some(at);
                    None
                } else if place.share >= READING_AGAIN {
                    self.returned_at.take()
                } else {
                    None
                };
                if let Some(started) = started {
                    self.begin(started);
                }
            }
            if place.is_last()
                && let Some(open) = self.open()
            {
                open.finished = Some(at);
            }
        }
        if place.is_last() {
            self.is_read = true;
            self.returned_at = None;
        }
        self.place = Some(place);
        self.updated_at = Some(at);
        true
    }

    /// The last page from a device that was offline, older than the current place.
    fn finish_late(&mut self, at: UnixMillis) {
        if self.has_history {
            let open_then = self.runs.iter_mut().map(|(_, times)| times).rfind(|times| {
                times.started <= at
                    && times.finished.is_none()
                    && times.abandoned.is_none_or(|abandoned| abandoned > at)
            });
            if let Some(times) = open_then {
                times.finished = Some(at);
                times.abandoned = None;
            } else if self.is_read {
                return;
            } else {
                // What looked like the first reading came after this one.
                if self.open().is_none() {
                    self.begin(at);
                }
                if let Some(open) = self.open() {
                    open.started = at;
                    open.finished = Some(at);
                }
            }
            // The newer place can already be the start of reading again.
            if self.open().is_none() && self.place.is_some_and(Place::is_start) {
                self.returned_at = self.updated_at;
            }
        }
        self.is_read = true;
    }

    /// Begins a reading because the person asked for it, and returns whether the place
    /// moves to `first`.
    pub(crate) fn start(&mut self, first: Place, at: UnixMillis) -> bool {
        let is_old = self.unread_at.is_some_and(|unread| at <= unread)
            || self.updated_at.is_some_and(|updated| at < updated);
        if is_old {
            return false;
        }
        if self.has_history {
            let updated_at = self.updated_at;
            let is_on_first = self.place.is_some_and(|place| place.is_first);
            if let Some(open) = self.open() {
                // Nothing happened after it began, so this is the same request again. Its
                // time can differ, because a time in the future becomes the current one.
                if is_on_first
                    && updated_at == Some(open.started)
                    && at.0 - open.started.0 <= CLOCK_TOLERANCE
                {
                    return false;
                }
                open.abandoned = Some(at);
            }
            self.begin(at);
        }
        self.place = Some(first);
        self.updated_at = Some(at);
        self.returned_at = None;
        true
    }

    /// Marks as not read, unless there is something newer, and returns whether it did.
    pub(crate) fn mark_unread(&mut self, at: UnixMillis) -> bool {
        if self.updated_at.is_none_or(|updated| at < updated) {
            return false;
        }
        if let Some(open) = self.open() {
            open.abandoned = Some(at);
        }
        self.place = None;
        self.is_read = false;
        self.updated_at = Some(at);
        self.returned_at = None;
        self.unread_at = Some(at);
        true
    }

    /// Forgets a reading. Without a finished one the rendition isn't read any more.
    pub(crate) fn forget(&mut self, run: RunId) {
        let Some(index) = self.runs.iter().position(|(id, _)| *id == Some(run)) else {
            return;
        };
        let (_, forgotten) = self.runs.remove(index);
        let has_finished = self.runs.iter().any(|(_, run)| run.finished.is_some());
        if forgotten.finished.is_some() && !has_finished {
            self.is_read = false;
            self.returned_at = None;
            // Opening it at the end would make it read at once.
            self.place = self.place.filter(|place| !place.is_last());
            // The last page can come again from a client that didn't get the answer.
            self.unread_at = self.unread_at.max(forgotten.finished);
        }
    }

    fn open(&mut self) -> Option<&mut Times> {
        self.runs
            .iter_mut()
            .map(|(_, times)| times)
            .find(|times| times.finished.is_none() && times.abandoned.is_none())
    }

    fn begin(&mut self, started: UnixMillis) {
        let times = Times {
            started,
            finished: None,
            abandoned: None,
        };
        self.runs.push((None, times));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const DAY: i64 = 86_400_000;

    fn page(number: u32, count: u32) -> Place {
        let share = Fraction::try_from(f64::from(number) / f64::from(count)).unwrap();
        Place::new(&Position::Page { index: number - 1 }, share)
    }

    fn state() -> State {
        State {
            has_history: true,
            ..State::default()
        }
    }

    /// Reports pages, each with its moment.
    fn read(state: &mut State, count: u32, pages: &[(u32, i64)]) {
        for (number, at) in pages {
            state.report(page(*number, count), UnixMillis(*at));
        }
    }

    /// The start, the finish and the end without a finish of every reading.
    fn readings(state: &State) -> Vec<(i64, Option<i64>, Option<i64>)> {
        let millis = |at: Option<UnixMillis>| at.map(|at| at.0);
        let runs = state.runs.iter().map(|(_, run)| run);
        runs.map(|run| (run.started.0, millis(run.finished), millis(run.abandoned)))
            .collect()
    }

    #[test]
    fn the_last_page_finishes_the_first_reading() {
        let mut state = state();
        read(&mut state, 20, &[(3, 1), (12, 2), (5, 3), (19, 4)]);
        assert!(!state.is_read);
        assert_eq!(readings(&state), [(1, None, None)]);
        // The same report can come twice.
        read(&mut state, 20, &[(20, 5), (20, 5), (19, 6), (20, 7)]);
        assert!(state.is_read);
        assert_eq!(readings(&state), [(1, Some(5), None)]);
    }

    #[test]
    fn reading_again_begins_at_the_start_and_counts_from_a_quarter() {
        // The last page of the start, one page before a quarter and the quarter.
        for (count, start, before, quarter) in [
            (4, 1, None, 2),
            (20, 2, Some(4), 5),
            (200, 20, Some(49), 50),
        ] {
            let mut state = state();
            read(&mut state, count, &[(count, 1), (1, 10), (start, 20)]);
            if let Some(before) = before {
                read(&mut state, count, &[(start + 1, 25), (before, 30)]);
            }
            assert_eq!(readings(&state), [(1, Some(1), None)], "{count}");
            read(&mut state, count, &[(quarter, 40)]);
            assert!(state.is_read, "{count}");
            assert_eq!(readings(&state)[1..], [(20, None, None)], "{count}");
            read(&mut state, count, &[(count, 50)]);
            assert_eq!(readings(&state)[1..], [(20, Some(50), None)], "{count}");
        }
    }

    #[test]
    fn looking_at_a_page_is_not_reading() {
        let mut state = state();
        // Never at the start, so also the end doesn't count again.
        read(&mut state, 20, &[(20, 1), (3, 2), (10, 3), (20, 4)]);
        assert_eq!(readings(&state).len(), 1);
        // The first page in January, the whole in March.
        let (january, march) = (30 * DAY, 90 * DAY);
        read(&mut state, 20, &[(1, january), (1, march), (20, march + 9)]);
        let expected = [(march, Some(march + 9), None)];
        assert_eq!(
            readings(&state)[1..],
            expected,
            "from the start to the end at once"
        );
    }

    #[test]
    fn one_page_is_read_again_only_on_request() {
        let mut state = state();
        read(&mut state, 1, &[(1, 1), (1, 2), (1, 3)]);
        assert_eq!(readings(&state), [(1, Some(1), None)]);
        assert!(state.start(page(1, 1), UnixMillis(4)));
        read(&mut state, 1, &[(1, 5)]);
        assert_eq!(readings(&state)[1..], [(4, Some(5), None)]);
    }

    #[test]
    fn a_late_last_page_finishes_only_what_was_open_then() {
        // Open since then.
        let mut open = state();
        read(&mut open, 20, &[(1, 1), (8, 10), (20, 5)]);
        assert!(open.is_read);
        assert_eq!(readings(&open), [(1, Some(5), None)]);
        assert_eq!(open.updated_at, Some(UnixMillis(10)), "the place stays");

        // The newer place was the start of reading again.
        let mut again = state();
        read(&mut again, 20, &[(1, 1), (2, 10), (20, 5), (6, 12)]);
        assert_eq!(readings(&again), [(1, Some(5), None), (10, None, None)]);

        // What looked like the first reading came later.
        let mut later = state();
        read(&mut later, 20, &[(8, 10), (20, 5)]);
        assert_eq!(readings(&later), [(5, Some(5), None)]);

        // Started again on request before the last page came.
        let mut requested = state();
        read(&mut requested, 20, &[(1, 1), (8, 2)]);
        requested.start(page(1, 20), UnixMillis(10));
        read(&mut requested, 20, &[(20, 5), (20, 6)]);
        assert_eq!(readings(&requested), [(1, Some(5), None), (10, None, None)]);

        // Another page that is late changes nothing.
        read(&mut requested, 20, &[(19, 7)]);
        assert_eq!(readings(&requested).len(), 2);
    }

    #[test]
    fn a_reading_begins_once_on_request() {
        let mut state = state();
        read(&mut state, 20, &[(1, 1), (20, 5)]);
        assert!(state.start(page(1, 20), UnixMillis(10)));
        // The clock of the device is fast, so the same request gets a later time.
        assert!(!state.start(page(1, 20), UnixMillis(10)));
        assert!(!state.start(page(1, 20), UnixMillis(12)));
        read(&mut state, 20, &[(9, 20)]);
        assert!(
            !state.start(page(1, 20), UnixMillis(10)),
            "older than the place"
        );
        assert_eq!(readings(&state)[1..], [(10, None, None)]);

        // Back on the first page of a reading that goes on, the request is a new one.
        read(&mut state, 20, &[(1, 30)]);
        assert!(state.start(page(1, 20), UnixMillis(40)));
        let expected = [(10, None, Some(40)), (40, None, None)];
        assert_eq!(readings(&state)[1..], expected);
        assert!(state.is_read);
    }

    #[test]
    fn a_later_request_begins_another_reading() {
        let mut state = state();
        let (january, march) = (30 * DAY, 90 * DAY);
        assert!(state.start(page(1, 20), UnixMillis(january)));
        assert!(state.start(page(1, 20), UnixMillis(march)));
        let expected = [(january, None, Some(march)), (march, None, None)];
        assert_eq!(readings(&state), expected);
    }

    #[test]
    fn marking_as_not_read_wins_with_older_reports() {
        let mut state = state();
        read(&mut state, 20, &[(1, 1), (20, 5), (1, 6), (10, 7)]);
        assert!(!state.mark_unread(UnixMillis(6)), "something newer came");
        assert!(state.mark_unread(UnixMillis(30)));
        assert!(!state.is_read && state.place.is_none());
        assert_eq!(readings(&state)[1..], [(6, None, Some(30))]);

        // Also when a new reading is already open.
        read(&mut state, 20, &[(20, 10), (2, 40), (20, 11)]);
        assert!(!state.is_read);
        assert_eq!(readings(&state)[2..], [(40, None, None)]);
        assert!(!State::default().mark_unread(UnixMillis(1)), "never opened");
    }

    #[test]
    fn deleting_the_only_finished_reading_takes_back_the_mark() {
        let mut state = state();
        read(&mut state, 20, &[(1, 1), (20, 5), (1, 6), (20, 9)]);
        for (index, (id, _)) in (0..).zip(&mut state.runs) {
            *id = Some(RunId(index));
        }
        state.forget(RunId(0));
        assert!(state.is_read);
        state.forget(RunId(1));
        assert!(!state.is_read && state.place.is_none());
        read(&mut state, 20, &[(20, 9)]);
        assert!(!state.is_read, "the same report again");
        read(&mut state, 20, &[(4, 10)]);
        assert_eq!(readings(&state), [(10, None, None)]);
    }

    #[test]
    fn without_history_only_the_mark_is_saved() {
        let mut state = State::default();
        read(&mut state, 20, &[(1, 1), (20, 5), (1, 6), (10, 7), (20, 3)]);
        assert!(state.is_read);
        assert!(state.start(page(1, 20), UnixMillis(10)));
        assert_eq!(state.runs, []);
        assert_eq!(state.returned_at, None);
    }
}
