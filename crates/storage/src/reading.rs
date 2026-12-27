// SPDX-License-Identifier: AGPL-3.0-only

use bayun_domain::{Format, Fraction, Position};
use sqlx::SqliteConnection;

use crate::{
    Database, Error, ProfileId, RenditionId, Result, RunId, UnixMillis,
    reading_rules::{Place, State, Times},
};

/// A place in a rendition and when the person was there.
#[derive(Debug, Clone, PartialEq)]
pub struct PlaceReport {
    /// The exact place.
    pub position: Position,
    /// The share of the whole rendition, also the fallback place. 1 finishes it.
    pub fraction: Fraction,
    /// When it happened. The caller replaces times in the future, because this crate has
    /// no clock.
    pub at: UnixMillis,
}

/// How far a profile got in a rendition.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Progress {
    /// The current place and its share of the whole. Nothing before the first report and
    /// after marking as not read.
    pub place: Option<(Position, Fraction)>,
    /// Whether the rendition is read. Reading it again doesn't change this.
    pub is_read: bool,
    /// How many readings were finished.
    pub times_read: u32,
    /// When the last of them was finished.
    pub last_finished_at: Option<UnixMillis>,
    /// When the place changed.
    pub updated_at: Option<UnixMillis>,
}

/// One pass through a rendition. Reading again is a new one (ADR-0041).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ReadingRun {
    /// The identifier.
    pub id: RunId,
    /// When the profile started.
    pub started_at: UnixMillis,
    /// When the profile got to the end.
    pub finished_at: Option<UnixMillis>,
    /// When it ended without that.
    pub abandoned_at: Option<UnixMillis>,
}

/// One sitting. It belongs to the last reading that began before it ended, if that one
/// wasn't over yet.
#[derive(Debug, Clone, PartialEq)]
pub struct ReadingSession {
    /// An identifier chosen by the client, so that sending twice saves once.
    pub client_id: String,
    /// When the sitting started.
    pub started_at: UnixMillis,
    /// When the sitting ended.
    pub ended_at: UnixMillis,
    /// The share of the whole at the start.
    pub start_fraction: Fraction,
    /// The share of the whole at the end.
    pub end_fraction: Fraction,
}

impl Database {
    /// Saves a place by the rules of ADR-0077: it can begin or finish a reading, and an
    /// older one doesn't move the current place.
    ///
    /// # Errors
    ///
    /// When the position doesn't fit the format, the profile or rendition
    /// doesn't exist or the database fails.
    pub async fn save_progress(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
        report: &PlaceReport,
    ) -> Result<()> {
        let place = Place::new(&report.position, report.fraction);
        self.move_place(profile, rendition, report, |state| {
            state.report(place, report.at)
        })
        .await
    }

    /// Begins a reading because the person asked for it. `first` is the first place. An
    /// open reading ends as unfinished. Asking twice changes nothing.
    ///
    /// # Errors
    ///
    /// The same as [`Database::save_progress`].
    pub async fn start_reading(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
        first: &PlaceReport,
    ) -> Result<()> {
        let place = Place::new(&first.position, first.fraction);
        self.move_place(profile, rendition, first, |state| {
            state.start(place, first.at)
        })
        .await
    }

    async fn move_place(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
        to: &PlaceReport,
        rule: impl FnOnce(&mut State) -> bool,
    ) -> Result<()> {
        let mut transaction = self.writer.begin().await?;
        let format: Format =
            sqlx::query_scalar!("SELECT format FROM rendition WHERE id = ?", rendition)
                .fetch_one(&mut *transaction)
                .await?
                .parse()?;
        if !to.position.fits(format) {
            return Err(Error::PositionDoesNotFit(format));
        }

        let before = state(&mut transaction, profile, rendition).await?;
        let mut after = before.clone();
        if rule(&mut after) {
            let position = serde_json::to_string(&to.position)?;
            let fraction = to.fraction.get();
            sqlx::query!(
                "INSERT INTO progress (profile_id, rendition_id, position_json, fraction,
                                       updated_at)
                 VALUES (?, ?, ?, ?, ?)
                 ON CONFLICT (profile_id, rendition_id) DO UPDATE SET
                   position_json = excluded.position_json,
                   fraction = excluded.fraction,
                   updated_at = excluded.updated_at",
                profile,
                rendition,
                position,
                fraction,
                to.at,
            )
            .execute(&mut *transaction)
            .await?;
        }
        save(&mut transaction, profile, rendition, &before, &after).await?;
        transaction.commit().await?;
        Ok(())
    }

    /// Marks a rendition as not read and forgets the place, unless something newer was
    /// reported. An open reading ends as unfinished, and the history stays.
    ///
    /// # Errors
    ///
    /// When the profile doesn't exist or the database fails.
    pub async fn mark_unread(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
        at: UnixMillis,
    ) -> Result<()> {
        let mut transaction = self.writer.begin().await?;
        let before = state(&mut transaction, profile, rendition).await?;
        let mut after = before.clone();
        if after.mark_unread(at) {
            sqlx::query!(
                "UPDATE progress SET position_json = NULL, fraction = NULL, updated_at = ?
                 WHERE profile_id = ? AND rendition_id = ?",
                at,
                profile,
                rendition,
            )
            .execute(&mut *transaction)
            .await?;
            save(&mut transaction, profile, rendition, &before, &after).await?;
        }
        transaction.commit().await?;
        Ok(())
    }

    /// The progress of a profile in a rendition, empty when it wasn't opened yet.
    ///
    /// # Errors
    ///
    /// When the database fails or holds an invalid position.
    pub async fn progress(&self, profile: ProfileId, rendition: RenditionId) -> Result<Progress> {
        let saved = sqlx::query!(
            r#"SELECT position_json, fraction, completed AS "completed: bool",
                      updated_at AS "updated_at: UnixMillis"
               FROM progress WHERE profile_id = ? AND rendition_id = ?"#,
            profile,
            rendition,
        )
        .fetch_optional(&self.reader)
        .await?;
        let finished = sqlx::query!(
            r#"SELECT count(*) AS "times: u32", max(finished_at) AS "last: UnixMillis"
               FROM reading_run
               WHERE profile_id = ? AND rendition_id = ? AND finished_at IS NOT NULL"#,
            profile,
            rendition,
        )
        .fetch_one(&self.reader)
        .await?;
        let mut progress = Progress {
            times_read: finished.times,
            last_finished_at: finished.last,
            ..Progress::default()
        };
        if let Some(saved) = saved {
            progress.is_read = saved.completed;
            progress.updated_at = Some(saved.updated_at);
            if let (Some(position), Some(fraction)) = (saved.position_json, saved.fraction) {
                progress.place = Some((serde_json::from_str(&position)?, fraction.try_into()?));
            }
        }
        Ok(progress)
    }

    /// Every reading of a rendition by a profile, oldest first.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn runs(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
    ) -> Result<Vec<ReadingRun>> {
        let mut connection = self.reader.acquire().await?;
        runs(&mut connection, profile, rendition).await
    }

    /// Deletes a reading with its sessions, and returns whether the profile had it.
    /// Without a finished reading the rendition isn't read any more, and a place at its end
    /// is forgotten.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn delete_run(&self, profile: ProfileId, run: RunId) -> Result<bool> {
        let mut transaction = self.writer.begin().await?;
        let rendition = sqlx::query_scalar!(
            r#"SELECT rendition_id AS "id: RenditionId" FROM reading_run
               WHERE id = ? AND profile_id = ?"#,
            run,
            profile,
        )
        .fetch_optional(&mut *transaction)
        .await?;
        let Some(rendition) = rendition else {
            return Ok(false);
        };

        sqlx::query!(
            "DELETE FROM reading_session WHERE id IN (
                 SELECT session.id FROM reading_session AS session
                 JOIN reading_run AS run ON run.id = (
                     SELECT id FROM reading_run
                     WHERE profile_id = session.profile_id
                       AND rendition_id = session.rendition_id
                       AND started_at <= session.ended_at
                     ORDER BY started_at DESC, id DESC LIMIT 1)
                 WHERE session.profile_id = ?1 AND session.rendition_id = ?2 AND run.id = ?3
                   AND COALESCE(run.finished_at, run.abandoned_at, session.started_at)
                       >= session.started_at)",
            profile,
            rendition,
            run,
        )
        .execute(&mut *transaction)
        .await?;
        let before = state(&mut transaction, profile, rendition).await?;
        let mut after = before.clone();
        after.forget(run);
        sqlx::query!("DELETE FROM reading_run WHERE id = ?", run)
            .execute(&mut *transaction)
            .await?;
        if after.place.is_none() {
            sqlx::query!(
                "UPDATE progress SET position_json = NULL, fraction = NULL
                 WHERE profile_id = ? AND rendition_id = ?",
                profile,
                rendition,
            )
            .execute(&mut *transaction)
            .await?;
        }
        save(&mut transaction, profile, rendition, &before, &after).await?;
        transaction.commit().await?;
        Ok(true)
    }

    /// Deletes all readings and sessions of a profile. Places stay, and what is read stays
    /// read.
    ///
    /// # Errors
    ///
    /// When the database fails. Nothing is deleted then.
    pub async fn delete_history(&self, profile: ProfileId) -> Result<()> {
        let mut transaction = self.writer.begin().await?;
        sqlx::query!("DELETE FROM reading_session WHERE profile_id = ?", profile)
            .execute(&mut *transaction)
            .await?;
        sqlx::query!("DELETE FROM reading_run WHERE profile_id = ?", profile)
            .execute(&mut *transaction)
            .await?;
        sqlx::query!(
            "UPDATE progress SET returned_at = NULL WHERE profile_id = ?",
            profile,
        )
        .execute(&mut *transaction)
        .await?;
        transaction.commit().await?;
        Ok(())
    }

    /// Saves a sitting, unless the profile has its history turned off. Sending the same
    /// one again changes nothing.
    ///
    /// # Errors
    ///
    /// When the rendition doesn't exist, the sitting ends before it starts or the
    /// database fails.
    pub async fn add_session(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
        session: &ReadingSession,
    ) -> Result<()> {
        let (start, end) = (session.start_fraction.get(), session.end_fraction.get());
        sqlx::query!(
            "INSERT INTO reading_session (profile_id, rendition_id, client_id, started_at,
                                          ended_at, start_fraction, end_fraction)
             SELECT id, ?, ?, ?, ?, ?, ? FROM profile WHERE id = ? AND history_enabled = 1
             ON CONFLICT (profile_id, client_id) DO NOTHING",
            rendition,
            session.client_id,
            session.started_at,
            session.ended_at,
            start,
            end,
            profile,
        )
        .execute(&self.writer)
        .await?;
        Ok(())
    }

    /// The sittings of a profile with a rendition, oldest first.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a fraction outside 0 to 1.
    pub async fn sessions(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
    ) -> Result<Vec<ReadingSession>> {
        let rows = sqlx::query!(
            r#"SELECT client_id, started_at AS "started_at: UnixMillis",
                      ended_at AS "ended_at: UnixMillis", start_fraction, end_fraction
               FROM reading_session WHERE profile_id = ? AND rendition_id = ?
               ORDER BY started_at, id"#,
            profile,
            rendition,
        )
        .fetch_all(&self.reader)
        .await?;
        rows.into_iter()
            .map(|row| {
                Ok(ReadingSession {
                    client_id: row.client_id,
                    started_at: row.started_at,
                    ended_at: row.ended_at,
                    start_fraction: row.start_fraction.try_into()?,
                    end_fraction: row.end_fraction.try_into()?,
                })
            })
            .collect()
    }
}

async fn runs(
    connection: &mut SqliteConnection,
    profile: ProfileId,
    rendition: RenditionId,
) -> Result<Vec<ReadingRun>> {
    let runs = sqlx::query_as!(
        ReadingRun,
        r#"SELECT id AS "id: RunId", started_at AS "started_at: UnixMillis",
                  finished_at AS "finished_at: UnixMillis",
                  abandoned_at AS "abandoned_at: UnixMillis"
           FROM reading_run WHERE profile_id = ? AND rendition_id = ?
           ORDER BY started_at, id"#,
        profile,
        rendition,
    )
    .fetch_all(connection)
    .await?;
    Ok(runs)
}

/// Reads what the rules need.
async fn state(
    connection: &mut SqliteConnection,
    profile: ProfileId,
    rendition: RenditionId,
) -> Result<State> {
    let has_history = sqlx::query_scalar!(
        r#"SELECT history_enabled AS "history_enabled: bool" FROM profile WHERE id = ?"#,
        profile,
    )
    .fetch_one(&mut *connection)
    .await?;
    let runs = runs(connection, profile, rendition).await?;
    let mut state = State {
        runs: runs
            .iter()
            .map(|run| (Some(run.id), Times::from(run)))
            .collect(),
        has_history,
        ..State::default()
    };
    let saved = sqlx::query!(
        r#"SELECT position_json, fraction, completed AS "completed: bool",
                  updated_at AS "updated_at: UnixMillis",
                  returned_at AS "returned_at: UnixMillis",
                  unread_at AS "unread_at: UnixMillis"
           FROM progress WHERE profile_id = ? AND rendition_id = ?"#,
        profile,
        rendition,
    )
    .fetch_optional(&mut *connection)
    .await?;
    if let Some(saved) = saved {
        state.is_read = saved.completed;
        state.updated_at = Some(saved.updated_at);
        state.returned_at = saved.returned_at;
        state.unread_at = saved.unread_at;
        if let (Some(position), Some(fraction)) = (saved.position_json, saved.fraction) {
            let position = serde_json::from_str(&position)?;
            state.place = Some(Place::new(&position, fraction.try_into()?));
        }
    }
    Ok(state)
}

/// Saves what the rules changed, except the place.
async fn save(
    connection: &mut SqliteConnection,
    profile: ProfileId,
    rendition: RenditionId,
    before: &State,
    after: &State,
) -> Result<()> {
    sqlx::query!(
        "UPDATE progress SET completed = ?, returned_at = ?, unread_at = ?
         WHERE profile_id = ? AND rendition_id = ?",
        after.is_read,
        after.returned_at,
        after.unread_at,
        profile,
        rendition,
    )
    .execute(&mut *connection)
    .await?;
    // New ones are at the end, so the one that was open is closed before another opens.
    for run in after.runs.iter().filter(|run| !before.runs.contains(run)) {
        let (id, times) = run;
        if let Some(id) = id {
            sqlx::query!(
                "UPDATE reading_run SET started_at = ?, finished_at = ?, abandoned_at = ?
                 WHERE id = ?",
                times.started,
                times.finished,
                times.abandoned,
                id,
            )
            .execute(&mut *connection)
            .await?;
        } else {
            sqlx::query!(
                "INSERT INTO reading_run (profile_id, rendition_id, started_at, finished_at,
                                          abandoned_at)
                 VALUES (?, ?, ?, ?, ?)",
                profile,
                rendition,
                times.started,
                times.finished,
                times.abandoned,
            )
            .execute(&mut *connection)
            .await?;
        }
    }
    Ok(())
}
