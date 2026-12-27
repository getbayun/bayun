// SPDX-License-Identifier: AGPL-3.0-only

use bayun_domain::{Format, Fraction, Position};

use crate::{Database, Error, ProfileId, RenditionId, Result, RunId, UnixMillis};

/// How far a profile got in a rendition.
#[derive(Debug, Clone, PartialEq)]
pub struct Progress {
    /// The exact place.
    pub position: Position,
    /// The share of the whole rendition, also the fallback place.
    pub fraction: Fraction,
    /// Whether the profile finished the rendition.
    pub completed: bool,
    /// The device that reported it.
    pub device_name: Option<String>,
    /// When it happened on the device.
    pub updated_at: UnixMillis,
}

/// One pass through a rendition. Rereading is a new run (ADR-0041).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ReadingRun {
    /// The identifier.
    pub id: RunId,
    /// When the profile started.
    pub started_at: UnixMillis,
    /// When the profile finished, or nothing while it is still reading.
    pub finished_at: Option<UnixMillis>,
}

/// One sitting within a run.
#[derive(Debug, Clone, PartialEq)]
pub struct ReadingSession {
    /// An identifier chosen by the client, so that sending twice saves once.
    pub client_id: String,
    /// When the sitting started.
    pub started_at: UnixMillis,
    /// When the sitting ended.
    pub ended_at: UnixMillis,
    /// Progress at the start.
    pub start_fraction: Fraction,
    /// Progress at the end.
    pub end_fraction: Fraction,
}

impl Database {
    /// Saves progress, unless newer progress is already there (ADR-0009).
    ///
    /// The caller rejects times in the future, because this crate has no clock.
    ///
    /// # Errors
    ///
    /// When the position doesn't fit the format, the profile or rendition
    /// doesn't exist or the database fails.
    pub async fn save_progress(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
        progress: &Progress,
    ) -> Result<()> {
        let format: Format =
            sqlx::query_scalar!("SELECT format FROM rendition WHERE id = ?", rendition)
                .fetch_one(&self.reader)
                .await?
                .parse()?;
        if !progress.position.fits(format) {
            return Err(Error::PositionDoesNotFit(format));
        }

        let position = serde_json::to_string(&progress.position)?;
        let fraction = progress.fraction.get();
        sqlx::query!(
            "INSERT INTO progress (profile_id, rendition_id, position_json, fraction, completed,
                                   device_name, updated_at)
             VALUES (?, ?, ?, ?, ?, ?, ?)
             ON CONFLICT (profile_id, rendition_id) DO UPDATE SET
               position_json = excluded.position_json,
               fraction = excluded.fraction,
               completed = excluded.completed,
               device_name = excluded.device_name,
               updated_at = excluded.updated_at
             WHERE excluded.updated_at >= progress.updated_at",
            profile,
            rendition,
            position,
            fraction,
            progress.completed,
            progress.device_name,
            progress.updated_at,
        )
        .execute(&self.writer)
        .await?;
        Ok(())
    }

    /// The progress of a profile in a rendition, if it started reading.
    ///
    /// # Errors
    ///
    /// When the database fails or holds an invalid position.
    pub async fn progress(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
    ) -> Result<Option<Progress>> {
        let row = sqlx::query!(
            r#"SELECT position_json, fraction, completed AS "completed: bool", device_name,
                      updated_at AS "updated_at: UnixMillis"
               FROM progress WHERE profile_id = ? AND rendition_id = ?"#,
            profile,
            rendition,
        )
        .fetch_optional(&self.reader)
        .await?;
        row.map(|row| {
            Ok(Progress {
                position: serde_json::from_str(&row.position_json)?,
                fraction: row.fraction.try_into()?,
                completed: row.completed,
                device_name: row.device_name,
                updated_at: row.updated_at,
            })
        })
        .transpose()
    }

    /// Starts a pass through a rendition.
    ///
    /// # Errors
    ///
    /// When the previous pass isn't finished or the database fails.
    pub async fn start_run(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
        at: UnixMillis,
    ) -> Result<RunId> {
        let id = sqlx::query_scalar!(
            r#"INSERT INTO reading_run (profile_id, rendition_id, started_at) VALUES (?, ?, ?)
               RETURNING id AS "id!: RunId""#,
            profile,
            rendition,
            at,
        )
        .fetch_one(&self.writer)
        .await?;
        Ok(id)
    }

    /// Finishes a pass. A finished pass keeps its time.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn finish_run(&self, run: RunId, at: UnixMillis) -> Result<()> {
        sqlx::query!(
            "UPDATE reading_run SET finished_at = ? WHERE id = ? AND finished_at IS NULL",
            at,
            run,
        )
        .execute(&self.writer)
        .await?;
        Ok(())
    }

    /// Every pass of a profile through a rendition, oldest first.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn runs(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
    ) -> Result<Vec<ReadingRun>> {
        let runs = sqlx::query_as!(
            ReadingRun,
            r#"SELECT id AS "id: RunId", started_at AS "started_at: UnixMillis",
                      finished_at AS "finished_at: UnixMillis"
               FROM reading_run WHERE profile_id = ? AND rendition_id = ?
               ORDER BY started_at, id"#,
            profile,
            rendition,
        )
        .fetch_all(&self.reader)
        .await?;
        Ok(runs)
    }

    /// Adds a sitting to a pass. Sending the same one again changes nothing.
    ///
    /// # Errors
    ///
    /// When the pass doesn't exist, the sitting ends before it starts or the
    /// database fails.
    pub async fn add_session(&self, run: RunId, session: &ReadingSession) -> Result<()> {
        let (start, end) = (session.start_fraction.get(), session.end_fraction.get());
        sqlx::query!(
            "INSERT INTO reading_session (run_id, client_id, started_at, ended_at, start_fraction,
                                          end_fraction)
             VALUES (?, ?, ?, ?, ?, ?)
             ON CONFLICT (client_id) DO NOTHING",
            run,
            session.client_id,
            session.started_at,
            session.ended_at,
            start,
            end,
        )
        .execute(&self.writer)
        .await?;
        Ok(())
    }

    /// The sittings of a pass, oldest first.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a fraction outside 0 to 1.
    pub async fn sessions(&self, run: RunId) -> Result<Vec<ReadingSession>> {
        let rows = sqlx::query!(
            r#"SELECT client_id, started_at AS "started_at: UnixMillis",
                      ended_at AS "ended_at: UnixMillis", start_fraction, end_fraction
               FROM reading_session WHERE run_id = ? ORDER BY started_at, id"#,
            run,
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
