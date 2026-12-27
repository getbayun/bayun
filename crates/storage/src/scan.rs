// SPDX-License-Identifier: AGPL-3.0-only

//! What the scanner reads and saves. Every change is one short transaction, so
//! an interrupted scan leaves nothing half-saved and can start again (ADR-0015).

use std::time::Duration;

use bayun_domain::{CbzManifest, FileMetadata, FileState, Format, Kind, ManifestPage};
use serde::Serialize;
use sqlx::SqliteConnection;

use crate::{Database, EditionId, FileId, LibraryId, RenditionId, Result, UnixMillis, WorkId};

/// Where a library is and what it holds.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Library {
    /// The folder.
    pub root_path: String,
    /// The kind of content when the format doesn't settle it.
    pub default_kind: Kind,
    /// How often the whole library is scanned.
    pub scan_interval: Duration,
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
    /// What recognises the contents (ADR-0069).
    pub fingerprint: String,
}

/// What the scanner found at a path.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileContents {
    /// The size in bytes.
    pub size: i64,
    /// The modification time in nanoseconds of Unix time.
    pub mtime_ns: i64,
    /// What recognises the contents, if the archive's list can be read (ADR-0069).
    pub fingerprint: Option<String>,
    /// Whether the file can be opened.
    pub state: FileState,
    /// The pages, if the file can be opened.
    pub manifest: Option<CbzManifest>,
    /// What the file says about itself, if that can be read.
    pub metadata: Option<FileMetadata>,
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
            "SELECT root_path, default_kind, scan_interval_minutes FROM library WHERE id = ?",
            id
        )
        .fetch_optional(&self.reader)
        .await?;
        row.map(|row| {
            Ok(Library {
                root_path: row.root_path,
                default_kind: row.default_kind.parse()?,
                // The schema allows only positive numbers.
                scan_interval: Duration::from_mins(row.scan_interval_minutes.unsigned_abs()),
            })
        })
        .transpose()
    }

    /// Changes how often the whole library is scanned.
    ///
    /// # Errors
    ///
    /// When it isn't between a minute and a year or the database fails.
    pub async fn set_scan_interval(&self, library: LibraryId, minutes: u32) -> Result<()> {
        sqlx::query!(
            "UPDATE library SET scan_interval_minutes = ? WHERE id = ?",
            minutes,
            library,
        )
        .execute(&self.writer)
        .await?;
        Ok(())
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
        .fetch_all(&self.reader)
        .await?;
        Ok(files)
    }

    /// The missing files of all libraries whose contents can be recognised.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn missing_files(&self) -> Result<Vec<MissingFile>> {
        let files = sqlx::query_as!(
            MissingFile,
            r#"SELECT id AS "id: FileId", relative_path, size, fingerprint AS "fingerprint!"
               FROM file WHERE missing_since IS NOT NULL AND fingerprint IS NOT NULL
               ORDER BY id"#,
        )
        .fetch_all(&self.reader)
        .await?;
        Ok(files)
    }

    /// Marks files as gone. Their renditions, progress and history stay (ADR-0008).
    ///
    /// # Errors
    ///
    /// When the database fails. Nothing is saved then.
    pub async fn mark_missing(&self, files: &[FileId], since: UnixMillis) -> Result<()> {
        let mut transaction = self.writer.begin().await?;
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
        let mut transaction = self.writer.begin().await?;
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
        title: &str,
        contents: &FileContents,
    ) -> Result<FileId> {
        let state = contents.state.as_str();
        let metadata = json(contents.metadata.as_ref())?;
        let right_to_left = contents
            .manifest
            .as_ref()
            .is_some_and(|it| it.right_to_left);
        let mut transaction = self.writer.begin().await?;
        let rendition = insert_cbz_work(&mut transaction, kind.as_str(), title).await?;
        let file = sqlx::query_scalar!(
            r#"INSERT INTO file (rendition_id, library_id, relative_path, size, mtime_ns,
                                 fingerprint, state, right_to_left, metadata_json)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) RETURNING id AS "id!: FileId""#,
            rendition,
            library,
            relative_path,
            contents.size,
            contents.mtime_ns,
            contents.fingerprint,
            state,
            right_to_left,
            metadata,
        )
        .fetch_one(&mut *transaction)
        .await?;
        if let Some(manifest) = &contents.manifest {
            insert_pages(&mut transaction, file, &manifest.pages).await?;
        }
        transaction.commit().await?;
        Ok(file)
    }

    /// Saves the new contents of a file that stayed in its place. What can't be
    /// read from a damaged file stays as it was, because progress refers to the
    /// old list of pages.
    ///
    /// # Errors
    ///
    /// When the database fails. Nothing is saved then.
    pub async fn replace_contents(&self, file: FileId, contents: &FileContents) -> Result<()> {
        let state = contents.state.as_str();
        let metadata = json(contents.metadata.as_ref())?;
        let right_to_left = contents.manifest.as_ref().map(|it| it.right_to_left);
        let mut transaction = self.writer.begin().await?;
        sqlx::query!(
            "UPDATE file SET size = ?, mtime_ns = ?, fingerprint = ?, state = ?,
                             right_to_left = COALESCE(?, right_to_left),
                             metadata_json = COALESCE(?, metadata_json),
                             missing_since = NULL
             WHERE id = ?",
            contents.size,
            contents.mtime_ns,
            contents.fingerprint,
            state,
            right_to_left,
            metadata,
            file,
        )
        .execute(&mut *transaction)
        .await?;
        if let Some(manifest) = &contents.manifest {
            sqlx::query!("DELETE FROM page WHERE file_id = ?", file)
                .execute(&mut *transaction)
                .await?;
            insert_pages(&mut transaction, file, &manifest.pages).await?;
        }
        transaction.commit().await?;
        Ok(())
    }

    /// Gives a missing file its new place and records it, so that a wrong match
    /// can be undone (ADR-0008). The contents are the same, so the rendition,
    /// progress and list of pages stay.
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
        now: UnixMillis,
    ) -> Result<()> {
        let mut transaction = self.writer.begin().await?;
        sqlx::query!(
            "INSERT INTO file_match (file_id, reason, old_path, new_path, matched_at)
             SELECT id, 'moved', relative_path, ?, ? FROM file WHERE id = ?",
            relative_path,
            now,
            file,
        )
        .execute(&mut *transaction)
        .await?;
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
        transaction.commit().await?;
        Ok(())
    }

    /// The state and list of pages of the file that is shown for a rendition.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn cbz_contents(
        &self,
        rendition: RenditionId,
    ) -> Result<Option<(FileState, Option<CbzManifest>)>> {
        // One transaction, so that a scan can't change the file between the two reads.
        let mut transaction = self.reader.begin().await?;
        let file = sqlx::query!(
            r#"SELECT id AS "id: FileId", state, right_to_left AS "right_to_left: bool"
               FROM file WHERE rendition_id = ?
               ORDER BY replaced_by IS NOT NULL, missing_since IS NOT NULL, part_index, id
               LIMIT 1"#,
            rendition,
        )
        .fetch_optional(&mut *transaction)
        .await?;
        let Some(file) = file else {
            return Ok(None);
        };
        let pages = sqlx::query_as!(
            ManifestPage,
            r#"SELECT entry AS "entry: u32", name FROM page WHERE file_id = ? ORDER BY number"#,
            file.id,
        )
        .fetch_all(&mut *transaction)
        .await?;
        // A comic that can be opened always has a page.
        let manifest = (!pages.is_empty()).then_some(CbzManifest {
            pages,
            right_to_left: file.right_to_left,
        });
        Ok(Some((file.state.parse()?, manifest)))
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
        .execute(&self.writer)
        .await?;
        Ok(())
    }
}

fn json(value: Option<&impl Serialize>) -> Result<Option<String>> {
    let json = value.map(serde_json::to_string);
    Ok(json.transpose()?)
}

/// Saves the pages of a file in reading order.
async fn insert_pages(
    connection: &mut SqliteConnection,
    file: FileId,
    pages: &[ManifestPage],
) -> Result<()> {
    // One statement for all of them, because a library has millions of pages.
    let pages = serde_json::to_string(pages)?;
    sqlx::query!(
        "INSERT INTO page (file_id, number, entry, name)
         SELECT ?, key, value ->> 'entry', value ->> 'name' FROM json_each(?)",
        file,
        pages,
    )
    .execute(connection)
    .await?;
    Ok(())
}

/// Adds a work with one edition and an empty CBZ rendition.
pub(crate) async fn insert_cbz_work(
    connection: &mut SqliteConnection,
    kind: &str,
    title: &str,
) -> Result<RenditionId> {
    let work = sqlx::query_scalar!(
        r#"INSERT INTO work (title, sort_title) VALUES (?, ?) RETURNING id AS "id!: WorkId""#,
        title,
        title,
    )
    .fetch_one(&mut *connection)
    .await?;
    let edition = sqlx::query_scalar!(
        r#"INSERT INTO edition (work_id, kind) VALUES (?, ?) RETURNING id AS "id!: EditionId""#,
        work,
        kind,
    )
    .fetch_one(&mut *connection)
    .await?;
    let format = Format::Cbz.as_str();
    let rendition = sqlx::query_scalar!(
        r#"INSERT INTO rendition (edition_id, format) VALUES (?, ?)
           RETURNING id AS "id!: RenditionId""#,
        edition,
        format,
    )
    .fetch_one(&mut *connection)
    .await?;
    Ok(rendition)
}
