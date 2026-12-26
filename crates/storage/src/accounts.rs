// SPDX-License-Identifier: AGPL-3.0-only

use crate::{Database, LibraryId, ProfileId, Result, UserId};

impl Database {
    /// Adds an account. The caller hashes the password (ADR-0012).
    ///
    /// # Errors
    ///
    /// When the login is taken or the database fails.
    pub async fn add_user(&self, login: &str, password_hash: &str) -> Result<UserId> {
        let id = sqlx::query_scalar!(
            r#"INSERT INTO user (login, password_hash) VALUES (?, ?) RETURNING id AS "id!: UserId""#,
            login,
            password_hash,
        )
        .fetch_one(&self.pool)
        .await?;
        Ok(id)
    }

    /// Adds a person who reads on an account.
    ///
    /// # Errors
    ///
    /// When the account already has a profile with this name or the database fails.
    pub async fn add_profile(&self, user: UserId, name: &str) -> Result<ProfileId> {
        let id = sqlx::query_scalar!(
            r#"INSERT INTO profile (user_id, name) VALUES (?, ?) RETURNING id AS "id!: ProfileId""#,
            user,
            name,
        )
        .fetch_one(&self.pool)
        .await?;
        Ok(id)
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
        .execute(&self.pool)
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
        .execute(&self.pool)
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
        .execute(&self.pool)
        .await?;
        Ok(())
    }
}
