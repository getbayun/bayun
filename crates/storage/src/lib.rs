// SPDX-License-Identifier: AGPL-3.0-only

//! The SQLite database: migrations and queries (ADR-0006).

mod accounts;
mod catalogue;
mod ids;
mod placement;
mod reading;
mod scan;

use std::path::Path;

use bayun_domain::{Format, FractionOutOfRange, InvalidCoverage, UnknownName};
use sqlx::{
    SqlitePool,
    sqlite::{SqliteConnectOptions, SqliteJournalMode, SqlitePoolOptions},
};

pub use catalogue::{Edition, EditionData, File, LinePlace, NewLibrary, Rendition, Work, WorkData};
pub use ids::{
    EditionId, FileId, LibraryId, ProfileId, RenditionId, RunId, SeriesId, SeriesLineId,
    UnixMillis, UserId, WorkId,
};
pub use placement::{CataloguedFile, ComicPlace, SeriesFolder, SeriesPlace};
pub use reading::{Progress, ReadingRun, ReadingSession};
pub use scan::{FileContents, KnownFile, Library, MissingFile, Publication, UnhashedFile};

/// An open database. Clones share the same connection.
#[derive(Debug, Clone)]
pub struct Database {
    // shortcut: reads wait for writes on the one connection ADR-0006 allows for
    // writing, add a second, read-only pool when the API starts serving requests
    pool: SqlitePool,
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
        let pool = SqlitePoolOptions::new()
            .max_connections(1)
            .connect_with(options)
            .await?;
        sqlx::migrate!().run(&pool).await?;
        Ok(Self { pool })
    }

    /// Closes the database and waits until the file is released.
    pub async fn close(self) {
        self.pool.close().await;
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
    /// A position, manifest or metadata couldn't be written or read as JSON.
    #[error("invalid JSON")]
    Json(#[from] serde_json::Error),
}
