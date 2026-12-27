// SPDX-License-Identifier: AGPL-3.0-only

//! The place of comics in the catalogue: series, numbers and revisions (ADR-0065).

use bayun_domain::{CoverageUnit, FileMetadata, SequenceNumber, search_key};
use sqlx::SqliteConnection;

use crate::{
    Database, EditionId, FileId, LibraryId, Publication, RenditionId, Result, SeriesId, UnixMillis,
    WorkId, catalogue::sequence_number, scan::insert_cbz_work,
};

/// A CBZ file with the work it belongs to.
#[derive(Debug, Clone, PartialEq)]
pub struct CataloguedFile {
    /// The identifier.
    pub id: FileId,
    /// The path inside the library.
    pub relative_path: String,
    /// Whether the file is gone.
    pub is_missing: bool,
    /// The newer revision that is shown instead.
    pub replaced_by: Option<FileId>,
    /// What the file says about itself.
    pub metadata: FileMetadata,
    /// The rendition.
    pub rendition: RenditionId,
    /// The edition.
    pub edition: EditionId,
    /// The work.
    pub work: WorkId,
    /// The place of the work in the catalogue.
    pub place: ComicPlace,
    /// Whether the work collects other volumes, so it has no number (ADR-0026).
    pub is_collected: bool,
    /// Names of the edition's fields that a person corrected.
    pub locked_fields: Vec<String>,
}

/// How a comic is shown in the catalogue.
#[derive(Debug, Clone, PartialEq)]
pub struct ComicPlace {
    /// The title of the work.
    pub title: String,
    /// The title to sort by.
    pub sort_title: String,
    /// Data about the edition.
    pub publication: Publication,
    /// The place in the series of its folder.
    pub series: Option<SeriesPlace>,
}

/// The place of a comic in the series of its folder.
#[derive(Debug, Clone, PartialEq)]
pub struct SeriesPlace {
    /// The series.
    pub series: SeriesId,
    /// The number, if it is known.
    pub number: Option<SequenceNumber>,
    /// Whether the number is a volume or a chapter, if it is known.
    pub unit: Option<CoverageUnit>,
    /// Sorts comics without a number.
    pub sort_name: String,
}

/// A folder that leads to a series.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SeriesFolder {
    /// The path inside the library. Empty for its root folder.
    pub folder: String,
    /// In the root folder, the series that the files state. Empty elsewhere.
    pub label: String,
    /// The series.
    pub series: SeriesId,
    /// The title of the series.
    pub title: String,
}

impl Database {
    /// All CBZ files of a library with their place in the catalogue, by path.
    ///
    /// # Errors
    ///
    /// When the database fails or holds JSON that can't be read.
    pub async fn catalogued_files(&self, library: LibraryId) -> Result<Vec<CataloguedFile>> {
        let rows = sqlx::query!(
            r#"SELECT file.id AS "id: FileId", file.relative_path,
                      file.missing_since IS NOT NULL AS "is_missing!: bool",
                      file.replaced_by AS "replaced_by: FileId", file.metadata_json,
                      rendition.id AS "rendition: RenditionId",
                      edition.id AS "edition: EditionId", work.id AS "work: WorkId",
                      work.title, work.sort_title,
                      edition.language, edition.publisher, edition.published,
                      edition.locked_fields,
                      EXISTS (SELECT 1 FROM edition_coverage
                              WHERE edition_id = edition.id AND unit = 'volume')
                          AS "is_collected!: bool",
                      series_work.series_id AS "series?: SeriesId",
                      series_work.number_text, series_work.number_sort,
                      series_work.number_unit,
                      series_work.sort_name AS "sort_name?"
               FROM file
               JOIN rendition ON rendition.id = file.rendition_id
               JOIN edition ON edition.id = rendition.edition_id
               JOIN work ON work.id = edition.work_id
               LEFT JOIN series_work ON series_work.work_id = work.id
                                    AND series_work.from_folder = 1
               WHERE file.library_id = ? AND rendition.format = 'cbz'
               ORDER BY file.relative_path"#,
            library,
        )
        .fetch_all(&self.reader)
        .await?;
        rows.into_iter()
            .map(|row| {
                let metadata = row.metadata_json.as_deref().map(serde_json::from_str);
                let number = sequence_number(row.number_text, row.number_sort);
                let unit = row.number_unit.map(|unit| unit.parse()).transpose()?;
                Ok(CataloguedFile {
                    id: row.id,
                    relative_path: row.relative_path,
                    is_missing: row.is_missing,
                    replaced_by: row.replaced_by,
                    metadata: metadata.transpose()?.unwrap_or_default(),
                    rendition: row.rendition,
                    edition: row.edition,
                    work: row.work,
                    place: ComicPlace {
                        title: row.title,
                        sort_title: row.sort_title,
                        publication: Publication {
                            language: row.language,
                            publisher: row.publisher,
                            published: row.published,
                        },
                        series: row.series.map(|series| SeriesPlace {
                            series,
                            number,
                            unit,
                            sort_name: row.sort_name.unwrap_or_default(),
                        }),
                    },
                    is_collected: row.is_collected,
                    locked_fields: serde_json::from_str(&row.locked_fields)?,
                })
            })
            .collect()
    }

    /// Puts a comic in its place, except for fields that a person corrected.
    ///
    /// # Errors
    ///
    /// When the series doesn't exist or the database fails. Nothing is saved then.
    pub async fn place_comic(
        &self,
        work: WorkId,
        edition: EditionId,
        place: &ComicPlace,
    ) -> Result<()> {
        let key = search_key(&place.title);
        let mut transaction = self.writer.begin().await?;
        sqlx::query!(
            "UPDATE work SET title = ?, sort_title = ?, search_title = ? WHERE id = ?",
            place.title,
            place.sort_title,
            key,
            work,
        )
        .execute(&mut *transaction)
        .await?;
        let publication = &place.publication;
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
            edition,
        )
        .execute(&mut *transaction)
        .await?;
        sqlx::query!(
            "DELETE FROM series_work WHERE work_id = ? AND from_folder = 1",
            work
        )
        .execute(&mut *transaction)
        .await?;
        if let Some(place) = &place.series {
            let text = place.number.as_ref().map(|number| &number.text);
            let sort = place.number.as_ref().and_then(|number| number.sort);
            let unit = place.unit.map(CoverageUnit::as_str);
            // A person may have put the work in the same series. Their entry stays. A volume
            // that they marked as collected during the scan gets no number either.
            sqlx::query!(
                "INSERT INTO series_work (series_id, work_id, number_text, number_sort,
                                          number_unit, sort_name, from_folder)
                 SELECT ?1, ?2, CASE WHEN NOT is_collected THEN ?3 END,
                        CASE WHEN NOT is_collected THEN ?4 END,
                        CASE WHEN NOT is_collected THEN ?5 END, ?6, 1
                 FROM (SELECT EXISTS (SELECT 1 FROM edition_coverage
                                      WHERE edition_id = ?7 AND unit = 'volume') AS is_collected)
                 WHERE true ON CONFLICT DO NOTHING",
                place.series,
                work,
                text,
                sort,
                unit,
                place.sort_name,
                edition,
            )
            .execute(&mut *transaction)
            .await?;
        }
        transaction.commit().await?;
        Ok(())
    }

    /// The folders of a library that lead to series.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn series_folders(&self, library: LibraryId) -> Result<Vec<SeriesFolder>> {
        let folders = sqlx::query_as!(
            SeriesFolder,
            r#"SELECT series_folder.folder, series_folder.label,
                      series.id AS "series: SeriesId", series.title
               FROM series_folder JOIN series ON series.id = series_folder.series_id
               WHERE series_folder.library_id = ?
               ORDER BY series_folder.folder, series_folder.label"#,
            library,
        )
        .fetch_all(&self.reader)
        .await?;
        Ok(folders)
    }

    /// Creates a series for a folder.
    ///
    /// # Errors
    ///
    /// When the folder already leads to a series or the database fails. Nothing is
    /// saved then.
    pub async fn add_series_folder(
        &self,
        library: LibraryId,
        folder: &str,
        label: &str,
        title: &str,
        sort_title: &str,
    ) -> Result<SeriesId> {
        let key = search_key(title);
        let mut transaction = self.writer.begin().await?;
        let series = sqlx::query_scalar!(
            r#"INSERT INTO series (title, sort_title, search_title) VALUES (?, ?, ?)
               RETURNING id AS "id!: SeriesId""#,
            title,
            sort_title,
            key,
        )
        .fetch_one(&mut *transaction)
        .await?;
        sqlx::query!(
            "INSERT INTO series_folder (library_id, folder, label, series_id) VALUES (?, ?, ?, ?)",
            library,
            folder,
            label,
            series,
        )
        .execute(&mut *transaction)
        .await?;
        transaction.commit().await?;
        Ok(series)
    }

    /// Lets a new folder take over a series from a folder without any files, which
    /// is what a renamed folder looks like. Returns whether there was one.
    ///
    /// # Errors
    ///
    /// When the new folder already leads to a series or the database fails.
    pub async fn take_over_series(
        &self,
        series: SeriesId,
        library: LibraryId,
        folder: &str,
    ) -> Result<bool> {
        let taken = sqlx::query!(
            "UPDATE series_folder SET library_id = ?, folder = ?
             WHERE rowid = (
                 SELECT old.rowid FROM series_folder AS old
                 WHERE old.series_id = ? AND old.folder <> '' AND NOT EXISTS (
                     SELECT 1 FROM file
                     WHERE file.library_id = old.library_id AND file.missing_since IS NULL
                       AND substr(file.relative_path, 1, length(old.folder) + 1) = old.folder || '/'
                       AND instr(substr(file.relative_path, length(old.folder) + 2), '/') = 0)
                 LIMIT 1)",
            library,
            folder,
            series,
        )
        .execute(&self.writer)
        .await?;
        Ok(taken.rows_affected() > 0)
    }

    /// Changes the title of a series.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn set_series_title(
        &self,
        series: SeriesId,
        title: &str,
        sort_title: &str,
    ) -> Result<()> {
        let key = search_key(title);
        sqlx::query!(
            "UPDATE series SET title = ?, sort_title = ?, search_title = ? WHERE id = ?",
            title,
            sort_title,
            key,
            series,
        )
        .execute(&self.writer)
        .await?;
        Ok(())
    }

    /// Makes a file an older revision of another one. Both share one rendition
    /// then: the one that existed first, with the progress and history of both.
    ///
    /// # Errors
    ///
    /// When a file doesn't exist or the database fails. Nothing is saved then.
    pub async fn replace_file(&self, older: FileId, newer: FileId, now: UnixMillis) -> Result<()> {
        let mut transaction = self.writer.begin().await?;
        sqlx::query!("UPDATE file SET replaced_by = NULL WHERE id = ?", newer)
            .execute(&mut *transaction)
            .await?;
        sqlx::query!("UPDATE file SET replaced_by = ? WHERE id = ?", newer, older)
            .execute(&mut *transaction)
            .await?;
        sqlx::query!(
            "INSERT INTO file_match (file_id, reason, old_path, new_path, matched_at)
             SELECT newer.id, 'revision', older.relative_path, newer.relative_path, ?
             FROM file AS newer, file AS older WHERE newer.id = ? AND older.id = ?",
            now,
            newer,
            older,
        )
        .execute(&mut *transaction)
        .await?;
        let first = rendition_of(&mut transaction, older).await?;
        let second = rendition_of(&mut transaction, newer).await?;
        if first != second {
            merge_renditions(&mut transaction, first.min(second), first.max(second)).await?;
        }
        transaction.commit().await?;
        Ok(())
    }

    /// Makes an older revision a comic of its own again. The progress stays with
    /// the file that was shown.
    ///
    /// # Errors
    ///
    /// When the file doesn't exist or the database fails. Nothing is saved then.
    pub async fn separate_file(&self, file: FileId, title: &str) -> Result<()> {
        let mut transaction = self.writer.begin().await?;
        let kind = sqlx::query_scalar!(
            "SELECT edition.kind FROM file
             JOIN rendition ON rendition.id = file.rendition_id
             JOIN edition ON edition.id = rendition.edition_id
             WHERE file.id = ?",
            file,
        )
        .fetch_one(&mut *transaction)
        .await?;
        let rendition = insert_cbz_work(&mut transaction, &kind, title).await?;
        sqlx::query!(
            "UPDATE file SET rendition_id = ?, replaced_by = NULL WHERE id = ?",
            rendition,
            file,
        )
        .execute(&mut *transaction)
        .await?;
        transaction.commit().await?;
        Ok(())
    }
}

async fn rendition_of(connection: &mut SqliteConnection, file: FileId) -> Result<RenditionId> {
    let rendition = sqlx::query_scalar!(
        r#"SELECT rendition_id AS "id: RenditionId" FROM file WHERE id = ?"#,
        file,
    )
    .fetch_one(connection)
    .await?;
    Ok(rendition)
}

/// Moves files, progress and history to one rendition (ADR-0008) and deletes the
/// other one.
async fn merge_renditions(
    connection: &mut SqliteConnection,
    target: RenditionId,
    source: RenditionId,
) -> Result<()> {
    sqlx::query!(
        "UPDATE file SET rendition_id = ? WHERE rendition_id = ?",
        target,
        source
    )
    .execute(&mut *connection)
    .await?;

    // Read in one is read in both, unless the other one was marked as not read later.
    sqlx::query!(
        "UPDATE progress SET
             completed = progress.completed
                 OR (other.completed AND other.updated_at > COALESCE(progress.unread_at, 0)),
             unread_at = max(COALESCE(progress.unread_at, other.unread_at),
                             COALESCE(other.unread_at, progress.unread_at))
         FROM progress AS other
         WHERE other.profile_id = progress.profile_id
           AND ((progress.rendition_id = ?1 AND other.rendition_id = ?2)
             OR (progress.rendition_id = ?2 AND other.rendition_id = ?1))",
        target,
        source,
    )
    .execute(&mut *connection)
    .await?;
    // Of two positions of one profile, the later one stays (ADR-0009).
    sqlx::query!(
        "DELETE FROM progress AS older
         WHERE rendition_id IN (?1, ?2) AND EXISTS (
             SELECT 1 FROM progress AS newer
             WHERE newer.profile_id = older.profile_id AND newer.rendition_id IN (?1, ?2)
               AND (newer.updated_at, newer.rendition_id = ?1)
                 > (older.updated_at, older.rendition_id = ?1))",
        target,
        source,
    )
    .execute(&mut *connection)
    .await?;

    // A profile can have one open reading of a rendition, so two become one.
    sqlx::query!(
        "UPDATE reading_run SET started_at = min(reading_run.started_at, source.started_at)
         FROM reading_run AS source
         WHERE reading_run.rendition_id = ?1
           AND reading_run.finished_at IS NULL AND reading_run.abandoned_at IS NULL
           AND source.rendition_id = ?2
           AND source.finished_at IS NULL AND source.abandoned_at IS NULL
           AND source.profile_id = reading_run.profile_id",
        target,
        source,
    )
    .execute(&mut *connection)
    .await?;
    sqlx::query!(
        "DELETE FROM reading_run
         WHERE rendition_id = ?2 AND finished_at IS NULL AND abandoned_at IS NULL
           AND profile_id IN (
             SELECT profile_id FROM reading_run
             WHERE rendition_id = ?1 AND finished_at IS NULL AND abandoned_at IS NULL)",
        target,
        source,
    )
    .execute(&mut *connection)
    .await?;
    sqlx::query!(
        "UPDATE progress SET rendition_id = ? WHERE rendition_id = ?",
        target,
        source,
    )
    .execute(&mut *connection)
    .await?;
    sqlx::query!(
        "UPDATE reading_run SET rendition_id = ? WHERE rendition_id = ?",
        target,
        source,
    )
    .execute(&mut *connection)
    .await?;
    sqlx::query!(
        "UPDATE reading_session SET rendition_id = ? WHERE rendition_id = ?",
        target,
        source,
    )
    .execute(&mut *connection)
    .await?;

    delete_unused(connection, source).await
}

/// Deletes a rendition without files, and its work when nothing else is in it. An
/// edition that a person corrected stays, hidden like any work without files.
async fn delete_unused(connection: &mut SqliteConnection, rendition: RenditionId) -> Result<()> {
    let parents = sqlx::query!(
        r#"DELETE FROM rendition WHERE id = ? RETURNING edition_id AS "edition!: EditionId""#,
        rendition,
    )
    .fetch_one(&mut *connection)
    .await?;
    let work = sqlx::query_scalar!(
        r#"DELETE FROM edition
           WHERE id = ?1 AND locked_fields = '[]'
             AND NOT EXISTS (SELECT 1 FROM rendition WHERE edition_id = ?1)
           RETURNING work_id AS "work!: WorkId""#,
        parents.edition,
    )
    .fetch_optional(&mut *connection)
    .await?;
    if let Some(work) = work {
        sqlx::query!(
            "DELETE FROM work
             WHERE id = ?1 AND NOT EXISTS (SELECT 1 FROM edition WHERE work_id = ?1)
               AND NOT EXISTS (SELECT 1 FROM series_work WHERE work_id = ?1 AND from_folder = 0)",
            work,
        )
        .execute(&mut *connection)
        .await?;
    }
    Ok(())
}
