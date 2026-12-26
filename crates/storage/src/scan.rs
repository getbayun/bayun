// SPDX-License-Identifier: AGPL-3.0-only

//! What the scanner reads and saves. Every change is one short transaction, so
//! an interrupted scan leaves nothing half-saved and can start again (ADR-0015).

use bayun_domain::{CbzManifest, FileState, Format, Kind};
use sqlx::SqliteConnection;

use crate::{Database, EditionId, FileId, LibraryId, RenditionId, Result, UnixMillis};

/// Where a library is and what it holds.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Library {
    /// The folder.
    pub root_path: String,
    /// The kind of content when the format doesn't settle it.
    pub default_kind: Kind,
}

/// A file as the last scan saw it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct KnownFile {
    /// The identifier.
    pub id: FileId,
    /// The path inside the library, with `/` between folders.
    pub relative_path: String,
    /// The size in bytes.
    pub size: i64,
    /// The modification time in nanoseconds of Unix time.
    pub mtime_ns: i64,
    /// Whether the file was gone.
    pub is_missing: bool,
}

/// A file that is gone from its place, but can be recognised in another one.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MissingFile {
    /// The identifier.
    pub id: FileId,
    /// The last known path.
    pub relative_path: String,
    /// The size in bytes.
    pub size: i64,
    /// The BLAKE3 hash of the contents.
    pub blake3: String,
}

/// A file whose hash wasn't computed yet.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UnhashedFile {
    /// The identifier.
    pub id: FileId,
    /// The path inside the library.
    pub relative_path: String,
    /// The size in bytes.
    pub size: i64,
    /// The modification time in nanoseconds of Unix time.
    pub mtime_ns: i64,
}

/// What the scanner found at a path.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileContents {
    /// The size in bytes.
    pub size: i64,
    /// The modification time in nanoseconds of Unix time.
    pub mtime_ns: i64,
    /// The BLAKE3 hash, if it was needed to recognise the file.
    pub blake3: Option<String>,
    /// Whether the file can be opened.
    pub state: FileState,
    /// The pages, if the file can be opened.
    pub manifest: Option<CbzManifest>,
}

/// What the file says about itself.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ComicDescription {
    /// The title of the work.
    pub title: String,
    /// The title to sort by.
    pub sort_title: String,
    /// Data about the edition.
    pub publication: Publication,
}

/// The part of the edition data that files state themselves. An empty field
/// means unknown.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Publication {
    /// The language.
    pub language: Option<String>,
    /// The publisher.
    pub publisher: Option<String>,
    /// When this edition was published.
    pub published: Option<String>,
}

impl Database {
    /// A library, if it exists.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn library(&self, id: LibraryId) -> Result<Option<Library>> {
        let row = sqlx::query!(
            "SELECT root_path, default_kind FROM library WHERE id = ?",
            id
        )
        .fetch_optional(&self.pool)
        .await?;
        row.map(|row| {
            Ok(Library {
                root_path: row.root_path,
                default_kind: row.default_kind.parse()?,
            })
        })
        .transpose()
    }

    /// All files of a library, also the missing ones.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn known_files(&self, library: LibraryId) -> Result<Vec<KnownFile>> {
        let files = sqlx::query_as!(
            KnownFile,
            r#"SELECT id AS "id: FileId", relative_path, size, mtime_ns,
                      missing_since IS NOT NULL AS "is_missing!: bool"
               FROM file WHERE library_id = ?"#,
            library,
        )
        .fetch_all(&self.pool)
        .await?;
        Ok(files)
    }

    /// The missing files of all libraries whose contents are known by their hash.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn missing_files(&self) -> Result<Vec<MissingFile>> {
        let files = sqlx::query_as!(
            MissingFile,
            r#"SELECT id AS "id: FileId", relative_path, size, blake3 AS "blake3!"
               FROM file WHERE missing_since IS NOT NULL AND blake3 IS NOT NULL ORDER BY id"#,
        )
        .fetch_all(&self.pool)
        .await?;
        Ok(files)
    }

    /// Marks files as gone. Their renditions, progress and history stay (ADR-0008).
    ///
    /// # Errors
    ///
    /// When the database fails. Nothing is saved then.
    pub async fn mark_missing(&self, files: &[FileId], since: UnixMillis) -> Result<()> {
        let mut transaction = self.pool.begin().await?;
        for file in files {
            sqlx::query!(
                "UPDATE file SET missing_since = ? WHERE id = ? AND missing_since IS NULL",
                since,
                file,
            )
            .execute(&mut *transaction)
            .await?;
        }
        transaction.commit().await?;
        Ok(())
    }

    /// Notes that missing files are back, unchanged, in the same place.
    ///
    /// # Errors
    ///
    /// When the database fails. Nothing is saved then.
    pub async fn mark_found(&self, files: &[FileId]) -> Result<()> {
        let mut transaction = self.pool.begin().await?;
        for file in files {
            sqlx::query!("UPDATE file SET missing_since = NULL WHERE id = ?", file)
                .execute(&mut *transaction)
                .await?;
        }
        transaction.commit().await?;
        Ok(())
    }

    /// Adds a new work with one edition, one CBZ rendition and its file.
    ///
    /// # Errors
    ///
    /// When the library already has a file with this path or the database fails.
    /// Nothing is saved then.
    pub async fn add_comic(
        &self,
        library: LibraryId,
        relative_path: &str,
        kind: Kind,
        contents: &FileContents,
        description: &ComicDescription,
    ) -> Result<FileId> {
        let (kind, format) = (kind.as_str(), Format::Cbz.as_str());
        let publication = &description.publication;
        let state = contents.state.as_str();
        let manifest = manifest_json(contents)?;

        let mut transaction = self.pool.begin().await?;
        let work = sqlx::query_scalar!(
            r#"INSERT INTO work (title, sort_title) VALUES (?, ?) RETURNING id AS "id!: i64""#,
            description.title,
            description.sort_title,
        )
        .fetch_one(&mut *transaction)
        .await?;
        let edition = sqlx::query_scalar!(
            r#"INSERT INTO edition (work_id, kind, language, publisher, published)
               VALUES (?, ?, ?, ?, ?) RETURNING id AS "id!: EditionId""#,
            work,
            kind,
            publication.language,
            publication.publisher,
            publication.published,
        )
        .fetch_one(&mut *transaction)
        .await?;
        let rendition = sqlx::query_scalar!(
            r#"INSERT INTO rendition (edition_id, format) VALUES (?, ?)
               RETURNING id AS "id!: RenditionId""#,
            edition,
            format,
        )
        .fetch_one(&mut *transaction)
        .await?;
        let file = sqlx::query_scalar!(
            r#"INSERT INTO file (rendition_id, library_id, relative_path, size, mtime_ns,
                                 blake3, state, manifest_json)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?) RETURNING id AS "id!: FileId""#,
            rendition,
            library,
            relative_path,
            contents.size,
            contents.mtime_ns,
            contents.blake3,
            state,
            manifest,
        )
        .fetch_one(&mut *transaction)
        .await?;
        transaction.commit().await?;
        Ok(file)
    }

    /// Saves the new contents of a file that stayed in its place. A description
    /// is missing when the file doesn't state one that can be read. The old data
    /// stays then.
    ///
    /// # Errors
    ///
    /// When the database fails. Nothing is saved then.
    pub async fn replace_contents(
        &self,
        file: FileId,
        contents: &FileContents,
        description: Option<&ComicDescription>,
    ) -> Result<()> {
        let state = contents.state.as_str();
        let manifest = manifest_json(contents)?;
        let mut transaction = self.pool.begin().await?;
        // A damaged file keeps the old list of pages, because progress refers to it.
        sqlx::query!(
            "UPDATE file SET size = ?, mtime_ns = ?, blake3 = ?, state = ?,
                             manifest_json = COALESCE(?, manifest_json), missing_since = NULL
             WHERE id = ?",
            contents.size,
            contents.mtime_ns,
            contents.blake3,
            state,
            manifest,
            file,
        )
        .execute(&mut *transaction)
        .await?;
        if let Some(description) = description {
            describe(&mut transaction, file, description).await?;
        }
        transaction.commit().await?;
        Ok(())
    }

    /// Gives a missing file its new place. The contents are the same, so the
    /// rendition, progress and list of pages stay.
    ///
    /// # Errors
    ///
    /// When the place is taken or the database fails. Nothing is saved then.
    pub async fn move_file(
        &self,
        file: FileId,
        library: LibraryId,
        relative_path: &str,
        mtime_ns: i64,
        description: Option<&ComicDescription>,
    ) -> Result<()> {
        let mut transaction = self.pool.begin().await?;
        sqlx::query!(
            "UPDATE file SET library_id = ?, relative_path = ?, mtime_ns = ?, missing_since = NULL
             WHERE id = ?",
            library,
            relative_path,
            mtime_ns,
            file,
        )
        .execute(&mut *transaction)
        .await?;
        if let Some(description) = description {
            describe(&mut transaction, file, description).await?;
        }
        transaction.commit().await?;
        Ok(())
    }

    /// The files of a library that wait for their hash.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn unhashed_files(&self, library: LibraryId) -> Result<Vec<UnhashedFile>> {
        let files = sqlx::query_as!(
            UnhashedFile,
            r#"SELECT id AS "id: FileId", relative_path, size, mtime_ns FROM file
               WHERE library_id = ? AND blake3 IS NULL AND missing_since IS NULL
               ORDER BY relative_path"#,
            library,
        )
        .fetch_all(&self.pool)
        .await?;
        Ok(files)
    }

    /// Saves a hash, unless the file changed or moved while it was computed.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn save_hash(&self, file: &UnhashedFile, blake3: &str) -> Result<()> {
        sqlx::query!(
            "UPDATE file SET blake3 = ?
             WHERE id = ? AND relative_path = ? AND size = ? AND mtime_ns = ?",
            blake3,
            file.id,
            file.relative_path,
            file.size,
            file.mtime_ns,
        )
        .execute(&self.pool)
        .await?;
        Ok(())
    }

    /// The state of the first file of a rendition and its list of pages.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn cbz_contents(
        &self,
        rendition: RenditionId,
    ) -> Result<Option<(FileState, Option<CbzManifest>)>> {
        let row = sqlx::query!(
            "SELECT state, manifest_json FROM file WHERE rendition_id = ?
             ORDER BY part_index, id LIMIT 1",
            rendition,
        )
        .fetch_optional(&self.pool)
        .await?;
        row.map(|row| {
            let manifest = row.manifest_json.as_deref().map(serde_json::from_str);
            Ok((row.state.parse()?, manifest.transpose()?))
        })
        .transpose()
    }

    /// Saves a correction made by a person. The fields that change are locked,
    /// so a scan won't overwrite them (ADR-0026).
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn correct_publication(
        &self,
        edition: EditionId,
        publication: &Publication,
    ) -> Result<()> {
        sqlx::query!(
            "UPDATE edition SET
                 language = ?1, publisher = ?2, published = ?3,
                 locked_fields = (SELECT json_group_array(value) FROM (
                     SELECT value FROM json_each(edition.locked_fields)
                     UNION SELECT 'language' WHERE edition.language IS NOT ?1
                     UNION SELECT 'publisher' WHERE edition.publisher IS NOT ?2
                     UNION SELECT 'published' WHERE edition.published IS NOT ?3))
             WHERE id = ?4",
            publication.language,
            publication.publisher,
            publication.published,
            edition,
        )
        .execute(&self.pool)
        .await?;
        Ok(())
    }
}

fn manifest_json(contents: &FileContents) -> Result<Option<String>> {
    let json = contents.manifest.as_ref().map(serde_json::to_string);
    Ok(json.transpose()?)
}

/// Refreshes the work and edition of a file, except for locked fields.
async fn describe(
    connection: &mut SqliteConnection,
    file: FileId,
    description: &ComicDescription,
) -> Result<()> {
    let edition = sqlx::query!(
        r#"SELECT edition.id AS "id: EditionId", edition.work_id
           FROM file
           JOIN rendition ON rendition.id = file.rendition_id
           JOIN edition ON edition.id = rendition.edition_id
           WHERE file.id = ?"#,
        file,
    )
    .fetch_one(&mut *connection)
    .await?;
    sqlx::query!(
        "UPDATE work SET title = ?, sort_title = ? WHERE id = ?",
        description.title,
        description.sort_title,
        edition.work_id,
    )
    .execute(&mut *connection)
    .await?;
    let publication = &description.publication;
    sqlx::query!(
        "UPDATE edition SET
             language = CASE WHEN 'language' IN (SELECT value FROM json_each(locked_fields))
                             THEN language ELSE ? END,
             publisher = CASE WHEN 'publisher' IN (SELECT value FROM json_each(locked_fields))
                              THEN publisher ELSE ? END,
             published = CASE WHEN 'published' IN (SELECT value FROM json_each(locked_fields))
                              THEN published ELSE ? END
         WHERE id = ?",
        publication.language,
        publication.publisher,
        publication.published,
        edition.id,
    )
    .execute(&mut *connection)
    .await?;
    Ok(())
}
