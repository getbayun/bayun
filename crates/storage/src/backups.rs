// SPDX-License-Identifier: AGPL-3.0-only

//! Copies of the database (ADR-0043). They work on files, because a copy is also made
//! before the database is updated and checked before it is restored.

use std::path::Path;

use sqlx::{ConnectOptions, Connection, SqliteConnection, sqlite::SqliteConnectOptions};

use crate::{Error, MIGRATIONS, Result};

/// Copies a database into one complete file, also while a server uses it. The copy isn't
/// forced to the disk yet.
///
/// `to` can be an empty file.
///
/// # Errors
///
/// When the database can't be read or the copy can't be written. A part of it can stay.
pub async fn copy_database(from: &Path, to: &Path) -> Result<()> {
    let mut connection = open(from).await?;
    let to = to.to_str().ok_or(Error::PathNotUnicode)?;
    let copied = sqlx::query("VACUUM INTO ?")
        .bind(to)
        .execute(&mut connection)
        .await;
    // Also after a failure, because Windows can't delete an open file.
    connection.close().await?;
    copied?;
    Ok(())
}

/// Checks that a file is a whole database that this version can use.
///
/// # Errors
///
/// When it is damaged, isn't from Bayun, is from a newer version or can't be read.
pub async fn check_copy(path: &Path) -> Result<()> {
    let mut connection = open(path).await?;
    let checked = check(&mut connection).await;
    // Also after a failure, because Windows can't delete an open file.
    connection.close().await?;
    checked
}

async fn check(connection: &mut SqliteConnection) -> Result<()> {
    let version = version(&mut *connection).await?.ok_or(Error::NotBayun)?;
    if version > newest() {
        return Err(Error::Newer);
    }
    let problems: Vec<String> = sqlx::query_scalar("PRAGMA integrity_check(1)")
        .fetch_all(connection)
        .await?;
    if problems != ["ok"] {
        return Err(Error::Damaged);
    }
    Ok(())
}

/// The last migration of a database that [`crate::Database::open`] would update. Nothing
/// when the database is new or up to date.
///
/// # Errors
///
/// When the file isn't a database or can't be read.
pub async fn outdated_version(path: &Path) -> Result<Option<i64>> {
    if !path.exists() {
        return Ok(None);
    }
    let mut connection = open(path).await?;
    let version = version(&mut connection).await?;
    connection.close().await?;
    Ok(version.filter(|version| *version < newest()))
}

async fn open(path: &Path) -> Result<SqliteConnection> {
    let options = SqliteConnectOptions::new().filename(path).read_only(true);
    // A copy of a large database is slow, and that is not worth a warning.
    let options = options.disable_statement_logging();
    Ok(options.connect().await?)
}

/// The last migration of a database, or nothing when it never had one.
async fn version(connection: &mut SqliteConnection) -> Result<Option<i64>> {
    let is_ours: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT 1 FROM sqlite_schema WHERE name = '_sqlx_migrations')",
    )
    .fetch_one(&mut *connection)
    .await?;
    if !is_ours {
        return Ok(None);
    }
    let version = sqlx::query_scalar("SELECT max(version) FROM _sqlx_migrations");
    Ok(version.fetch_one(connection).await?)
}

fn newest() -> i64 {
    let versions = MIGRATIONS.iter().map(|migration| migration.version);
    versions.max().unwrap_or_default()
}
