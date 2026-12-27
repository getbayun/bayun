// SPDX-License-Identifier: AGPL-3.0-only

use crate::{Database, JobId, LibraryId, Result, UnixMillis};

/// How many finished jobs of each library stay (ADR-0073).
const KEPT_JOBS: i64 = 100;

/// What a scan did, in files.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct ScanCounts {
    /// New comics.
    pub added: i64,
    /// Files with new contents in the same place.
    pub changed: i64,
    /// Files recognised in a new place.
    pub moved: i64,
    /// Files that were missing and are back.
    pub returned: i64,
    /// Files that are gone and weren't found in another place.
    pub missing: i64,
    /// CBR files, which Bayun doesn't open.
    pub skipped_cbr: i64,
    /// Files and folders that need attention after the scan.
    pub problems: i64,
}

/// A finished scan to save.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Outcome {
    /// The library.
    pub library: LibraryId,
    /// The path of the folder inside the library. Empty for the whole library.
    pub folder: String,
    /// When it started.
    pub started_at: UnixMillis,
    /// When it ended.
    pub ended_at: UnixMillis,
    /// The short name of what stopped it, if it failed.
    pub error: Option<String>,
    /// What it did.
    pub counts: ScanCounts,
}

/// A finished daily backup to save.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BackupOutcome {
    /// When it started.
    pub started_at: UnixMillis,
    /// When it ended.
    pub ended_at: UnixMillis,
    /// The short name of what stopped it, if it failed.
    pub error: Option<String>,
}

/// A finished job from the history.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FinishedJob {
    /// Its identifier. A later job has a larger one.
    pub id: JobId,
    /// What it did.
    pub work: FinishedWork,
}

/// What a finished job did.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum FinishedWork {
    /// It scanned a library.
    Scan(Outcome),
    /// It copied the database.
    Backup(BackupOutcome),
}

/// Which finished jobs to read.
#[derive(Debug, Clone, Copy, Default)]
pub struct JobFilter {
    /// Only of this library.
    pub library: Option<LibraryId>,
    /// Only those that failed or left something that needs attention.
    pub needs_attention: bool,
    /// Only those before this one.
    pub before: Option<JobId>,
}

impl Database {
    /// Adds a scan to the history and deletes the oldest ones of the library.
    ///
    /// # Errors
    ///
    /// When the library doesn't exist or the database fails. Nothing is saved then.
    pub async fn add_job(&self, job: &Outcome) -> Result<()> {
        let mut transaction = self.writer.begin().await?;
        sqlx::query!(
            "INSERT INTO job (kind, library_id, folder, started_at, ended_at, error, added,
                              changed, moved, returned, missing, skipped_cbr, problems)
             VALUES ('scan', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            job.library,
            job.folder,
            job.started_at,
            job.ended_at,
            job.error,
            job.counts.added,
            job.counts.changed,
            job.counts.moved,
            job.counts.returned,
            job.counts.missing,
            job.counts.skipped_cbr,
            job.counts.problems,
        )
        .execute(&mut *transaction)
        .await?;
        sqlx::query!(
            "DELETE FROM job WHERE library_id = ?1 AND id NOT IN (
               SELECT id FROM job WHERE library_id = ?1 ORDER BY id DESC LIMIT ?2)",
            job.library,
            KEPT_JOBS,
        )
        .execute(&mut *transaction)
        .await?;
        transaction.commit().await?;
        Ok(())
    }

    /// Adds a daily backup to the history and deletes the oldest ones.
    ///
    /// # Errors
    ///
    /// When the database fails. Nothing is saved then.
    pub async fn add_backup_job(&self, job: &BackupOutcome) -> Result<()> {
        let mut transaction = self.writer.begin().await?;
        sqlx::query!(
            "INSERT INTO job (kind, started_at, ended_at, error, added, changed, moved, returned,
                              missing, skipped_cbr, problems)
             VALUES ('backup', ?, ?, ?, 0, 0, 0, 0, 0, 0, 0)",
            job.started_at,
            job.ended_at,
            job.error,
        )
        .execute(&mut *transaction)
        .await?;
        sqlx::query!(
            "DELETE FROM job WHERE kind = 'backup' AND id NOT IN (
               SELECT id FROM job WHERE kind = 'backup' ORDER BY id DESC LIMIT ?)",
            KEPT_JOBS,
        )
        .execute(&mut *transaction)
        .await?;
        transaction.commit().await?;
        Ok(())
    }

    /// At most `limit` finished jobs, the latest first.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn finished_jobs(&self, filter: JobFilter, limit: u32) -> Result<Vec<FinishedJob>> {
        let rows = sqlx::query!(
            r#"SELECT id AS "id: JobId", library_id AS "library: LibraryId", folder,
                      started_at AS "started_at: UnixMillis",
                      ended_at AS "ended_at: UnixMillis", error, added, changed, moved,
                      returned, missing, skipped_cbr, problems
               FROM job
               WHERE kind IN ('scan', 'backup') AND (?1 IS NULL OR library_id = ?1)
                 AND (NOT ?2 OR error IS NOT NULL OR problems > 0)
                 AND (?3 IS NULL OR id < ?3)
               ORDER BY id DESC LIMIT ?4"#,
            filter.library,
            filter.needs_attention,
            filter.before,
            limit,
        )
        .fetch_all(&self.reader)
        .await?;
        let jobs = rows.into_iter().map(|row| {
            // Only a backup has no library.
            let work = match row.library {
                None => FinishedWork::Backup(BackupOutcome {
                    started_at: row.started_at,
                    ended_at: row.ended_at,
                    error: row.error,
                }),
                Some(library) => FinishedWork::Scan(Outcome {
                    library,
                    folder: row.folder.unwrap_or_default(),
                    started_at: row.started_at,
                    ended_at: row.ended_at,
                    error: row.error,
                    counts: ScanCounts {
                        added: row.added,
                        changed: row.changed,
                        moved: row.moved,
                        returned: row.returned,
                        missing: row.missing,
                        skipped_cbr: row.skipped_cbr,
                        problems: row.problems,
                    },
                }),
            };
            FinishedJob { id: row.id, work }
        });
        Ok(jobs.collect())
    }
}
