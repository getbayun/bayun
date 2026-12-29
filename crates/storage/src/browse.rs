// SPDX-License-Identifier: AGPL-3.0-only

//! The catalogue as a profile sees it: only what has a file in one of its libraries
//! (ADR-0033).
//!
//! The `+` before `file.library_id` keeps SQLite from using its index. Otherwise it goes
//! through every file of the library for each series or work, which takes minutes when
//! there are 60,000 files.

use std::{
    cmp::Reverse,
    collections::{HashMap, HashSet},
};

use bayun_domain::{CoverageUnit, Format, Fraction, Kind, Position, search_key};
use serde::Serialize;

use crate::{
    CoverAddress, Database, EditionDetails, EditionId, Error, FileId, LibraryId, ProfileId,
    RenditionId, Result, SeriesId, TitleId, UnixMillis, WorkId, when_taken,
};

/// The source of titles that an administrator added.
const MANUAL: &str = "manual";

/// Which series or works to list.
#[derive(Debug, Clone, Default)]
pub struct CatalogueFilter {
    /// Only with this text in a title (ADR-0076).
    pub text: Option<String>,
    /// Only with a file in this library.
    pub library: Option<LibraryId>,
    /// Only works with an edition of this kind. Series ignore it.
    pub kind: Option<Kind>,
    /// Only works that aren't in any series. Series ignore it.
    pub without_series: bool,
}

impl CatalogueFilter {
    /// The text as titles are compared. Nothing when it is empty.
    pub(crate) fn search_text(&self) -> Option<String> {
        let text = self.text.as_deref().map(search_key);
        text.filter(|text| !text.is_empty())
    }
}

/// A series with what it holds for a profile.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SeriesSummary {
    /// The identifier.
    pub id: SeriesId,
    /// The main title.
    pub title: String,
    /// The title to sort by.
    pub sort_title: String,
    /// How many works it has.
    pub works: u32,
    /// How many of them are volumes.
    pub volumes: u32,
    /// How many of them are chapters.
    pub chapters: u32,
    /// How many of the works the profile has read.
    pub read: u32,
    /// The year of its oldest edition.
    pub first_year: Option<u32>,
    /// The year of its newest edition.
    pub last_year: Option<u32>,
    /// The thumbnail of the first work that can have one. Nothing until it is made.
    pub cover: Option<CoverAddress>,
}

/// A title of a series next to the main one.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SeriesTitle {
    /// The identifier.
    pub id: TitleId,
    /// The title.
    pub title: String,
    /// The language as a BCP 47 tag, if known.
    pub language: Option<String>,
    /// Who added it: `manual` or the name of a service.
    pub source: String,
}

/// A work with the first of its files that a profile may open.
#[derive(Debug, Clone, PartialEq)]
pub struct WorkSummary {
    /// The identifier.
    pub id: WorkId,
    /// The title.
    pub title: String,
    /// The place in the order of the list.
    pub order: WorkOrder,
    /// The number in the listed series.
    pub number: Option<String>,
    /// What the number counts.
    pub unit: Option<CoverageUnit>,
    /// What the edition is.
    pub kind: Kind,
    /// The language of the edition.
    pub language: Option<String>,
    /// When the edition was published.
    pub published: Option<String>,
    /// How many pages the file has.
    pub pages: u32,
    /// The thumbnail of the file, if there is one.
    pub cover: Option<CoverAddress>,
    /// Where the profile is in it. Nothing when it wasn't opened or is marked as not read.
    pub progress: Option<WorkProgress>,
}

/// Where a profile is in a work, in the rendition that it used last (ADR-0086).
#[derive(Debug, Clone, PartialEq)]
pub struct WorkProgress {
    /// The rendition.
    pub rendition: RenditionId,
    /// The place in it.
    pub position: Position,
    /// The share of the whole rendition.
    pub fraction: Fraction,
    /// How many pages the rendition has.
    pub pages: u32,
    /// Whether any rendition of the work is read.
    pub is_read: bool,
    /// When the place changed.
    pub updated_at: UnixMillis,
}

/// A work to go on with (ADR-0086).
#[derive(Debug, Clone, PartialEq)]
pub struct WorkToContinue {
    /// The work: a started one, or the next one after a work that is read.
    pub work: WorkSummary,
    /// Its series and the main title of that.
    pub series: Option<(SeriesId, String)>,
    /// Where it stands in the list.
    pub order: ContinueOrder,
}

/// What the works to go on with are sorted by: when the profile last read the series, the
/// latest first, then the series. A work without one has its own identifier below zero.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct ContinueOrder(pub Reverse<UnixMillis>, pub i64);

/// The rendition that a profile opened last in a series, or in a work without one.
#[derive(Serialize)]
struct LastOpened {
    time: i64,
    place: i64,
    series: Option<i64>,
    work: i64,
    rendition: Option<i64>,
    /// Someone is at its end now, whatever its progress says.
    is_finished: bool,
}

/// What works are sorted by. In a series, volumes come first, then chapters with numbers
/// of an unknown unit, then works without a number (ADR-0067).
#[derive(Debug, Clone, PartialEq)]
pub struct WorkOrder {
    /// The group in a series. Outside a series all works are in one.
    pub rank: i64,
    /// The number in a series.
    pub number: f64,
    /// The title or the file name to sort by.
    pub name: String,
    /// Tells works with the same name apart.
    pub id: WorkId,
}

impl WorkOrder {
    /// Before every work.
    const START: Self = Self {
        rank: -1,
        number: 0.0,
        name: String::new(),
        id: WorkId(0),
    };
}

/// A work with everything in it that a profile may open.
#[derive(Debug, Clone, PartialEq)]
pub struct WorkDetails {
    /// The identifier.
    pub id: WorkId,
    /// The title.
    pub title: String,
    /// When the work, not an edition, was first published.
    pub first_published: Option<String>,
    /// The series it belongs to.
    pub series: Vec<WorkInSeries>,
    /// Its editions, in the order they were added.
    pub editions: Vec<VisibleEdition>,
}

/// The place of a work in a series.
#[derive(Debug, Clone, PartialEq)]
pub struct WorkInSeries {
    /// The series.
    pub series: SeriesId,
    /// Its main title.
    pub title: String,
    /// The number, if it is known.
    pub number: Option<String>,
    /// What the number counts.
    pub unit: Option<CoverageUnit>,
    /// The next work of the series that the profile hasn't read, with its number there
    /// (ADR-0086).
    pub next: Option<WorkSummary>,
}

/// Where the image of a page is.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PagePlace {
    /// The folder of the library.
    pub root_path: String,
    /// The path of the archive in that folder.
    pub relative_path: String,
    /// Recognises the archive that `entry` is about (ADR-0069). Nothing when the last
    /// scan couldn't open the file.
    pub fingerprint: Option<String>,
    /// The place in the archive's list of files.
    pub entry: u32,
    /// The path inside the archive.
    pub name: String,
}

/// An edition with the formats that a profile may open.
#[derive(Debug, Clone, PartialEq)]
pub struct VisibleEdition {
    /// What is known about it.
    pub details: EditionDetails,
    /// The formats.
    pub renditions: Vec<VisibleRendition>,
}

/// An edition in one format.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VisibleRendition {
    /// The identifier.
    pub id: RenditionId,
    /// How it is opened.
    pub format: Format,
    /// How many pages it has.
    pub pages: u32,
    /// The thumbnail, if there is one.
    pub cover: Option<CoverAddress>,
}

/// An edition in one format, with what is needed to open it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RenditionDetails {
    /// The file that is opened.
    pub file: FileId,
    /// What it is.
    pub kind: Kind,
    /// How it is opened.
    pub format: Format,
    /// Whether it is read from right to left.
    pub right_to_left: bool,
    /// The thumbnail, if there is one.
    pub cover: Option<CoverAddress>,
    /// The width and height of every page in reading order, if they are known.
    pub pages: Vec<Option<(u32, u32)>>,
    /// Whether the server tried to read the dimensions of all pages.
    pub are_pages_measured: bool,
}

/// The columns of [`WorkSummary`] as the database keeps them.
struct WorkRow {
    id: WorkId,
    title: String,
    rank: i64,
    number_sort: f64,
    name: String,
    number: Option<String>,
    unit: Option<String>,
    kind: String,
    language: Option<String>,
    published: Option<String>,
    pages: u32,
    rendition: RenditionId,
    cover: Option<String>,
}

impl TryFrom<WorkRow> for WorkSummary {
    type Error = Error;

    fn try_from(row: WorkRow) -> Result<Self> {
        Ok(Self {
            id: row.id,
            title: row.title,
            order: WorkOrder {
                rank: row.rank,
                number: row.number_sort,
                name: row.name,
                id: row.id,
            },
            number: row.number,
            unit: row.unit.map(|unit| unit.parse()).transpose()?,
            kind: row.kind.parse()?,
            language: row.language,
            published: row.published,
            pages: row.pages,
            cover: CoverAddress::new(Some(row.rendition), row.cover),
            progress: None,
        })
    }
}

impl Database {
    /// At most `limit` series that a profile can read, by title, starting after the title
    /// to sort by and the identifier in `after`.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn series_visible_to(
        &self,
        profile: ProfileId,
        filter: &CatalogueFilter,
        after: Option<(&str, SeriesId)>,
        limit: u32,
    ) -> Result<Vec<SeriesSummary>> {
        self.find_series(profile, None, filter, after, limit).await
    }

    /// A series with its other titles, when a profile can read it.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn one_series_visible_to(
        &self,
        profile: ProfileId,
        id: SeriesId,
    ) -> Result<Option<(SeriesSummary, Vec<SeriesTitle>)>> {
        let everything = CatalogueFilter::default();
        let found = self.find_series(profile, Some(id), &everything, None, 1);
        let Some(series) = found.await?.pop() else {
            return Ok(None);
        };
        let titles = sqlx::query_as!(
            SeriesTitle,
            r#"SELECT id AS "id: TitleId", title, language, source
               FROM series_title WHERE series_id = ? ORDER BY id"#,
            id,
        )
        .fetch_all(&self.reader)
        .await?;
        Ok(Some((series, titles)))
    }

    async fn find_series(
        &self,
        profile: ProfileId,
        only: Option<SeriesId>,
        filter: &CatalogueFilter,
        after: Option<(&str, SeriesId)>,
        limit: u32,
    ) -> Result<Vec<SeriesSummary>> {
        let text = filter.search_text();
        let (after_title, after_id) = after.unwrap_or(("", SeriesId(0)));
        // `counted` comes first, or the cover would be looked for once for each file.
        // The cover follows the order of `works_visible_to`, but not the filter, so that a
        // series looks the same in every list.
        let rows = sqlx::query!(
            r#"WITH listed AS (
                   SELECT id, title, sort_title FROM series
                   WHERE (sort_title, id) > (?1, ?2) AND (?3 IS NULL OR id = ?3)
                     AND (?4 IS NULL OR instr(search_title, ?4) > 0 OR EXISTS (
                         SELECT 1 FROM series_title
                         WHERE series_id = series.id AND instr(series_title.search_title, ?4) > 0))
                     AND EXISTS (
                         SELECT 1 FROM series_work
                         JOIN edition ON edition.work_id = series_work.work_id
                         JOIN rendition ON rendition.edition_id = edition.id
                         JOIN file ON file.rendition_id = rendition.id
                         WHERE series_work.series_id = series.id AND file.missing_since IS NULL
                           AND (?5 IS NULL OR file.library_id = ?5)
                           AND +file.library_id IN (
                               SELECT library_id FROM visible_library WHERE profile_id = ?6))
                   ORDER BY sort_title, id LIMIT ?7),
               dated AS (
                   SELECT id, substr(published, 1, 4) AS year FROM edition
                   WHERE published GLOB '[0-9][0-9][0-9][0-9]*'),
               counted AS MATERIALIZED (
                   SELECT listed.id, listed.title, listed.sort_title,
                          count(DISTINCT series_work.work_id) AS works,
                          count(DISTINCT CASE WHEN number_unit = 'volume'
                                              THEN series_work.work_id END) AS volumes,
                          count(DISTINCT CASE WHEN number_unit = 'chapter'
                                              THEN series_work.work_id END) AS chapters,
                          count(DISTINCT CASE WHEN progress.completed
                                              THEN series_work.work_id END) AS read,
                          min(dated.year) AS first_year, max(dated.year) AS last_year
                   FROM listed
                   JOIN series_work ON series_work.series_id = listed.id
                   JOIN edition ON edition.work_id = series_work.work_id
                   LEFT JOIN dated ON dated.id = edition.id
                   JOIN rendition ON rendition.edition_id = edition.id
                   JOIN file ON file.rendition_id = rendition.id
                   LEFT JOIN progress ON progress.rendition_id = rendition.id
                                     AND progress.profile_id = ?6
                   WHERE file.missing_since IS NULL AND (?5 IS NULL OR file.library_id = ?5)
                     AND +file.library_id IN (
                         SELECT library_id FROM visible_library WHERE profile_id = ?6)
                   GROUP BY listed.id)
               SELECT counted.id AS "id!: SeriesId", counted.title AS "title!",
                      counted.sort_title AS "sort_title!", works AS "works!: u32",
                      volumes AS "volumes!: u32", chapters AS "chapters!: u32",
                      read AS "read!: u32", CAST(first_year AS INTEGER) AS "first_year?: u32",
                      CAST(last_year AS INTEGER) AS "last_year?: u32",
                      shown.rendition_id AS "cover_rendition?: RenditionId",
                      cover.version AS "cover?"
               FROM counted
               LEFT JOIN file AS shown ON shown.id = (
                   SELECT file.id FROM series_work
                   JOIN edition ON edition.work_id = series_work.work_id
                   JOIN rendition ON rendition.edition_id = edition.id
                   JOIN file ON file.rendition_id = rendition.id
                   LEFT JOIN cover ON cover.file_id = file.id
                                  AND cover.fingerprint = file.fingerprint
                   WHERE series_work.series_id = counted.id AND file.missing_since IS NULL
                     AND file.state = 'ok' AND file.fingerprint IS NOT NULL
                     AND cover.problem IS NULL
                     AND +file.library_id IN (
                         SELECT library_id FROM visible_library WHERE profile_id = ?6)
                   ORDER BY CASE WHEN number_text IS NULL THEN 4
                                 ELSE (number_unit IS NOT 'volume') * 2 + (number_sort IS NULL)
                            END,
                            COALESCE(number_sort, 0.0), sort_name, series_work.work_id,
                            rendition.id, file.replaced_by IS NOT NULL, file.id LIMIT 1)
               LEFT JOIN cover ON cover.file_id = shown.id
                              AND cover.fingerprint = shown.fingerprint
               ORDER BY counted.sort_title, counted.id"#,
            after_title,
            after_id,
            only,
            text,
            filter.library,
            profile,
            limit,
        )
        .fetch_all(&self.reader)
        .await?;
        let series = rows.into_iter().map(|row| SeriesSummary {
            id: row.id,
            title: row.title,
            sort_title: row.sort_title,
            works: row.works,
            volumes: row.volumes,
            chapters: row.chapters,
            read: row.read,
            first_year: row.first_year,
            last_year: row.last_year,
            cover: CoverAddress::new(row.cover_rendition, row.cover),
        });
        Ok(series.collect())
    }

    /// Adds a title to a series by hand. Returns nothing when there is no such series.
    ///
    /// # Errors
    ///
    /// When the series already has this title or the database fails.
    pub async fn add_series_title(
        &self,
        series: SeriesId,
        title: &str,
        language: Option<&str>,
    ) -> Result<Option<SeriesTitle>> {
        let mut transaction = self.writer.begin().await?;
        let main = sqlx::query_scalar!("SELECT title FROM series WHERE id = ?", series)
            .fetch_optional(&mut *transaction)
            .await?;
        match main {
            None => return Ok(None),
            Some(main) if main == title => return Err(Error::SeriesTitleTaken),
            Some(_) => {}
        }
        let key = search_key(title);
        let added = sqlx::query_as!(
            SeriesTitle,
            r#"INSERT INTO series_title (series_id, title, search_title, language, source)
               VALUES (?, ?, ?, ?, ?)
               RETURNING id AS "id!: TitleId", title, language, source"#,
            series,
            title,
            key,
            language,
            MANUAL,
        )
        .fetch_one(&mut *transaction)
        .await
        .map_err(|error| when_taken(error, Error::SeriesTitleTaken))?;
        transaction.commit().await?;
        Ok(Some(added))
    }

    /// Deletes a title of a series, but never the main one, and returns whether it existed.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn delete_series_title(&self, title: TitleId) -> Result<bool> {
        let result = sqlx::query!("DELETE FROM series_title WHERE id = ?", title)
            .execute(&self.writer)
            .await?;
        Ok(result.rows_affected() > 0)
    }

    /// At most `limit` works that a profile can read, starting after the place in `after`.
    /// Works of one series are in the order of reading, others by title.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn works_visible_to(
        &self,
        profile: ProfileId,
        series: Option<SeriesId>,
        filter: &CatalogueFilter,
        after: Option<&WorkOrder>,
        limit: u32,
    ) -> Result<Vec<WorkSummary>> {
        let text = filter.search_text();
        let kind = filter.kind.map(Kind::as_str);
        let start = WorkOrder::START;
        let after = after.unwrap_or(&start);
        // Both choose one file of a work: the oldest rendition, and in it the newest
        // revision that isn't missing.
        let rows = if let Some(series) = series {
            sqlx::query_as!(
                WorkRow,
                r#"WITH ordered AS (
                       SELECT work_id, number_text, number_unit, sort_name,
                              CASE WHEN number_text IS NULL THEN 4
                                   ELSE (number_unit IS NOT 'volume') * 2 + (number_sort IS NULL)
                              END AS rank,
                              COALESCE(number_sort, 0.0) AS number_sort
                       FROM series_work WHERE series_id = ?1)
                   SELECT work.id AS "id!: WorkId", work.title AS "title!", rank AS "rank!: i64",
                          number_sort AS "number_sort!: f64", sort_name AS "name!",
                          number_text AS number, number_unit AS unit,
                          edition.kind, edition.language, edition.published,
                          (SELECT count(*) FROM page WHERE file_id = shown.id) AS "pages!: u32",
                          rendition.id AS "rendition!: RenditionId", cover.version AS "cover?"
                   FROM ordered
                   JOIN work ON work.id = ordered.work_id
                   JOIN file AS shown ON shown.id = (
                       SELECT file.id FROM edition
                       JOIN rendition ON rendition.edition_id = edition.id
                       JOIN file ON file.rendition_id = rendition.id
                       WHERE edition.work_id = work.id AND file.missing_since IS NULL
                         AND (?2 IS NULL OR edition.kind = ?2)
                         AND (?3 IS NULL OR file.library_id = ?3)
                         AND +file.library_id IN (
                             SELECT library_id FROM visible_library WHERE profile_id = ?4)
                       ORDER BY rendition.id, file.replaced_by IS NOT NULL, file.id LIMIT 1)
                   JOIN rendition ON rendition.id = shown.rendition_id
                   JOIN edition ON edition.id = rendition.edition_id
                   LEFT JOIN cover ON cover.file_id = shown.id
                                  AND cover.fingerprint = shown.fingerprint
                   WHERE (rank, number_sort, sort_name, work.id) > (?5, ?6, ?7, ?8)
                     AND (?9 IS NULL OR instr(work.search_title, ?9) > 0)
                   ORDER BY rank, number_sort, sort_name, work.id LIMIT ?10"#,
                series,
                kind,
                filter.library,
                profile,
                after.rank,
                after.number,
                after.name,
                after.id,
                text,
                limit,
            )
            .fetch_all(&self.reader)
            .await?
        } else {
            // CROSS JOIN makes SQLite go through works in the order of the list, so it
            // can stop at the limit.
            sqlx::query_as!(
                WorkRow,
                r#"SELECT work.id AS "id!: WorkId", work.title AS "title!", 0 AS "rank!: i64",
                          0.0 AS "number_sort!: f64", work.sort_title AS "name!",
                          NULL AS "number: String", NULL AS "unit: String",
                          edition.kind, edition.language, edition.published,
                          (SELECT count(*) FROM page WHERE file_id = shown.id) AS "pages!: u32",
                          rendition.id AS "rendition!: RenditionId", cover.version AS "cover?"
                   FROM work
                   CROSS JOIN file AS shown ON shown.id = (
                       SELECT file.id FROM edition
                       JOIN rendition ON rendition.edition_id = edition.id
                       JOIN file ON file.rendition_id = rendition.id
                       WHERE edition.work_id = work.id AND file.missing_since IS NULL
                         AND (?1 IS NULL OR edition.kind = ?1)
                         AND (?2 IS NULL OR file.library_id = ?2)
                         AND +file.library_id IN (
                             SELECT library_id FROM visible_library WHERE profile_id = ?3)
                       ORDER BY rendition.id, file.replaced_by IS NOT NULL, file.id LIMIT 1)
                   JOIN rendition ON rendition.id = shown.rendition_id
                   JOIN edition ON edition.id = rendition.edition_id
                   LEFT JOIN cover ON cover.file_id = shown.id
                                  AND cover.fingerprint = shown.fingerprint
                   WHERE (work.sort_title, work.id) > (?4, ?5)
                     AND (?6 IS NULL OR instr(work.search_title, ?6) > 0)
                     AND (NOT ?7 OR NOT EXISTS (
                         SELECT 1 FROM series_work WHERE work_id = work.id))
                   ORDER BY work.sort_title, work.id LIMIT ?8"#,
                kind,
                filter.library,
                profile,
                after.name,
                after.id,
                text,
                filter.without_series,
                limit,
            )
            .fetch_all(&self.reader)
            .await?
        };
        let works = rows.into_iter().map(WorkSummary::try_from);
        let mut works = works.collect::<Result<Vec<_>>>()?;
        self.add_progress(profile, &mut works).await?;
        Ok(works)
    }

    /// Fills in where the profile is in these works.
    async fn add_progress(&self, profile: ProfileId, works: &mut [WorkSummary]) -> Result<()> {
        let ids: Vec<_> = works.iter().map(|work| work.id.0).collect();
        let ids = serde_json::to_string(&ids)?;
        // CROSS JOIN makes SQLite start from the works, not from everything that the profile
        // has read. The pages are those of the file that `page_count_visible_to` counts.
        let rows = sqlx::query!(
            r#"SELECT edition.work_id AS "work: WorkId",
                      progress.rendition_id AS "rendition: RenditionId",
                      position_json AS "position!", fraction AS "fraction!",
                      completed AS "completed: bool", updated_at AS "updated_at: UnixMillis",
                      (SELECT count(*) FROM page WHERE file_id = shown.id) AS "pages!: u32"
               FROM edition
               CROSS JOIN rendition ON rendition.edition_id = edition.id
               CROSS JOIN progress ON progress.rendition_id = rendition.id
                                  AND progress.profile_id = ?1
               JOIN file AS shown ON shown.id = (
                   SELECT file.id FROM file
                   WHERE file.rendition_id = rendition.id AND file.missing_since IS NULL
                     AND +file.library_id IN (
                         SELECT library_id FROM visible_library WHERE profile_id = ?1)
                   ORDER BY file.replaced_by IS NOT NULL, file.id LIMIT 1)
               WHERE edition.work_id IN (SELECT value FROM json_each(?2))
                 AND position_json IS NOT NULL
               ORDER BY updated_at DESC, progress.rendition_id"#,
            profile,
            ids,
        )
        .fetch_all(&self.reader)
        .await?;
        let mut found = HashMap::<WorkId, WorkProgress>::new();
        for row in rows {
            if let Some(latest) = found.get_mut(&row.work) {
                latest.is_read |= row.completed;
                continue;
            }
            let progress = WorkProgress {
                rendition: row.rendition,
                position: serde_json::from_str(&row.position)?,
                fraction: row.fraction.try_into()?,
                pages: row.pages,
                is_read: row.completed,
                updated_at: row.updated_at,
            };
            found.insert(row.work, progress);
        }
        for work in works {
            work.progress = found.remove(&work.id);
        }
        Ok(())
    }

    /// At most `limit` works to go on with, the last read first, starting after the place in
    /// `after` (ADR-0086).
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn works_to_continue(
        &self,
        profile: ProfileId,
        after: Option<ContinueOrder>,
        limit: u32,
    ) -> Result<Vec<WorkToContinue>> {
        let opened = self.last_opened(profile).await?;
        let mut rest = &opened[..];
        let limit = limit as usize;
        let mut size = limit;
        // A work of two series is shown once, also when they are in different parts, so
        // every part starts from the beginning.
        let mut seen = HashSet::new();
        let mut found = Vec::with_capacity(limit);
        // Looking for the next work is slow, so it stops as soon as there are enough. Many
        // series can have nothing left to read, so it takes more and more of them.
        while found.len() < limit && !rest.is_empty() {
            let (some, others) = rest.split_at(size.min(rest.len()));
            for next in self.next_works(profile, some).await? {
                if seen.insert(next.work.id) && after.is_none_or(|after| next.order > after) {
                    found.push(next);
                }
            }
            rest = others;
            size *= 2;
        }
        found.truncate(limit);
        let (mut works, places): (Vec<_>, Vec<_>) = found
            .into_iter()
            .map(|next| (next.work, (next.series, next.order)))
            .unzip();
        self.add_progress(profile, &mut works).await?;
        let works = works.into_iter().zip(places);
        let works = works.map(|(work, (series, order))| WorkToContinue {
            work,
            series,
            order,
        });
        Ok(works.collect())
    }

    /// The last opened rendition of each series, and of each work without one, in the order
    /// of [`ContinueOrder`].
    async fn last_opened(&self, profile: ProfileId) -> Result<Vec<LastOpened>> {
        // SQLite takes the other columns from the row with the largest time.
        let rows = sqlx::query_as!(
            LastOpened,
            r#"SELECT max(progress.updated_at) AS "time!: i64",
                      COALESCE(series_work.series_id, -edition.work_id) AS "place!: i64",
                      series_work.series_id AS "series?", edition.work_id AS "work!",
                      progress.rendition_id AS "rendition?", FALSE AS "is_finished!: bool"
               FROM progress
               JOIN rendition ON rendition.id = progress.rendition_id
               JOIN edition ON edition.id = rendition.edition_id
               LEFT JOIN series_work ON series_work.work_id = edition.work_id
               WHERE progress.profile_id = ?1 AND progress.position_json IS NOT NULL
                 AND EXISTS (
                     SELECT 1 FROM file
                     WHERE file.rendition_id = rendition.id AND file.missing_since IS NULL
                       AND +file.library_id IN (
                           SELECT library_id FROM visible_library WHERE profile_id = ?1))
               GROUP BY 2 ORDER BY 1 DESC, 2"#,
            profile,
        )
        .fetch_all(&self.reader)
        .await?;
        Ok(rows)
    }

    /// For each of the last opened works, itself when it is started, or the next one in its
    /// series. Without those that have nothing left, and without their progress.
    #[expect(clippy::too_many_lines, reason = "most of it is one query")]
    async fn next_works(
        &self,
        profile: ProfileId,
        opened: &[LastOpened],
    ) -> Result<Vec<WorkToContinue>> {
        let opened = serde_json::to_string(opened)?;
        // CROSS JOIN makes SQLite start from the work, not from everything that the profile
        // has read.
        let rows = sqlx::query!(
            r#"WITH readable AS MATERIALIZED (
                   SELECT library_id FROM visible_library WHERE profile_id = ?1),
               opened AS (
                   SELECT value ->> 'time' AS time, value ->> 'place' AS place,
                          value ->> 'series' AS series_id, value ->> 'work' AS work_id,
                          value ->> 'rendition' AS rendition_id,
                          value ->> 'is_finished' AS is_finished
                   FROM json_each(?2)),
               latest AS (
                   SELECT opened.*, number_unit, number_text IS NULL AS unnumbered,
                          number_sort IS NULL AS unsorted,
                          COALESCE(number_sort, 0.0) AS number_sort, sort_name,
                          NOT is_finished AND (NOT EXISTS (
                              SELECT 1 FROM edition
                              CROSS JOIN rendition ON rendition.edition_id = edition.id
                              CROSS JOIN progress ON progress.rendition_id = rendition.id
                                                 AND progress.profile_id = ?1
                              JOIN file ON file.rendition_id = rendition.id
                              WHERE edition.work_id = opened.work_id AND progress.completed
                                AND progress.position_json IS NOT NULL
                                AND file.missing_since IS NULL
                                AND +file.library_id IN readable)
                          OR EXISTS (
                              SELECT 1 FROM reading_run
                              WHERE reading_run.profile_id = ?1
                                AND reading_run.rendition_id = opened.rendition_id
                                AND finished_at IS NULL AND abandoned_at IS NULL)) AS is_started
                   FROM opened
                   LEFT JOIN series_work ON series_work.series_id = opened.series_id
                                        AND series_work.work_id = opened.work_id),
               chosen AS MATERIALIZED (
                   SELECT time, place, series_id,
                          CASE WHEN is_started THEN latest.work_id ELSE (
                              SELECT next.work_id FROM series_work AS next
                              WHERE next.series_id = latest.series_id
                                AND next.number_unit IS latest.number_unit
                                AND (next.number_text IS NULL) = latest.unnumbered
                                AND (next.number_sort IS NULL, COALESCE(next.number_sort, 0.0),
                                     next.sort_name, next.work_id)
                                  > (latest.unsorted, latest.number_sort,
                                     latest.sort_name, latest.work_id)
                                AND EXISTS (
                                    SELECT 1 FROM edition
                                    JOIN rendition ON rendition.edition_id = edition.id
                                    JOIN file ON file.rendition_id = rendition.id
                                    WHERE edition.work_id = next.work_id
                                      AND file.missing_since IS NULL
                                      AND +file.library_id IN readable)
                                AND NOT EXISTS (
                                    SELECT 1 FROM edition
                                    CROSS JOIN rendition ON rendition.edition_id = edition.id
                                    CROSS JOIN progress ON progress.rendition_id = rendition.id
                                                       AND progress.profile_id = ?1
                                    JOIN file ON file.rendition_id = rendition.id
                                    WHERE edition.work_id = next.work_id AND progress.completed
                                      AND file.missing_since IS NULL
                                      AND +file.library_id IN readable)
                              ORDER BY next.number_sort IS NULL, COALESCE(next.number_sort, 0.0),
                                       next.sort_name, next.work_id LIMIT 1) END AS work_id
                   FROM latest)
               SELECT chosen.time AS "time!: UnixMillis", chosen.place AS "place!: i64",
                      chosen.series_id AS "series?: SeriesId", series.title AS "series_title?",
                      work.id AS "id!: WorkId", work.title AS "title!",
                      work.sort_title AS "sort_title!",
                      series_work.number_text AS "number?", series_work.number_unit AS "unit?",
                      edition.kind AS "kind!", edition.language, edition.published,
                      (SELECT count(*) FROM page WHERE file_id = shown.id) AS "pages!: u32",
                      rendition.id AS "rendition!: RenditionId", cover.version AS "cover?"
               FROM chosen
               JOIN work ON work.id = chosen.work_id
               LEFT JOIN series ON series.id = chosen.series_id
               LEFT JOIN series_work ON series_work.series_id = chosen.series_id
                                    AND series_work.work_id = chosen.work_id
               JOIN file AS shown ON shown.id = (
                   SELECT file.id FROM edition
                   JOIN rendition ON rendition.edition_id = edition.id
                   JOIN file ON file.rendition_id = rendition.id
                   WHERE edition.work_id = work.id AND file.missing_since IS NULL
                     AND +file.library_id IN readable
                   ORDER BY rendition.id, file.replaced_by IS NOT NULL, file.id LIMIT 1)
               JOIN rendition ON rendition.id = shown.rendition_id
               JOIN edition ON edition.id = rendition.edition_id
               LEFT JOIN cover ON cover.file_id = shown.id
                              AND cover.fingerprint = shown.fingerprint
               ORDER BY chosen.time DESC, chosen.place"#,
            profile,
            opened,
        )
        .fetch_all(&self.reader)
        .await?;
        let works = rows.into_iter().map(|row| {
            let work = WorkSummary::try_from(WorkRow {
                id: row.id,
                title: row.title,
                rank: 0,
                number_sort: 0.0,
                name: row.sort_title,
                number: row.number,
                unit: row.unit,
                kind: row.kind,
                language: row.language,
                published: row.published,
                pages: row.pages,
                rendition: row.rendition,
                cover: row.cover,
            })?;
            Ok(WorkToContinue {
                work,
                series: row.series.zip(row.series_title),
                order: ContinueOrder(Reverse(row.time), row.place),
            })
        });
        works.collect()
    }

    /// The page with this number, from 0, in the file that [`Self::work_visible_to`]
    /// counts the pages of. Nothing when the profile can't read it.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn page_visible_to(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
        number: u32,
    ) -> Result<Option<PagePlace>> {
        // The pages of a file that can't be opened any more stay for its progress.
        let place = sqlx::query_as!(
            PagePlace,
            r#"SELECT library.root_path, file.relative_path,
                      CASE file.state WHEN 'ok' THEN file.fingerprint END AS "fingerprint: String",
                      page.entry AS "entry: u32", page.name
               FROM file
               JOIN library ON library.id = file.library_id
               JOIN page ON page.file_id = file.id AND page.number = ?3
               WHERE file.id = (
                   SELECT file.id FROM file
                   WHERE file.rendition_id = ?2 AND file.missing_since IS NULL
                     AND +file.library_id IN (
                         SELECT library_id FROM visible_library WHERE profile_id = ?1)
                   ORDER BY file.replaced_by IS NOT NULL, file.id LIMIT 1)"#,
            profile,
            rendition,
            number,
        )
        .fetch_optional(&self.reader)
        .await?;
        Ok(place)
    }

    /// How many pages a rendition has, or nothing when the profile can't read it.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn page_count_visible_to(
        &self,
        profile: ProfileId,
        id: RenditionId,
    ) -> Result<Option<u32>> {
        // The same file as in `rendition_visible_to`.
        let count = sqlx::query_scalar!(
            r#"SELECT (SELECT count(*) FROM page WHERE file_id = file.id) AS "pages!: u32"
               FROM file
               WHERE file.rendition_id = ?2 AND file.missing_since IS NULL
                 AND +file.library_id IN (
                     SELECT library_id FROM visible_library WHERE profile_id = ?1)
               ORDER BY file.replaced_by IS NOT NULL, file.id LIMIT 1"#,
            profile,
            id,
        )
        .fetch_optional(&self.reader)
        .await?;
        Ok(count)
    }

    /// A rendition with its pages. Nothing when the profile can't read it.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn rendition_visible_to(
        &self,
        profile: ProfileId,
        id: RenditionId,
    ) -> Result<Option<RenditionDetails>> {
        let row = sqlx::query!(
            r#"SELECT file.id AS "file: FileId", edition.kind, rendition.format,
                      file.right_to_left AS "right_to_left: bool",
                      file.page_sizes_read AS "page_sizes_read: bool",
                      cover.version AS "cover?"
               FROM file
               JOIN rendition ON rendition.id = file.rendition_id
               JOIN edition ON edition.id = rendition.edition_id
               LEFT JOIN cover ON cover.file_id = file.id
                              AND cover.fingerprint = file.fingerprint
               WHERE file.rendition_id = ?2 AND file.missing_since IS NULL
                 AND +file.library_id IN (
                     SELECT library_id FROM visible_library WHERE profile_id = ?1)
               ORDER BY file.replaced_by IS NOT NULL, file.id LIMIT 1"#,
            profile,
            id,
        )
        .fetch_optional(&self.reader)
        .await?;
        let Some(row) = row else {
            return Ok(None);
        };
        let pages = sqlx::query!(
            r#"SELECT width AS "width: u32", height AS "height: u32" FROM page
               WHERE file_id = ? ORDER BY number"#,
            row.file,
        )
        .fetch_all(&self.reader)
        .await?;
        Ok(Some(RenditionDetails {
            file: row.file,
            kind: row.kind.parse()?,
            format: row.format.parse()?,
            right_to_left: row.right_to_left,
            cover: CoverAddress::new(Some(id), row.cover),
            pages: pages
                .into_iter()
                .map(|page| page.width.zip(page.height))
                .collect(),
            are_pages_measured: row.page_sizes_read,
        }))
    }

    /// A work with its series and the editions that a profile can read. Nothing when it
    /// can't read any.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn work_visible_to(
        &self,
        profile: ProfileId,
        id: WorkId,
    ) -> Result<Option<WorkDetails>> {
        let rows = sqlx::query!(
            r#"SELECT work.title AS work_title, work.first_published,
                      edition.id AS "edition: EditionId",
                      rendition.id AS "rendition: RenditionId", rendition.format,
                      (SELECT count(*) FROM page WHERE file_id = shown.id) AS "pages!: u32",
                      cover.version AS "cover?"
               FROM work
               JOIN edition ON edition.work_id = work.id
               JOIN rendition ON rendition.edition_id = edition.id
               JOIN file AS shown ON shown.id = (
                   SELECT file.id FROM file
                   WHERE file.rendition_id = rendition.id AND file.missing_since IS NULL
                     AND +file.library_id IN (
                         SELECT library_id FROM visible_library WHERE profile_id = ?1)
                   ORDER BY file.replaced_by IS NOT NULL, file.id LIMIT 1)
               LEFT JOIN cover ON cover.file_id = shown.id
                              AND cover.fingerprint = shown.fingerprint
               WHERE work.id = ?2
               ORDER BY edition.id, rendition.id"#,
            profile,
            id,
        )
        .fetch_all(&self.reader)
        .await?;
        let Some(first) = rows.first() else {
            return Ok(None);
        };
        let (title, first_published) = (first.work_title.clone(), first.first_published.clone());

        let mut editions: Vec<VisibleEdition> = Vec::new();
        for row in rows {
            let rendition = VisibleRendition {
                id: row.rendition,
                format: row.format.parse()?,
                pages: row.pages,
                cover: CoverAddress::new(Some(row.rendition), row.cover),
            };
            match editions.last_mut() {
                Some(edition) if edition.details.id == row.edition => {
                    edition.renditions.push(rendition);
                }
                _ => {
                    // Nothing when the edition was deleted a moment ago.
                    let Some(details) = self.edition(row.edition).await? else {
                        continue;
                    };
                    editions.push(VisibleEdition {
                        details,
                        renditions: vec![rendition],
                    });
                }
            }
        }

        let series = sqlx::query!(
            r#"SELECT series.id AS "id: SeriesId", series.title, number_text, number_unit
               FROM series_work JOIN series ON series.id = series_work.series_id
               WHERE work_id = ? ORDER BY series.sort_title, series.id"#,
            id,
        )
        .fetch_all(&self.reader)
        .await?;
        let ends = series.iter().map(|row| LastOpened {
            time: 0,
            place: row.id.0,
            series: Some(row.id.0),
            work: id.0,
            rendition: None,
            is_finished: true,
        });
        let ends: Vec<_> = ends.collect();
        let (places, mut works): (Vec<_>, Vec<_>) = self
            .next_works(profile, &ends)
            .await?
            .into_iter()
            .map(|next| (next.order.1, next.work))
            .unzip();
        self.add_progress(profile, &mut works).await?;
        // Two series can have the same next work.
        let mut next: HashMap<_, _> = places.into_iter().zip(works).collect();
        let series = series.into_iter().map(|row| {
            Ok(WorkInSeries {
                next: next.remove(&row.id.0),
                series: row.id,
                title: row.title,
                number: row.number_text,
                unit: row.number_unit.map(|unit| unit.parse()).transpose()?,
            })
        });
        Ok(Some(WorkDetails {
            id,
            title,
            first_published,
            series: series.collect::<Result<_>>()?,
            editions,
        }))
    }
}
