// SPDX-License-Identifier: AGPL-3.0-only

use bayun_domain::{Coverage, Format, Kind};

use crate::{
    Database, EditionId, FileId, LibraryId, ProfileId, RenditionId, Result, SeriesId, SeriesLineId,
    WorkId,
};

/// A folder with the user's files, which the server only reads.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NewLibrary {
    /// The name shown to people.
    pub name: String,
    /// The folder. No two libraries share one.
    pub root_path: String,
    /// The kind of content when the format doesn't settle it.
    pub default_kind: Kind,
}

/// A number in a series or a publication line.
#[derive(Debug, Clone, PartialEq)]
pub struct SequenceNumber {
    /// The number as printed, for example "10.5" or "Special".
    pub text: String,
    /// The number to sort by, if it has one.
    pub sort: Option<f64>,
}

/// What is known about a book, volume, issue or episode.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WorkData {
    /// The title.
    pub title: String,
    /// The title to sort by, for example without "The".
    pub sort_title: String,
    /// When the work, not this edition, was first published.
    pub first_published: Option<String>,
}

/// A work with everything below it.
#[derive(Debug, Clone, PartialEq)]
pub struct Work {
    /// The identifier.
    pub id: WorkId,
    /// What is known about the work.
    pub data: WorkData,
    /// Its editions, in the order they were added.
    pub editions: Vec<Edition>,
}

/// The place of an edition in a publication line, for example Deluxe 1.
#[derive(Debug, Clone, PartialEq)]
pub struct LinePlace {
    /// The line.
    pub line: SeriesLineId,
    /// The number in the line, if known.
    pub number: Option<SequenceNumber>,
}

/// What is known about an edition. An empty field means unknown (ADR-0026).
#[derive(Debug, Clone, PartialEq)]
pub struct EditionData {
    /// What the content is.
    pub kind: Kind,
    /// The title, when it differs from the title of the work.
    pub title: Option<String>,
    /// The edition as the book states it, for example "2nd revised edition".
    pub statement: Option<String>,
    /// The number of the edition, for sorting and filtering.
    pub number: Option<u32>,
    /// The place in a publication line.
    pub line: Option<LinePlace>,
    /// The language.
    pub language: Option<String>,
    /// The publisher.
    pub publisher: Option<String>,
    /// When this edition was published. For a magazine, the date of the issue.
    pub published: Option<String>,
    /// The volumes or chapters it contains, when it collects several.
    pub coverage: Vec<Coverage>,
}

impl EditionData {
    /// An edition about which only the kind is known.
    #[must_use]
    pub const fn new(kind: Kind) -> Self {
        Self {
            kind,
            title: None,
            statement: None,
            number: None,
            line: None,
            language: None,
            publisher: None,
            published: None,
            coverage: Vec::new(),
        }
    }
}

/// An edition with its renditions.
#[derive(Debug, Clone, PartialEq)]
pub struct Edition {
    /// The identifier.
    pub id: EditionId,
    /// What is known about the edition.
    pub data: EditionData,
    /// The formats it is available in. Empty for an episode that wasn't downloaded.
    pub renditions: Vec<Rendition>,
}

/// An edition in one format, with one position space and its own progress.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Rendition {
    /// The identifier.
    pub id: RenditionId,
    /// How it is opened.
    pub format: Format,
    /// Its files in playing or reading order.
    pub files: Vec<File>,
}

/// One part of a rendition on disk.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct File {
    /// The library the file belongs to.
    pub library: LibraryId,
    /// The path inside the library.
    pub relative_path: String,
    /// The place among the files of the rendition, from 0.
    pub part_index: u32,
    /// The size in bytes.
    pub size: i64,
    /// The modification time in nanoseconds of Unix time.
    pub mtime_ns: i64,
}

impl Database {
    /// Adds a library.
    ///
    /// # Errors
    ///
    /// When another library uses the folder or the database fails.
    pub async fn add_library(&self, library: &NewLibrary) -> Result<LibraryId> {
        let kind = library.default_kind.as_str();
        let id = sqlx::query_scalar!(
            r#"INSERT INTO library (name, root_path, default_kind) VALUES (?, ?, ?)
               RETURNING id AS "id!: LibraryId""#,
            library.name,
            library.root_path,
            kind,
        )
        .fetch_one(&self.pool)
        .await?;
        Ok(id)
    }

    /// Forgets a library and its files. Renditions, progress and history stay (ADR-0008).
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn remove_library(&self, library: LibraryId) -> Result<()> {
        sqlx::query!("DELETE FROM library WHERE id = ?", library)
            .execute(&self.pool)
            .await?;
        Ok(())
    }

    /// Adds a series.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn add_series(&self, title: &str, sort_title: &str) -> Result<SeriesId> {
        let id = sqlx::query_scalar!(
            r#"INSERT INTO series (title, sort_title) VALUES (?, ?) RETURNING id AS "id!: SeriesId""#,
            title,
            sort_title,
        )
        .fetch_one(&self.pool)
        .await?;
        Ok(id)
    }

    /// Adds a publication line, such as Deluxe, to a series.
    ///
    /// # Errors
    ///
    /// When the series doesn't exist or the database fails.
    pub async fn add_series_line(&self, series: SeriesId, name: &str) -> Result<SeriesLineId> {
        let id = sqlx::query_scalar!(
            r#"INSERT INTO series_line (series_id, name) VALUES (?, ?)
               RETURNING id AS "id!: SeriesLineId""#,
            series,
            name,
        )
        .fetch_one(&self.pool)
        .await?;
        Ok(id)
    }

    /// Adds a work without editions.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn add_work(&self, work: &WorkData) -> Result<WorkId> {
        let id = sqlx::query_scalar!(
            r#"INSERT INTO work (title, sort_title, first_published) VALUES (?, ?, ?)
               RETURNING id AS "id!: WorkId""#,
            work.title,
            work.sort_title,
            work.first_published,
        )
        .fetch_one(&self.pool)
        .await?;
        Ok(id)
    }

    /// Puts a work in a series. A collected volume has no number there (ADR-0026).
    ///
    /// # Errors
    ///
    /// When the work is already in the series or the database fails.
    pub async fn add_work_to_series(
        &self,
        work: WorkId,
        series: SeriesId,
        number: Option<&SequenceNumber>,
    ) -> Result<()> {
        let text = number.map(|number| &number.text);
        let sort = number.and_then(|number| number.sort);
        sqlx::query!(
            "INSERT INTO series_work (series_id, work_id, number_text, number_sort)
             VALUES (?, ?, ?, ?)",
            series,
            work,
            text,
            sort,
        )
        .execute(&self.pool)
        .await?;
        Ok(())
    }

    /// The series a work belongs to, with its number in each.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn series_of_work(
        &self,
        work: WorkId,
    ) -> Result<Vec<(SeriesId, Option<SequenceNumber>)>> {
        let rows = sqlx::query!(
            r#"SELECT series_id AS "series_id: SeriesId", number_text, number_sort
               FROM series_work WHERE work_id = ? ORDER BY series_id"#,
            work,
        )
        .fetch_all(&self.pool)
        .await?;
        Ok(rows
            .into_iter()
            .map(|row| {
                (
                    row.series_id,
                    sequence_number(row.number_text, row.number_sort),
                )
            })
            .collect())
    }

    /// Adds an edition with its coverage to a work.
    ///
    /// # Errors
    ///
    /// When the work or line doesn't exist, two ranges of coverage start at the
    /// same number or the database fails. Nothing is saved then.
    pub async fn add_edition(&self, work: WorkId, edition: &EditionData) -> Result<EditionId> {
        let kind = edition.kind.as_str();
        let line = edition.line.as_ref();
        let line_id = line.map(|place| place.line);
        let line_number = line.and_then(|place| place.number.as_ref());
        let line_text = line_number.map(|number| &number.text);
        let line_sort = line_number.and_then(|number| number.sort);

        let mut transaction = self.pool.begin().await?;
        let id = sqlx::query_scalar!(
            r#"INSERT INTO edition (work_id, kind, title, statement, edition_number, line_id,
                                    line_number_text, line_number_sort, language, publisher, published)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
               RETURNING id AS "id!: EditionId""#,
            work,
            kind,
            edition.title,
            edition.statement,
            edition.number,
            line_id,
            line_text,
            line_sort,
            edition.language,
            edition.publisher,
            edition.published,
        )
        .fetch_one(&mut *transaction)
        .await?;
        for coverage in &edition.coverage {
            let (unit, from, to) = (coverage.unit().as_str(), coverage.from(), coverage.to());
            sqlx::query!(
                "INSERT INTO edition_coverage (edition_id, unit, from_sort, to_sort)
                 VALUES (?, ?, ?, ?)",
                id,
                unit,
                from,
                to,
            )
            .execute(&mut *transaction)
            .await?;
        }
        transaction.commit().await?;
        Ok(id)
    }

    /// Adds a format to an edition.
    ///
    /// # Errors
    ///
    /// When the edition doesn't exist or the database fails.
    pub async fn add_rendition(&self, edition: EditionId, format: Format) -> Result<RenditionId> {
        let format = format.as_str();
        let id = sqlx::query_scalar!(
            r#"INSERT INTO rendition (edition_id, format) VALUES (?, ?)
               RETURNING id AS "id!: RenditionId""#,
            edition,
            format,
        )
        .fetch_one(&self.pool)
        .await?;
        Ok(id)
    }

    /// Deletes a rendition that nobody has read.
    ///
    /// # Errors
    ///
    /// When the rendition has progress or history (ADR-0008) or the database fails.
    pub async fn delete_rendition(&self, rendition: RenditionId) -> Result<()> {
        sqlx::query!("DELETE FROM rendition WHERE id = ?", rendition)
            .execute(&self.pool)
            .await?;
        Ok(())
    }

    /// Adds a file to a rendition.
    ///
    /// # Errors
    ///
    /// When the library already has a file with this path or the database fails.
    pub async fn add_file(&self, rendition: RenditionId, file: &File) -> Result<FileId> {
        let id = sqlx::query_scalar!(
            r#"INSERT INTO file (rendition_id, library_id, relative_path, part_index, size, mtime_ns)
               VALUES (?, ?, ?, ?, ?, ?)
               RETURNING id AS "id!: FileId""#,
            rendition,
            file.library,
            file.relative_path,
            file.part_index,
            file.size,
            file.mtime_ns,
        )
        .fetch_one(&self.pool)
        .await?;
        Ok(id)
    }

    /// A work with all its editions, renditions and files, whoever may see them.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn work(&self, id: WorkId) -> Result<Option<Work>> {
        let data = sqlx::query_as!(
            WorkData,
            "SELECT title, sort_title, first_published FROM work WHERE id = ?",
            id,
        )
        .fetch_optional(&self.pool)
        .await?;
        let Some(data) = data else {
            return Ok(None);
        };
        let editions = self.editions(id).await?;
        Ok(Some(Work { id, data, editions }))
    }

    /// The renditions of a work that a profile may open (ADR-0033). One whose
    /// files are all missing is left out (ADR-0007).
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn renditions_visible_to(
        &self,
        profile: ProfileId,
        work: WorkId,
    ) -> Result<Vec<RenditionId>> {
        // The profile's scope never exceeds the account's, so both must have the library.
        let ids = sqlx::query_scalar!(
            r#"SELECT DISTINCT rendition.id AS "id: RenditionId"
               FROM rendition
               JOIN edition ON edition.id = rendition.edition_id
               JOIN file ON file.rendition_id = rendition.id
               JOIN profile_library ON profile_library.library_id = file.library_id
               JOIN profile ON profile.id = profile_library.profile_id
               JOIN user_library ON user_library.user_id = profile.user_id
                                AND user_library.library_id = file.library_id
               WHERE profile.id = ? AND edition.work_id = ? AND file.missing_since IS NULL
               ORDER BY rendition.id"#,
            profile,
            work,
        )
        .fetch_all(&self.pool)
        .await?;
        Ok(ids)
    }

    async fn editions(&self, work: WorkId) -> Result<Vec<Edition>> {
        let rows = sqlx::query!(
            r#"SELECT id AS "id: EditionId", kind, title, statement,
                      edition_number AS "number: u32", line_id AS "line_id: SeriesLineId",
                      line_number_text, line_number_sort, language, publisher, published
               FROM edition WHERE work_id = ? ORDER BY id"#,
            work,
        )
        .fetch_all(&self.pool)
        .await?;

        let mut editions = Vec::with_capacity(rows.len());
        for row in rows {
            let number = sequence_number(row.line_number_text, row.line_number_sort);
            editions.push(Edition {
                id: row.id,
                data: EditionData {
                    kind: row.kind.parse()?,
                    title: row.title,
                    statement: row.statement,
                    number: row.number,
                    line: row.line_id.map(|line| LinePlace { line, number }),
                    language: row.language,
                    publisher: row.publisher,
                    published: row.published,
                    coverage: self.coverage(row.id).await?,
                },
                renditions: self.renditions(row.id).await?,
            });
        }
        Ok(editions)
    }

    async fn coverage(&self, edition: EditionId) -> Result<Vec<Coverage>> {
        let rows = sqlx::query!(
            "SELECT unit, from_sort, to_sort FROM edition_coverage
             WHERE edition_id = ? ORDER BY unit, from_sort",
            edition,
        )
        .fetch_all(&self.pool)
        .await?;
        rows.into_iter()
            .map(|row| {
                Ok(Coverage::new(
                    row.unit.parse()?,
                    row.from_sort,
                    row.to_sort,
                )?)
            })
            .collect()
    }

    async fn renditions(&self, edition: EditionId) -> Result<Vec<Rendition>> {
        let rows = sqlx::query!(
            r#"SELECT id AS "id: RenditionId", format
               FROM rendition WHERE edition_id = ? ORDER BY id"#,
            edition,
        )
        .fetch_all(&self.pool)
        .await?;

        let mut renditions = Vec::with_capacity(rows.len());
        for row in rows {
            renditions.push(Rendition {
                id: row.id,
                format: row.format.parse()?,
                files: self.files(row.id).await?,
            });
        }
        Ok(renditions)
    }

    async fn files(&self, rendition: RenditionId) -> Result<Vec<File>> {
        let files = sqlx::query_as!(
            File,
            r#"SELECT library_id AS "library: LibraryId", relative_path,
                      part_index AS "part_index: u32", size, mtime_ns
               FROM file WHERE rendition_id = ? ORDER BY part_index, id"#,
            rendition,
        )
        .fetch_all(&self.pool)
        .await?;
        Ok(files)
    }
}

fn sequence_number(text: Option<String>, sort: Option<f64>) -> Option<SequenceNumber> {
    text.map(|text| SequenceNumber { text, sort })
}
