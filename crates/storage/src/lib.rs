// SPDX-License-Identifier: AGPL-3.0-only

//! The SQLite database: migrations and queries (ADR-0006).

mod accounts;
mod backups;
mod browse;
mod catalogue;
mod covers;
mod devices;
mod duplicates;
mod editions;
mod ids;
mod jobs;
mod jumps;
mod libraries;
mod page_settings;
mod page_sizes;
mod placement;
mod problems;
mod profiles;
mod reading;
mod reading_rules;
mod scan;

use std::path::Path;

use bayun_domain::{Format, FractionOutOfRange, InvalidCoverage, UnknownName};
use sqlx::{
    SqlitePool,
    migrate::Migrator,
    sqlite::{SqliteConnectOptions, SqliteJournalMode, SqlitePoolOptions},
};

pub use accounts::{Account, AccountChange};
pub use backups::{check_copy, copy_database, outdated_version};
pub use browse::{
    CatalogueFilter, ContinueOrder, PagePlace, RenditionDetails, SeriesSummary, SeriesTitle,
    VisibleEdition, VisibleRendition, WorkDetails, WorkInSeries, WorkOrder, WorkProgress,
    WorkSummary, WorkToContinue,
};
pub use catalogue::{Edition, EditionData, File, LinePlace, Rendition, Work, WorkData};
pub use covers::{CoverAddress, CoverResult, WantedCover};
pub use devices::{Device, SignedIn};
pub use duplicates::{DuplicateFile, Duplicates};
pub use editions::{EditionChange, EditionDetails, PlaceInLine};
pub use ids::{
    EditionId, FileId, JobId, LibraryId, ProfileId, RenditionId, RunId, SeriesId, SeriesLineId,
    TitleId, TokenId, UnixMillis, UserId, WorkId,
};
pub use jobs::{BackupOutcome, FinishedJob, FinishedWork, JobFilter, Outcome, ScanCounts};
pub use jumps::{LetterPlace, RangePlace};
pub use libraries::{Library, LibraryChange, NewLibrary};
pub use page_settings::{PageSettings, SettingsOfRendition, SettingsOwner};
pub use page_sizes::{PageSize, UnmeasuredPages};
pub use placement::{CataloguedFile, ComicPlace, SeriesFolder, SeriesPlace};
pub use problems::FileProblem;
pub use profiles::{Profile, ProfileChange};
pub use reading::{PlaceReport, Progress, ReadingRun, ReadingSession};
pub use scan::{FileContents, KnownFile, MissingFile, Publication};

/// How many reads can run at the same time.
const READERS: u32 = 4;

static MIGRATIONS: Migrator = sqlx::migrate!();

/// An open database. Clones share the same connections.
#[derive(Debug, Clone)]
pub struct Database {
    /// The only connection that writes (ADR-0006).
    writer: SqlitePool,
    /// Reads don't wait for a write to finish.
    reader: SqlitePool,
}

impl Database {
    /// Opens the database file, creates it if needed and applies new migrations.
    ///
    /// # Errors
    ///
    /// When the file can't be opened or a migration fails.
    pub async fn open(path: &Path) -> Result<Self> {
        let options = SqliteConnectOptions::new()
            .filename(path)
            .create_if_missing(true)
            .foreign_keys(true)
            .journal_mode(SqliteJournalMode::Wal);
        let writer = SqlitePoolOptions::new()
            .max_connections(1)
            .connect_with(options)
            .await?;
        MIGRATIONS.run(&writer).await?;
        let reader = SqlitePoolOptions::new()
            .max_connections(READERS)
            .connect_with(SqliteConnectOptions::new().filename(path).read_only(true))
            .await?;
        Ok(Self { writer, reader })
    }

    /// Closes the database and waits until the file is released.
    pub async fn close(self) {
        // The writer goes last, because it can still tidy up the file.
        self.reader.close().await;
        self.writer.close().await;
    }
}

/// The result of a database operation.
pub type Result<T> = std::result::Result<T, Error>;

/// Why a database operation failed.
#[derive(Debug, thiserror::Error)]
#[non_exhaustive]
pub enum Error {
    /// SQLite refused the operation, for example because of a constraint.
    #[error("database error")]
    Database(#[from] sqlx::Error),
    /// Another account has this login.
    #[error("this login is taken")]
    LoginTaken,
    /// Another profile of the account has this name.
    #[error("this name is taken")]
    ProfileNameTaken,
    /// Another library has this folder, one inside it or one around it.
    #[error("another library has this folder, one inside it or one around it")]
    FolderTaken,
    /// The series already has this title.
    #[error("the series already has this title")]
    SeriesTitleTaken,
    /// The work of an edition isn't in the series of the line.
    #[error("the work isn't in this series")]
    NotInSeries,
    /// The library doesn't exist, or the account can't use it.
    #[error("there is no such library")]
    NoLibrary,
    /// Nobody could manage the server without this administrator.
    #[error("the last administrator has to stay")]
    LastAdmin,
    /// An account always has a profile.
    #[error("the last profile has to stay")]
    LastProfile,
    /// The path of a copy has other characters than SQLite takes.
    #[error("the path isn't valid Unicode")]
    PathNotUnicode,
    /// The file is a database, but not of Bayun.
    #[error("this is not a database of Bayun")]
    NotBayun,
    /// A newer version changed this database.
    #[error("this database is from a newer version of Bayun")]
    Newer,
    /// Something in the file is missing or wrong.
    #[error("this database is damaged")]
    Damaged,
    /// The schema couldn't be updated.
    #[error("migration failed")]
    Migration(#[from] sqlx::migrate::MigrateError),
    /// The position doesn't belong to the format of the rendition.
    #[error("this kind of position can't be used in the {} format", .0.as_str())]
    PositionDoesNotFit(Format),
    /// The database holds a name this version doesn't know.
    #[error("unexpected value in the database")]
    UnknownName(#[from] UnknownName),
    /// The database holds a fraction outside 0 to 1.
    #[error("unexpected value in the database")]
    Fraction(#[from] FractionOutOfRange),
    /// The database holds an impossible range.
    #[error("unexpected value in the database")]
    Coverage(#[from] InvalidCoverage),
    /// A position, list of pages or metadata couldn't be written or read as JSON.
    #[error("invalid JSON")]
    Json(#[from] serde_json::Error),
}

impl Error {
    /// Whether SQLite had no space left to write.
    #[must_use]
    pub fn is_disk_full(&self) -> bool {
        // SQLITE_FULL
        matches!(self, Self::Database(sqlx::Error::Database(cause)) if cause.code().as_deref() == Some("13"))
    }
}

/// Replaces the cause when a value that has to be unique is taken.
fn when_taken(error: sqlx::Error, taken: Error) -> Error {
    match error.as_database_error() {
        Some(cause) if cause.is_unique_violation() => taken,
        _ => error.into(),
    }
}

#[cfg(test)]
mod tests {
    use std::{error::Error, time::Duration};

    use tokio::time::timeout;

    use super::*;

    #[tokio::test]
    async fn a_read_does_not_wait_for_a_write() -> std::result::Result<(), Box<dyn Error>> {
        let folder = tempfile::tempdir()?;
        let database = Database::open(&folder.path().join("bayun.db")).await?;
        let mut write = database.writer.begin().await?;
        sqlx::raw_sql("INSERT INTO series (title, sort_title) VALUES ('a', 'a')")
            .execute(&mut *write)
            .await?;

        let read = database.work(WorkId(1));
        assert!(timeout(Duration::from_secs(20), read).await??.is_none());
        write.rollback().await?;
        Ok(())
    }
}
