// SPDX-License-Identifier: AGPL-3.0-only

//! Pairing codes and passwords, with chosen times.

use std::error::Error;

use bayun_storage::{Database, Error as StorageError, UnixMillis};

#[tokio::test]
async fn a_pairing_code_expires() -> Result<(), Box<dyn Error>> {
    let folder = tempfile::tempdir()?;
    let database = Database::open(&folder.path().join("bayun.db")).await?;
    let (user, profile) = database.add_user("tavi", "hash", "Tavi").await?;
    let (now, end) = (UnixMillis(1000), UnixMillis(2000));
    for code in ["first", "second"] {
        let profile = Some(profile);
        assert!(
            database
                .add_pairing_code(user, profile, "Reader", code, now, end)
                .await?
        );
    }

    let in_time = database
        .use_pairing_code("first", "a", UnixMillis(1999))
        .await?;
    let device = in_time.ok_or("the code didn't work")?;
    assert_eq!((device.profile, &*device.name), (Some(profile), "Reader"));
    assert_eq!(database.use_pairing_code("second", "b", end).await?, None);
    Ok(())
}

#[tokio::test]
async fn a_new_password_keeps_the_devices() -> Result<(), Box<dyn Error>> {
    let folder = tempfile::tempdir()?;
    let database = Database::open(&folder.path().join("bayun.db")).await?;
    let (user, _) = database.add_admin("tavi", "old", "Tavi").await?;
    let taken = database.add_user("tavi", "other", "Tavi").await;
    assert!(matches!(taken, Err(StorageError::LoginTaken)));
    database
        .add_device(user, "Laptop", "token", UnixMillis(1))
        .await?;

    assert!(database.set_password_hash("tavi", "new").await?);
    assert!(!database.set_password_hash("mira", "new").await?);
    let expected = Some((user, "new".to_owned()));
    assert_eq!(database.password_hash("tavi").await?, expected);
    assert!(database.signed_in("token").await?.is_some());
    Ok(())
}
