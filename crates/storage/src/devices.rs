// SPDX-License-Identifier: AGPL-3.0-only

use crate::{Database, ProfileId, Result, TokenId, UnixMillis, UserId};

/// A device connected to an account with its own token (ADR-0012).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Device {
    /// The identifier of its token.
    pub id: TokenId,
    /// The name given by a person.
    pub name: String,
    /// The only profile the device can use, or none for all of the account.
    pub profile: Option<ProfileId>,
    /// When it was connected.
    pub created_at: UnixMillis,
}

/// Who sends a request.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SignedIn {
    /// The account.
    pub user: UserId,
    /// Whether the account can manage the server (ADR-0033).
    pub is_admin: bool,
    /// The token of the device.
    pub token: TokenId,
    /// The only profile the device can use, or none for all of the account.
    pub profile: Option<ProfileId>,
}

impl Database {
    /// Connects a device to an account. The caller hashes the token.
    ///
    /// # Errors
    ///
    /// When the account doesn't exist or the database fails.
    pub async fn add_device(
        &self,
        user: UserId,
        name: &str,
        token_hash: &str,
        now: UnixMillis,
    ) -> Result<Device> {
        let device = sqlx::query_as!(
            Device,
            r#"INSERT INTO api_token (user_id, device_name, token_hash, created_at)
               VALUES (?, ?, ?, ?)
               RETURNING id AS "id!: TokenId", device_name AS name,
                         profile_id AS "profile: ProfileId", created_at AS "created_at: UnixMillis""#,
            user,
            name,
            token_hash,
            now,
        )
        .fetch_one(&self.writer)
        .await?;
        Ok(device)
    }

    /// Whose token it is, unless the device was disconnected.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn signed_in(&self, token_hash: &str) -> Result<Option<SignedIn>> {
        let signed_in = sqlx::query_as!(
            SignedIn,
            r#"SELECT user_id AS "user: UserId", is_admin AS "is_admin: bool",
                      api_token.id AS "token: TokenId", profile_id AS "profile: ProfileId"
               FROM api_token JOIN user ON user.id = user_id
               WHERE token_hash = ? AND revoked_at IS NULL"#,
            token_hash,
        )
        .fetch_optional(&self.reader)
        .await?;
        Ok(signed_in)
    }

    /// At most `limit` connected devices of an account, the oldest first, starting
    /// after the one in `after`.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn devices(
        &self,
        user: UserId,
        after: Option<TokenId>,
        limit: u32,
    ) -> Result<Vec<Device>> {
        let after = after.unwrap_or(TokenId(0));
        let devices = sqlx::query_as!(
            Device,
            r#"SELECT id AS "id: TokenId", device_name AS name,
                      profile_id AS "profile: ProfileId", created_at AS "created_at: UnixMillis"
               FROM api_token WHERE user_id = ? AND revoked_at IS NULL AND id > ?
               ORDER BY id LIMIT ?"#,
            user,
            after,
            limit,
        )
        .fetch_all(&self.reader)
        .await?;
        Ok(devices)
    }

    /// Disconnects a device and returns whether the account had it. Unused pairing codes
    /// of the account stop working too, because a lost device could have made them.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn disconnect_device(
        &self,
        user: UserId,
        device: TokenId,
        now: UnixMillis,
    ) -> Result<bool> {
        let mut transaction = self.writer.begin().await?;
        let result = sqlx::query!(
            "UPDATE api_token SET revoked_at = ?
             WHERE id = ? AND user_id = ? AND revoked_at IS NULL",
            now,
            device,
            user,
        )
        .execute(&mut *transaction)
        .await?;
        let existed = result.rows_affected() > 0;
        if existed {
            sqlx::query!(
                "DELETE FROM pairing_code WHERE user_id = ? AND used_at IS NULL",
                user,
            )
            .execute(&mut *transaction)
            .await?;
        }
        transaction.commit().await?;
        Ok(existed)
    }

    /// Saves a one-time code that connects a device, and forgets the expired ones.
    /// Returns `false` when the profile isn't one of the account.
    ///
    /// # Errors
    ///
    /// When the account doesn't exist or the database fails.
    pub async fn add_pairing_code(
        &self,
        user: UserId,
        profile: Option<ProfileId>,
        device_name: &str,
        code_hash: &str,
        now: UnixMillis,
        expires_at: UnixMillis,
    ) -> Result<bool> {
        let mut transaction = self.writer.begin().await?;
        sqlx::query!("DELETE FROM pairing_code WHERE expires_at <= ?", now)
            .execute(&mut *transaction)
            .await?;
        let result = sqlx::query!(
            "INSERT INTO pairing_code (user_id, profile_id, device_name, code_hash, expires_at)
             SELECT ?1, ?2, ?3, ?4, ?5
             WHERE ?2 IS NULL OR EXISTS (SELECT 1 FROM profile WHERE id = ?2 AND user_id = ?1)",
            user,
            profile,
            device_name,
            code_hash,
            expires_at,
        )
        .execute(&mut *transaction)
        .await?;
        transaction.commit().await?;
        Ok(result.rows_affected() > 0)
    }

    /// Connects a device with a one-time code. Returns nothing when the code is wrong,
    /// used or expired.
    ///
    /// # Errors
    ///
    /// When the database fails. The code can be used again then.
    pub async fn use_pairing_code(
        &self,
        code_hash: &str,
        token_hash: &str,
        now: UnixMillis,
    ) -> Result<Option<Device>> {
        let mut transaction = self.writer.begin().await?;
        let code = sqlx::query!(
            "UPDATE pairing_code SET used_at = ?1
             WHERE code_hash = ?2 AND used_at IS NULL AND expires_at > ?1
             RETURNING user_id, profile_id, device_name",
            now,
            code_hash,
        )
        .fetch_optional(&mut *transaction)
        .await?;
        let Some(code) = code else {
            return Ok(None);
        };
        let device = sqlx::query_as!(
            Device,
            r#"INSERT INTO api_token (user_id, profile_id, device_name, token_hash, created_at)
               VALUES (?, ?, ?, ?, ?)
               RETURNING id AS "id!: TokenId", device_name AS name,
                         profile_id AS "profile: ProfileId", created_at AS "created_at: UnixMillis""#,
            code.user_id,
            code.profile_id,
            code.device_name,
            token_hash,
            now,
        )
        .fetch_one(&mut *transaction)
        .await?;
        transaction.commit().await?;
        Ok(Some(device))
    }
}
