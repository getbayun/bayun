// SPDX-License-Identifier: AGPL-3.0-only

//! Which files are good copies of the database (ADR-0043).

use std::{error::Error, fs};

use bayun_storage::{Database, Error as StorageError, check_copy, copy_database, outdated_version};
use sqlx::{Connection, SqliteConnection, sqlite::SqliteConnectOptions};

#[tokio::test]
async fn only_a_whole_database_of_bayun_is_a_copy() -> Result<(), Box<dyn Error>> {
    let folder = tempfile::tempdir()?;
    let path = folder.path().join("bayun.db");
    assert_eq!(outdated_version(&path).await?, None, "a new database");
    let database = Database::open(&path).await?;
    assert_eq!(outdated_version(&path).await?, None);
    let copy = folder.path().join("copy.db");
    copy_database(&path, &copy).await?;
    check_copy(&copy).await?;
    assert!(
        copy_database(&path, &copy).await.is_err(),
        "never written over"
    );
    database.close().await;

    let whole = fs::read(&copy)?;
    let mut damaged = whole.clone();
    let half = damaged.len() / 2;
    damaged[half..].fill(7);
    for bytes in [&whole[..half], &damaged, b"text", b""] {
        fs::write(&copy, bytes)?;
        assert!(check_copy(&copy).await.is_err(), "{} bytes", bytes.len());
    }

    let change = async |sql: &'static str| -> Result<(), Box<dyn Error>> {
        fs::write(&copy, &whole)?;
        let options = SqliteConnectOptions::new().filename(&copy);
        let mut connection = SqliteConnection::connect_with(&options).await?;
        sqlx::raw_sql(sql).execute(&mut connection).await?;
        connection.close().await?;
        Ok(())
    };
    change("UPDATE _sqlx_migrations SET version = 9999 WHERE version = 1").await?;
    assert!(matches!(check_copy(&copy).await, Err(StorageError::Newer)));
    change("DROP TABLE _sqlx_migrations").await?;
    assert!(matches!(
        check_copy(&copy).await,
        Err(StorageError::NotBayun)
    ));
    change("DELETE FROM _sqlx_migrations WHERE version > 1").await?;
    check_copy(&copy).await?;
    assert_eq!(outdated_version(&copy).await?, Some(1));
    Ok(())
}
