// SPDX-License-Identifier: AGPL-3.0-only

use std::collections::BTreeSet;

use sqlx::SqliteConnection;

use crate::{
    Database, Error, LibraryId, ProfileId, Result, UserId, profiles::insert_profile, when_taken,
};

/// An account for signing in (ADR-0032).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Account {
    /// Its identifier.
    pub id: UserId,
    /// The unique name for signing in.
    pub login: String,
    /// Whether it can manage the server (ADR-0033).
    pub is_admin: bool,
    /// The libraries its profiles can get.
    pub libraries: Vec<LibraryId>,
}

/// What to change in an account. The rest stays as it was.
#[derive(Debug, Clone, Default)]
pub struct AccountChange {
    /// The unique name for signing in.
    pub login: Option<String>,
    /// Whether it can manage the server.
    pub is_admin: Option<bool>,
    /// All libraries its profiles can get from now on. The profiles lose the others.
    pub libraries: Option<Vec<LibraryId>>,
}

impl Database {
    /// Adds an account with its first profile (ADR-0032).
    ///
    /// The caller hashes the password (ADR-0012).
    ///
    /// # Errors
    ///
    /// When the login is taken or the database fails. Nothing is saved then.
    pub async fn add_user(
        &self,
        login: &str,
        password_hash: &str,
        profile_name: &str,
    ) -> Result<(UserId, ProfileId)> {
        let mut transaction = self.writer.begin().await?;
        let ids = insert_user(&mut transaction, login, password_hash, profile_name, false).await?;
        transaction.commit().await?;
        Ok(ids)
    }

    /// Adds an administrator (ADR-0033) with their first profile.
    ///
    /// # Errors
    ///
    /// The same as [`Database::add_user`].
    pub async fn add_admin(
        &self,
        login: &str,
        password_hash: &str,
        profile_name: &str,
    ) -> Result<(UserId, ProfileId)> {
        let mut transaction = self.writer.begin().await?;
        let ids = insert_user(&mut transaction, login, password_hash, profile_name, true).await?;
        transaction.commit().await?;
        Ok(ids)
    }

    /// The account with this login and the hash of its password.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn password_hash(&self, login: &str) -> Result<Option<(UserId, String)>> {
        let user = sqlx::query!(
            r#"SELECT id AS "id: UserId", password_hash FROM user WHERE login = ?"#,
            login,
        )
        .fetch_optional(&self.reader)
        .await?;
        Ok(user.map(|user| (user.id, user.password_hash)))
    }

    /// Changes the password of an account and returns whether the account exists. Its
    /// devices stay connected (ADR-0072).
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn set_password_hash(&self, login: &str, password_hash: &str) -> Result<bool> {
        let result = sqlx::query!(
            "UPDATE user SET password_hash = ? WHERE login = ?",
            password_hash,
            login,
        )
        .execute(&self.writer)
        .await?;
        Ok(result.rows_affected() > 0)
    }

    /// An account, if it exists.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn account(&self, id: UserId) -> Result<Option<Account>> {
        let accounts = self.accounts_between(UserId(id.0.saturating_sub(1)), id, 1);
        Ok(accounts.await?.pop())
    }

    /// At most `limit` accounts, the oldest first, starting after the one in `after`.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn accounts(&self, after: Option<UserId>, limit: u32) -> Result<Vec<Account>> {
        self.accounts_between(after.unwrap_or(UserId(0)), UserId(i64::MAX), limit)
            .await
    }

    async fn accounts_between(
        &self,
        after: UserId,
        last: UserId,
        limit: u32,
    ) -> Result<Vec<Account>> {
        let rows = sqlx::query!(
            r#"SELECT id AS "id: UserId", login, is_admin AS "is_admin: bool",
                      (SELECT json_group_array(library_id) FROM user_library
                       WHERE user_id = user.id) AS "libraries!: String"
               FROM user WHERE id > ? AND id <= ? ORDER BY id LIMIT ?"#,
            after,
            last,
            limit,
        )
        .fetch_all(&self.reader)
        .await?;
        rows.into_iter()
            .map(|row| {
                Ok(Account {
                    id: row.id,
                    login: row.login,
                    is_admin: row.is_admin,
                    libraries: library_ids(&row.libraries)?,
                })
            })
            .collect()
    }

    /// Adds an account. Its first profile gets the name of the login and no libraries.
    ///
    /// # Errors
    ///
    /// When the login is taken, a library doesn't exist or the database fails. Nothing
    /// is saved then.
    pub async fn add_account(
        &self,
        login: &str,
        password_hash: &str,
        is_admin: bool,
        libraries: &[LibraryId],
    ) -> Result<UserId> {
        let mut transaction = self.writer.begin().await?;
        let (user, _) =
            insert_user(&mut transaction, login, password_hash, login, is_admin).await?;
        set_libraries(&mut transaction, user, libraries).await?;
        transaction.commit().await?;
        Ok(user)
    }

    /// Changes an account and returns whether it exists.
    ///
    /// # Errors
    ///
    /// When the login is taken, a library doesn't exist, no administrator would be left
    /// or the database fails. Nothing is saved then.
    pub async fn change_account(&self, user: UserId, change: &AccountChange) -> Result<bool> {
        let mut transaction = self.writer.begin().await?;
        let result = sqlx::query!(
            "UPDATE user SET login = COALESCE(?, login), is_admin = COALESCE(?, is_admin)
             WHERE id = ?",
            change.login,
            change.is_admin,
            user,
        )
        .execute(&mut *transaction)
        .await
        .map_err(|error| when_taken(error, Error::LoginTaken))?;
        if result.rows_affected() == 0 {
            return Ok(false);
        }
        if change.is_admin == Some(false) {
            require_admin(&mut transaction).await?;
        }
        if let Some(libraries) = &change.libraries {
            set_libraries(&mut transaction, user, libraries).await?;
        }
        transaction.commit().await?;
        Ok(true)
    }

    /// Deletes an account with its profiles, devices, progress and history, and returns
    /// whether it existed.
    ///
    /// # Errors
    ///
    /// When no administrator would be left or the database fails. Nothing is deleted
    /// then.
    pub async fn delete_account(&self, user: UserId) -> Result<bool> {
        let mut transaction = self.writer.begin().await?;
        let deleted = sqlx::query_scalar!(
            r#"DELETE FROM user WHERE id = ? RETURNING is_admin AS "is_admin: bool""#,
            user,
        )
        .fetch_optional(&mut *transaction)
        .await?;
        let Some(was_admin) = deleted else {
            return Ok(false);
        };
        if was_admin {
            require_admin(&mut transaction).await?;
        }
        transaction.commit().await?;
        Ok(true)
    }
}

async fn insert_user(
    connection: &mut SqliteConnection,
    login: &str,
    password_hash: &str,
    profile_name: &str,
    is_admin: bool,
) -> Result<(UserId, ProfileId)> {
    let user = sqlx::query_scalar!(
        r#"INSERT INTO user (login, password_hash, is_admin) VALUES (?, ?, ?)
           RETURNING id AS "id!: UserId""#,
        login,
        password_hash,
        is_admin,
    )
    .fetch_one(&mut *connection)
    .await
    .map_err(|error| when_taken(error, Error::LoginTaken))?;
    let profile = insert_profile(connection, user, profile_name).await?;
    Ok((user, profile))
}

/// Fails when nobody could sign in as an administrator any more (ADR-0033).
async fn require_admin(connection: &mut SqliteConnection) -> Result<()> {
    let exists = sqlx::query_scalar!(
        r#"SELECT EXISTS (SELECT 1 FROM user WHERE is_admin) AS "exists: bool""#,
    )
    .fetch_one(connection)
    .await?;
    if exists {
        Ok(())
    } else {
        Err(Error::LastAdmin)
    }
}

/// Gives an account exactly these libraries. Its profiles lose the others for good, so
/// that a library given back later doesn't show up where nobody expects it.
async fn set_libraries(
    connection: &mut SqliteConnection,
    user: UserId,
    libraries: &[LibraryId],
) -> Result<()> {
    let (libraries, count) = library_set(libraries)?;
    sqlx::query!("DELETE FROM user_library WHERE user_id = ?", user)
        .execute(&mut *connection)
        .await?;
    let result = sqlx::query!(
        "INSERT INTO user_library (user_id, library_id)
         SELECT ?, id FROM library WHERE id IN (SELECT value FROM json_each(?))",
        user,
        libraries,
    )
    .execute(&mut *connection)
    .await?;
    if result.rows_affected() != count {
        return Err(Error::NoLibrary);
    }
    sqlx::query!(
        "DELETE FROM profile_library
         WHERE profile_id IN (SELECT id FROM profile WHERE user_id = ?1)
           AND library_id NOT IN (SELECT library_id FROM user_library WHERE user_id = ?1)",
        user,
    )
    .execute(connection)
    .await?;
    Ok(())
}

/// Different libraries as JSON for one statement, and their number.
pub(crate) fn library_set(libraries: &[LibraryId]) -> Result<(String, u64)> {
    let ids: BTreeSet<i64> = libraries.iter().map(|library| library.0).collect();
    Ok((serde_json::to_string(&ids)?, ids.len() as u64))
}

/// Libraries from a JSON list made by the database.
pub(crate) fn library_ids(json: &str) -> Result<Vec<LibraryId>> {
    let ids: Vec<i64> = serde_json::from_str(json)?;
    Ok(ids.into_iter().map(LibraryId).collect())
}
