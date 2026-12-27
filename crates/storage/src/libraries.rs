// SPDX-License-Identifier: AGPL-3.0-only

use std::{path::Path, time::Duration};

use bayun_domain::{Kind, QuietHours};
use sqlx::SqliteConnection;

use crate::{Database, Error, LibraryId, ProfileId, Result, UserId};

/// A folder with the user's files, which the server only reads.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NewLibrary {
    /// The name shown to people.
    pub name: String,
    /// The full path of the folder. No library is inside another.
    pub root_path: String,
    /// The kind of content when the format doesn't settle it.
    pub default_kind: Kind,
}

/// A library and its settings.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Library {
    /// Its identifier.
    pub id: LibraryId,
    /// The name shown to people.
    pub name: String,
    /// The folder.
    pub root_path: String,
    /// The kind of content when the format doesn't settle it.
    pub default_kind: Kind,
    /// How often the whole library is scanned.
    pub scan_interval: Duration,
    /// When such a scan may start. Without them, at any time (ADR-0073).
    pub quiet_hours: Option<QuietHours>,
}

/// What to change in a library. The rest stays as it was.
#[derive(Debug, Clone, Default)]
pub struct LibraryChange {
    /// The name shown to people.
    pub name: Option<String>,
    /// The folder. The paths of files inside have to stay the same.
    pub root_path: Option<String>,
    /// The kind of new content when the format doesn't settle it.
    pub default_kind: Option<Kind>,
    /// Minutes between full scans, from a minute to a year.
    pub scan_interval_minutes: Option<u32>,
    /// When a full scan that is due may start. The inner nothing removes them.
    pub quiet_hours: Option<Option<QuietHours>>,
}

/// The columns of [`Library`] as the database keeps them.
struct Row {
    id: LibraryId,
    name: String,
    root_path: String,
    default_kind: String,
    scan_interval_minutes: i64,
    quiet_from: Option<u16>,
    quiet_to: Option<u16>,
}

impl TryFrom<Row> for Library {
    type Error = Error;

    fn try_from(row: Row) -> Result<Self> {
        Ok(Self {
            id: row.id,
            name: row.name,
            root_path: row.root_path,
            default_kind: row.default_kind.parse()?,
            // The schema allows only positive numbers.
            scan_interval: Duration::from_mins(row.scan_interval_minutes.unsigned_abs()),
            quiet_hours: row
                .quiet_from
                .zip(row.quiet_to)
                .and_then(|(from, to)| QuietHours::new(from, to)),
        })
    }
}

impl Database {
    /// Adds a library. Nobody can use it until an account and a profile get it.
    ///
    /// # Errors
    ///
    /// When another library has the folder or the database fails.
    pub async fn add_library(&self, library: &NewLibrary) -> Result<LibraryId> {
        let mut transaction = self.writer.begin().await?;
        require_own_folder(&mut transaction, &library.root_path, None).await?;
        let kind = library.default_kind.as_str();
        let id = sqlx::query_scalar!(
            r#"INSERT INTO library (name, root_path, default_kind) VALUES (?, ?, ?)
               RETURNING id AS "id!: LibraryId""#,
            library.name,
            library.root_path,
            kind,
        )
        .fetch_one(&mut *transaction)
        .await?;
        transaction.commit().await?;
        Ok(id)
    }

    /// Changes a library and returns whether it exists.
    ///
    /// # Errors
    ///
    /// When another library has the folder, the interval is wrong or the database fails.
    pub async fn change_library(&self, id: LibraryId, change: &LibraryChange) -> Result<bool> {
        let mut transaction = self.writer.begin().await?;
        if let Some(folder) = &change.root_path {
            require_own_folder(&mut transaction, folder, Some(id)).await?;
        }
        let kind = change.default_kind.map(Kind::as_str);
        let sets_hours = change.quiet_hours.is_some();
        let (from, to) = change
            .quiet_hours
            .flatten()
            .map(|hours| (hours.from(), hours.to()))
            .unzip();
        let result = sqlx::query!(
            "UPDATE library SET name = COALESCE(?, name),
                                root_path = COALESCE(?, root_path),
                                default_kind = COALESCE(?, default_kind),
                                scan_interval_minutes = COALESCE(?, scan_interval_minutes),
                                quiet_from = CASE WHEN ? THEN ? ELSE quiet_from END,
                                quiet_to = CASE WHEN ? THEN ? ELSE quiet_to END
             WHERE id = ?",
            change.name,
            change.root_path,
            kind,
            change.scan_interval_minutes,
            sets_hours,
            from,
            sets_hours,
            to,
            id,
        )
        .execute(&mut *transaction)
        .await?;
        transaction.commit().await?;
        Ok(result.rows_affected() > 0)
    }

    /// Forgets a library and its files, and returns whether it existed. Renditions,
    /// progress and history stay (ADR-0008).
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn remove_library(&self, library: LibraryId) -> Result<bool> {
        let result = sqlx::query!("DELETE FROM library WHERE id = ?", library)
            .execute(&self.writer)
            .await?;
        Ok(result.rows_affected() > 0)
    }

    /// A library, if it exists.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn library(&self, id: LibraryId) -> Result<Option<Library>> {
        let row = sqlx::query_as!(
            Row,
            r#"SELECT id AS "id: LibraryId", name, root_path, default_kind,
                      scan_interval_minutes, quiet_from AS "quiet_from: u16",
                      quiet_to AS "quiet_to: u16"
               FROM library WHERE id = ?"#,
            id,
        )
        .fetch_optional(&self.reader)
        .await?;
        row.map(Library::try_from).transpose()
    }

    /// At most `limit` libraries, the oldest first, starting after the one in `after`.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn libraries(&self, after: Option<LibraryId>, limit: u32) -> Result<Vec<Library>> {
        let after = after.unwrap_or(LibraryId(0));
        let rows = sqlx::query_as!(
            Row,
            r#"SELECT id AS "id: LibraryId", name, root_path, default_kind,
                      scan_interval_minutes, quiet_from AS "quiet_from: u16",
                      quiet_to AS "quiet_to: u16"
               FROM library WHERE id > ? ORDER BY id LIMIT ?"#,
            after,
            limit,
        )
        .fetch_all(&self.reader)
        .await?;
        rows.into_iter().map(Library::try_from).collect()
    }

    /// The libraries that the profiles of an account can get, the oldest first (ADR-0033).
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn account_libraries(&self, user: UserId) -> Result<Vec<Library>> {
        let rows = sqlx::query_as!(
            Row,
            r#"SELECT library.id AS "id: LibraryId", name, root_path, default_kind,
                      scan_interval_minutes, quiet_from AS "quiet_from: u16",
                      quiet_to AS "quiet_to: u16"
               FROM library JOIN user_library ON library_id = library.id
               WHERE user_id = ? ORDER BY library.id"#,
            user,
        )
        .fetch_all(&self.reader)
        .await?;
        rows.into_iter().map(Library::try_from).collect()
    }

    /// At most `limit` libraries that a profile can use, the oldest first, starting after
    /// the one in `after` (ADR-0033).
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn libraries_visible_to(
        &self,
        profile: ProfileId,
        after: Option<LibraryId>,
        limit: u32,
    ) -> Result<Vec<Library>> {
        let after = after.unwrap_or(LibraryId(0));
        // The profile's scope never exceeds the account's, so both must have the library.
        let rows = sqlx::query_as!(
            Row,
            r#"SELECT library.id AS "id: LibraryId", library.name, root_path, default_kind,
                      scan_interval_minutes, quiet_from AS "quiet_from: u16",
                      quiet_to AS "quiet_to: u16"
               FROM library
               JOIN profile_library ON profile_library.library_id = library.id
               JOIN profile ON profile.id = profile_library.profile_id
               JOIN user_library ON user_library.user_id = profile.user_id
                                AND user_library.library_id = library.id
               WHERE profile.id = ? AND library.id > ?
               ORDER BY library.id LIMIT ?"#,
            profile,
            after,
            limit,
        )
        .fetch_all(&self.reader)
        .await?;
        rows.into_iter().map(Library::try_from).collect()
    }
}

/// Fails when another library has the folder, one inside it or one around it, because
/// its files would be in both.
async fn require_own_folder(
    connection: &mut SqliteConnection,
    folder: &str,
    library: Option<LibraryId>,
) -> Result<()> {
    let others = sqlx::query_scalar!("SELECT root_path FROM library WHERE id IS NOT ?", library)
        .fetch_all(connection)
        .await?;
    let folder = Path::new(folder);
    let is_shared =
        |other: &String| folder.starts_with(other) || Path::new(other).starts_with(folder);
    if others.iter().any(is_shared) {
        return Err(Error::FolderTaken);
    }
    Ok(())
}
