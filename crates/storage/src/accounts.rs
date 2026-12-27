// SPDX-License-Identifier: AGPL-3.0-only

use sqlx::SqliteConnection;

use crate::{Database, Error, LibraryId, ProfileId, Result, UserId};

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
        self.insert_user(login, password_hash, profile_name, false)
            .await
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
        self.insert_user(login, password_hash, profile_name, true)
            .await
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

    async fn insert_user(
        &self,
        login: &str,
        password_hash: &str,
        profile_name: &str,
        is_admin: bool,
    ) -> Result<(UserId, ProfileId)> {
        let mut transaction = self.writer.begin().await?;
        let user = sqlx::query_scalar!(
            r#"INSERT INTO user (login, password_hash, is_admin) VALUES (?, ?, ?)
               RETURNING id AS "id!: UserId""#,
            login,
            password_hash,
            is_admin,
        )
        .fetch_one(&mut *transaction)
        .await
        .map_err(|error| match error.as_database_error() {
            Some(cause) if cause.is_unique_violation() => Error::LoginTaken,
            _ => error.into(),
        })?;
        let profile = insert_profile(&mut transaction, user, profile_name).await?;
        transaction.commit().await?;
        Ok((user, profile))
    }

    /// Adds another person who reads to an account.
    ///
    /// # Errors
    ///
    /// When the account already has a profile with this name or the database fails.
    pub async fn add_profile(&self, user: UserId, name: &str) -> Result<ProfileId> {
        insert_profile(&mut *self.writer.acquire().await?, user, name).await
    }

    /// Lets an account use a library. Its profiles still need their own grant.
    ///
    /// # Errors
    ///
    /// When the account or library doesn't exist or the database fails.
    pub async fn grant_library_to_user(&self, user: UserId, library: LibraryId) -> Result<()> {
        sqlx::query!(
            "INSERT INTO user_library (user_id, library_id) VALUES (?, ?) ON CONFLICT DO NOTHING",
            user,
            library,
        )
        .execute(&self.writer)
        .await?;
        Ok(())
    }

    /// Takes a library away from an account and so from all its profiles.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn revoke_library_from_user(&self, user: UserId, library: LibraryId) -> Result<()> {
        sqlx::query!(
            "DELETE FROM user_library WHERE user_id = ? AND library_id = ?",
            user,
            library,
        )
        .execute(&self.writer)
        .await?;
        Ok(())
    }

    /// Lets a profile use a library. It has no effect while the account can't use it.
    ///
    /// # Errors
    ///
    /// When the profile or library doesn't exist or the database fails.
    pub async fn grant_library_to_profile(
        &self,
        profile: ProfileId,
        library: LibraryId,
    ) -> Result<()> {
        sqlx::query!(
            "INSERT INTO profile_library (profile_id, library_id) VALUES (?, ?)
             ON CONFLICT DO NOTHING",
            profile,
            library,
        )
        .execute(&self.writer)
        .await?;
        Ok(())
    }
}

async fn insert_profile(
    connection: &mut SqliteConnection,
    user: UserId,
    name: &str,
) -> Result<ProfileId> {
    let id = sqlx::query_scalar!(
        r#"INSERT INTO profile (user_id, name) VALUES (?, ?) RETURNING id AS "id!: ProfileId""#,
        user,
        name,
    )
    .fetch_one(connection)
    .await?;
    Ok(id)
}
