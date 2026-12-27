// SPDX-License-Identifier: AGPL-3.0-only

use bayun_domain::{Coverage, Kind, SequenceNumber};
use sqlx::SqliteConnection;

use crate::{Database, EditionId, Error, LibraryId, Result, SeriesId, SeriesLineId};

/// What is known about an edition, as people see it. An empty field means unknown
/// (ADR-0026).
#[derive(Debug, Clone, PartialEq)]
pub struct EditionDetails {
    /// The identifier.
    pub id: EditionId,
    /// What it is.
    pub kind: Kind,
    /// The title, when it differs from the title of the work.
    pub title: Option<String>,
    /// The edition as the book states it.
    pub statement: Option<String>,
    /// The number of the edition.
    pub number: Option<u32>,
    /// The place in a publication line, such as Deluxe 1.
    pub line: Option<PlaceInLine>,
    /// The language.
    pub language: Option<String>,
    /// The publisher.
    pub publisher: Option<String>,
    /// When it was published.
    pub published: Option<String>,
    /// The volumes or chapters it contains.
    pub coverage: Vec<Coverage>,
}

/// A place in a publication line that is known by its name.
#[derive(Debug, Clone, PartialEq)]
pub struct PlaceInLine {
    /// The series of the line.
    pub series: SeriesId,
    /// The name of the line.
    pub name: String,
    /// The number in the line, if known.
    pub number: Option<SequenceNumber>,
}

/// What a person corrects in an edition. The rest stays as it was, and an inner nothing
/// clears the field.
#[derive(Debug, Clone, Default)]
pub struct EditionChange {
    /// The title, when it differs from the title of the work.
    pub title: Option<Option<String>>,
    /// The edition as the book states it.
    pub statement: Option<Option<String>>,
    /// The number of the edition.
    pub number: Option<Option<u32>>,
    /// The place in a publication line. A line that doesn't exist yet is added.
    pub line: Option<Option<PlaceInLine>>,
    /// The language.
    pub language: Option<Option<String>>,
    /// The publisher.
    pub publisher: Option<Option<String>>,
    /// When it was published.
    pub published: Option<Option<String>>,
    /// The volumes or chapters it contains.
    pub coverage: Option<Vec<Coverage>>,
}

impl EditionChange {
    /// The names of the changed columns, for `locked_fields`.
    fn fields(&self) -> Vec<&'static str> {
        [
            ("title", self.title.is_some()),
            ("statement", self.statement.is_some()),
            ("edition_number", self.number.is_some()),
            ("line", self.line.is_some()),
            ("language", self.language.is_some()),
            ("publisher", self.publisher.is_some()),
            ("published", self.published.is_some()),
            ("coverage", self.coverage.is_some()),
        ]
        .into_iter()
        .filter_map(|(name, is_changed)| is_changed.then_some(name))
        .collect()
    }
}

impl Database {
    /// What is known about an edition, if it exists.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn edition(&self, id: EditionId) -> Result<Option<EditionDetails>> {
        let row = sqlx::query!(
            r#"SELECT edition.kind, edition.title, edition.statement,
                      edition.edition_number AS "number: u32", edition.line_number_text,
                      edition.line_number_sort, edition.language, edition.publisher,
                      edition.published, line.series_id AS "series?: SeriesId",
                      line.name AS "line_name?"
               FROM edition LEFT JOIN series_line AS line ON line.id = edition.line_id
               WHERE edition.id = ?"#,
            id,
        )
        .fetch_optional(&self.reader)
        .await?;
        let Some(row) = row else {
            return Ok(None);
        };
        let number = crate::catalogue::sequence_number(row.line_number_text, row.line_number_sort);
        let line = row.series.zip(row.line_name);
        Ok(Some(EditionDetails {
            id,
            kind: row.kind.parse()?,
            title: row.title,
            statement: row.statement,
            number: row.number,
            line: line.map(|(series, name)| PlaceInLine {
                series,
                name,
                number,
            }),
            language: row.language,
            publisher: row.publisher,
            published: row.published,
            coverage: self.coverage(id).await?,
        }))
    }

    /// Saves a correction made by a person. Its fields are locked, also the cleared ones,
    /// so a scan won't overwrite them (ADR-0026).
    ///
    /// An edition that contains volumes is a collected one, so its work has no number in
    /// the series. The number comes back with a scan. The result has the libraries that
    /// need one for that, or nothing when there is no such edition.
    ///
    /// # Errors
    ///
    /// When the work isn't in the series of the line, two ranges of coverage start at the
    /// same number or the database fails. Nothing is saved then.
    pub async fn correct_edition(
        &self,
        id: EditionId,
        change: &EditionChange,
    ) -> Result<Option<Vec<LibraryId>>> {
        let mut transaction = self.writer.begin().await?;
        let before = sqlx::query!(
            r#"SELECT line_id AS "line: SeriesLineId", line_number_text, line_number_sort,
                      EXISTS (SELECT 1 FROM edition_coverage
                              WHERE edition_id = edition.id AND unit = 'volume')
                          AS "is_collected!: bool"
               FROM edition WHERE id = ?"#,
            id,
        )
        .fetch_optional(&mut *transaction)
        .await?;
        let Some(before) = before else {
            return Ok(None);
        };
        let (line, line_text, line_sort) = match &change.line {
            None => (
                before.line,
                before.line_number_text,
                before.line_number_sort,
            ),
            Some(None) => (None, None, None),
            Some(Some(place)) => {
                let line = find_or_add_line(&mut transaction, id, place).await?;
                let number = place.number.as_ref();
                let text = number.map(|number| number.text.clone());
                (Some(line), text, number.and_then(|number| number.sort))
            }
        };
        let fields = serde_json::to_string(&change.fields())?;
        let sets = |field: &Option<Option<String>>| (field.is_some(), field.clone().flatten());
        let (sets_title, title) = sets(&change.title);
        let (sets_statement, statement) = sets(&change.statement);
        let (sets_number, number) = (change.number.is_some(), change.number.flatten());
        let (sets_language, language) = sets(&change.language);
        let (sets_publisher, publisher) = sets(&change.publisher);
        let (sets_date, date) = sets(&change.published);
        sqlx::query!(
            "UPDATE edition SET
                 title = CASE WHEN ? THEN ? ELSE title END,
                 statement = CASE WHEN ? THEN ? ELSE statement END,
                 edition_number = CASE WHEN ? THEN ? ELSE edition_number END,
                 language = CASE WHEN ? THEN ? ELSE language END,
                 publisher = CASE WHEN ? THEN ? ELSE publisher END,
                 published = CASE WHEN ? THEN ? ELSE published END,
                 line_id = ?, line_number_text = ?, line_number_sort = ?,
                 locked_fields = (SELECT json_group_array(value) FROM (
                     SELECT value FROM json_each(edition.locked_fields)
                     UNION SELECT value FROM json_each(?)))
             WHERE id = ?",
            sets_title,
            title,
            sets_statement,
            statement,
            sets_number,
            number,
            sets_language,
            language,
            sets_publisher,
            publisher,
            sets_date,
            date,
            line,
            line_text,
            line_sort,
            fields,
            id,
        )
        .execute(&mut *transaction)
        .await?;
        if before.line != line {
            sqlx::query!(
                "DELETE FROM series_line
                 WHERE id = ?1 AND NOT EXISTS (SELECT 1 FROM edition WHERE line_id = ?1)",
                before.line,
            )
            .execute(&mut *transaction)
            .await?;
        }
        if let Some(coverage) = &change.coverage {
            sqlx::query!("DELETE FROM edition_coverage WHERE edition_id = ?", id)
                .execute(&mut *transaction)
                .await?;
            insert_coverage(&mut transaction, id, coverage).await?;
        }
        let to_scan = settle_number(&mut transaction, id, before.is_collected).await?;
        transaction.commit().await?;
        Ok(Some(to_scan))
    }
}

/// Takes the number in the series away from a collected volume. Returns the libraries
/// whose scan gives it back to one that isn't collected any more.
async fn settle_number(
    connection: &mut SqliteConnection,
    edition: EditionId,
    was_collected: bool,
) -> Result<Vec<LibraryId>> {
    let is_collected = sqlx::query_scalar!(
        r#"SELECT EXISTS (SELECT 1 FROM edition_coverage WHERE edition_id = ? AND unit = 'volume')
               AS "is_collected!: bool""#,
        edition,
    )
    .fetch_one(&mut *connection)
    .await?;
    if is_collected {
        sqlx::query!(
            "UPDATE series_work SET number_text = NULL, number_sort = NULL, number_unit = NULL
             WHERE from_folder = 1 AND work_id = (SELECT work_id FROM edition WHERE id = ?)",
            edition,
        )
        .execute(&mut *connection)
        .await?;
    }
    if is_collected || !was_collected {
        return Ok(Vec::new());
    }
    let libraries = sqlx::query_scalar!(
        r#"SELECT DISTINCT file.library_id AS "id: LibraryId"
           FROM file JOIN rendition ON rendition.id = file.rendition_id
           WHERE rendition.edition_id = ? AND file.missing_since IS NULL"#,
        edition,
    )
    .fetch_all(connection)
    .await?;
    Ok(libraries)
}

/// The line with this name in a series to which the work of the edition belongs.
async fn find_or_add_line(
    connection: &mut SqliteConnection,
    edition: EditionId,
    place: &PlaceInLine,
) -> Result<SeriesLineId> {
    let is_in_series = sqlx::query_scalar!(
        r#"SELECT EXISTS (
               SELECT 1 FROM series_work JOIN edition ON edition.work_id = series_work.work_id
               WHERE edition.id = ? AND series_work.series_id = ?) AS "is_in_series!: bool""#,
        edition,
        place.series,
    )
    .fetch_one(&mut *connection)
    .await?;
    if !is_in_series {
        return Err(Error::NotInSeries);
    }
    let line = sqlx::query_scalar!(
        r#"SELECT id AS "id!: SeriesLineId" FROM series_line
           WHERE series_id = ? AND name = ? ORDER BY id LIMIT 1"#,
        place.series,
        place.name,
    )
    .fetch_optional(&mut *connection)
    .await?;
    if let Some(line) = line {
        return Ok(line);
    }
    let line = sqlx::query_scalar!(
        r#"INSERT INTO series_line (series_id, name) VALUES (?, ?)
           RETURNING id AS "id!: SeriesLineId""#,
        place.series,
        place.name,
    )
    .fetch_one(connection)
    .await?;
    Ok(line)
}

pub(crate) async fn insert_coverage(
    connection: &mut SqliteConnection,
    edition: EditionId,
    coverage: &[Coverage],
) -> Result<()> {
    for coverage in coverage {
        let (unit, from, to) = (coverage.unit().as_str(), coverage.from(), coverage.to());
        sqlx::query!(
            "INSERT INTO edition_coverage (edition_id, unit, from_sort, to_sort)
             VALUES (?, ?, ?, ?)",
            edition,
            unit,
            from,
            to,
        )
        .execute(&mut *connection)
        .await?;
    }
    Ok(())
}
