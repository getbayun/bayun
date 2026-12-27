// SPDX-License-Identifier: AGPL-3.0-only

use sqlx::SqliteConnection;

use crate::{Database, Error, LibraryId, ProfileId, Result, UserId, accounts, when_taken};

/// A person who reads (ADR-0032).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Profile {
    /// Its identifier.
    pub id: ProfileId,
    /// The name, unique in the account.
    pub name: String,
    /// The libraries it can use.
    pub libraries: Vec<LibraryId>,
    /// Whether its history of reading is saved (ADR-0077).
    pub saves_history: bool,
}

/// What to change in a profile. The rest stays as it was.
#[derive(Debug, Clone, Default)]
pub struct ProfileChange {
    /// The name, unique in the account.
    pub name: Option<String>,
    /// All libraries it can use from now on.
    pub libraries: Option<Vec<LibraryId>>,
    /// Whether its history of reading is saved. What was saved earlier stays.
    pub saves_history: Option<bool>,
}

impl Database {
    /// A profile, if the account has it.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn profile(&self, user: UserId, id: ProfileId) -> Result<Option<Profile>> {
        let profiles = self.profiles_between(user, ProfileId(id.0.saturating_sub(1)), id, 1);
        Ok(profiles.await?.pop())
    }

    /// At most `limit` profiles of an account, the oldest first, starting after the one
    /// in `after`.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn profiles(
        &self,
        user: UserId,
        after: Option<ProfileId>,
        limit: u32,
    ) -> Result<Vec<Profile>> {
        let after = after.unwrap_or(ProfileId(0));
        self.profiles_between(user, after, ProfileId(i64::MAX), limit)
            .await
    }

    async fn profiles_between(
        &self,
        user: UserId,
        after: ProfileId,
        last: ProfileId,
        limit: u32,
    ) -> Result<Vec<Profile>> {
        let rows = sqlx::query!(
            r#"SELECT id AS "id: ProfileId", name, history_enabled AS "history_enabled: bool",
                      (SELECT json_group_array(profile_library.library_id)
                       FROM profile_library
                       JOIN user_library ON user_library.library_id = profile_library.library_id
                       WHERE profile_library.profile_id = profile.id
                         AND user_library.user_id = profile.user_id) AS "libraries!: String"
               FROM profile WHERE user_id = ? AND id > ? AND id <= ?
               ORDER BY id LIMIT ?"#,
            user,
            after,
            last,
            limit,
        )
        .fetch_all(&self.reader)
        .await?;
        rows.into_iter()
            .map(|row| {
                Ok(Profile {
                    id: row.id,
                    name: row.name,
                    libraries: accounts::library_ids(&row.libraries)?,
                    saves_history: row.history_enabled,
                })
            })
            .collect()
    }

    /// Whether a profile belongs to an account.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn has_profile(&self, user: UserId, profile: ProfileId) -> Result<bool> {
        let found = sqlx::query_scalar!(
            r#"SELECT EXISTS (SELECT 1 FROM profile WHERE id = ? AND user_id = ?) AS "found: bool""#,
            profile,
            user,
        )
        .fetch_one(&self.reader)
        .await?;
        Ok(found)
    }

    /// Adds another person who reads to an account.
    ///
    /// # Errors
    ///
    /// When the name is taken, the account can't use a library or the database fails.
    /// Nothing is saved then.
    pub async fn add_profile(
        &self,
        user: UserId,
        name: &str,
        libraries: &[LibraryId],
    ) -> Result<ProfileId> {
        let mut transaction = self.writer.begin().await?;
        let profile = insert_profile(&mut transaction, user, name).await?;
        set_libraries(&mut transaction, profile, libraries).await?;
        transaction.commit().await?;
        Ok(profile)
    }

    /// Changes a profile and returns whether the account has it.
    ///
    /// # Errors
    ///
    /// The same as [`Database::add_profile`].
    pub async fn change_profile(
        &self,
        user: UserId,
        profile: ProfileId,
        change: &ProfileChange,
    ) -> Result<bool> {
        let mut transaction = self.writer.begin().await?;
        let result = sqlx::query!(
            "UPDATE profile SET name = COALESCE(?, name),
                                history_enabled = COALESCE(?, history_enabled)
             WHERE id = ? AND user_id = ?",
            change.name,
            change.saves_history,
            profile,
            user,
        )
        .execute(&mut *transaction)
        .await
        .map_err(|error| when_taken(error, Error::ProfileNameTaken))?;
        if result.rows_affected() == 0 {
            return Ok(false);
        }
        if let Some(libraries) = &change.libraries {
            set_libraries(&mut transaction, profile, libraries).await?;
        }
        if change.saves_history == Some(false) {
            end_readings(&mut transaction, profile).await?;
        }
        transaction.commit().await?;
        Ok(true)
    }

    /// Deletes a profile with its progress and history, and returns whether the account
    /// had it. Devices limited to it are disconnected.
    ///
    /// # Errors
    ///
    /// When it is the last one or the database fails. Nothing is deleted then.
    pub async fn delete_profile(&self, user: UserId, profile: ProfileId) -> Result<bool> {
        let mut transaction = self.writer.begin().await?;
        let result = sqlx::query!(
            "DELETE FROM profile WHERE id = ? AND user_id = ?",
            profile,
            user,
        )
        .execute(&mut *transaction)
        .await?;
        if result.rows_affected() == 0 {
            return Ok(false);
        }
        let has_other = sqlx::query_scalar!(
            r#"SELECT EXISTS (SELECT 1 FROM profile WHERE user_id = ?) AS "has_other: bool""#,
            user,
        )
        .fetch_one(&mut *transaction)
        .await?;
        if !has_other {
            return Err(Error::LastProfile);
        }
        transaction.commit().await?;
        Ok(true)
    }
}

/// Ends open readings as unfinished, because nothing will say when they end.
async fn end_readings(connection: &mut SqliteConnection, profile: ProfileId) -> Result<()> {
    sqlx::query!(
        "UPDATE reading_run SET abandoned_at = max(started_at, COALESCE((
             SELECT updated_at FROM progress
             WHERE progress.profile_id = reading_run.profile_id
               AND progress.rendition_id = reading_run.rendition_id), started_at))
         WHERE profile_id = ? AND finished_at IS NULL AND abandoned_at IS NULL",
        profile,
    )
    .execute(&mut *connection)
    .await?;
    sqlx::query!(
        "UPDATE progress SET returned_at = NULL WHERE profile_id = ?",
        profile,
    )
    .execute(connection)
    .await?;
    Ok(())
}

pub(crate) async fn insert_profile(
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
    .await
    .map_err(|error| when_taken(error, Error::ProfileNameTaken))?;
    Ok(id)
}

/// Gives a profile exactly these libraries, all of them from the scope of its account.
async fn set_libraries(
    connection: &mut SqliteConnection,
    profile: ProfileId,
    libraries: &[LibraryId],
) -> Result<()> {
    let (libraries, count) = accounts::library_set(libraries)?;
    sqlx::query!("DELETE FROM profile_library WHERE profile_id = ?", profile)
        .execute(&mut *connection)
        .await?;
    let result = sqlx::query!(
        "INSERT INTO profile_library (profile_id, library_id)
         SELECT profile.id, user_library.library_id
         FROM profile JOIN user_library ON user_library.user_id = profile.user_id
         WHERE profile.id = ? AND user_library.library_id IN (SELECT value FROM json_each(?))",
        profile,
        libraries,
    )
    .execute(connection)
    .await?;
    if result.rows_affected() == count {
        Ok(())
    } else {
        Err(Error::NoLibrary)
    }
}
