// SPDX-License-Identifier: AGPL-3.0-only

//! Places in long lists to start from (ADR-0089).

use bayun_domain::{CoverageUnit, split_into_ranges};

use crate::{CatalogueFilter, Database, LibraryId, ProfileId, Result, SeriesId, WorkId, WorkOrder};

/// Series that are next to each other in the list and start with the same letter.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LetterPlace {
    /// A lowercase letter from `a` to `z`. Nothing when the titles start with something
    /// else.
    pub letter: Option<String>,
    /// How many series there are.
    pub series: u32,
    /// The smallest title to sort by that can be here.
    pub start: String,
}

/// Works of a series that are next to each other in the order of reading.
#[derive(Debug, Clone, PartialEq)]
pub struct RangePlace {
    /// What the numbers count. Chapters can have numbers of an unknown unit among them
    /// (ADR-0067).
    pub unit: Option<CoverageUnit>,
    /// The first and the last number. Nothing when these works can't be sorted by number.
    pub numbers: Option<(String, String)>,
    /// How many works there are.
    pub works: u32,
    /// The place just before the first of them.
    pub start: WorkOrder,
}

/// A work with what the order depends on.
struct NumberedWork {
    rank: i64,
    number: f64,
    text: Option<String>,
    unit: Option<String>,
}

impl Database {
    /// The letters that the series of [`Self::series_visible_to`] start with, in the order
    /// of that list. What comes before `a` and after `z` is one place each.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn letters_visible_to(
        &self,
        profile: ProfileId,
        filter: &CatalogueFilter,
    ) -> Result<Vec<LetterPlace>> {
        let text = filter.search_text();
        // `{` is the character after `z`. The filters are the same as in `find_series`.
        let places = sqlx::query_as!(
            LetterPlace,
            r#"SELECT CASE WHEN start BETWEEN 'a' AND 'z' THEN start END AS "letter?",
                      count(*) AS "series!: u32", start AS "start!: String"
               FROM (
                   SELECT CASE WHEN sort_title < 'a' THEN ''
                               WHEN sort_title < '{' THEN substr(sort_title, 1, 1)
                               ELSE '{' END AS start
                   FROM series
                   WHERE (?1 IS NULL OR instr(search_title, ?1) > 0 OR EXISTS (
                         SELECT 1 FROM series_title
                         WHERE series_id = series.id AND instr(series_title.search_title, ?1) > 0))
                     AND EXISTS (
                         SELECT 1 FROM series_work
                         JOIN edition ON edition.work_id = series_work.work_id
                         JOIN rendition ON rendition.edition_id = edition.id
                         JOIN file ON file.rendition_id = rendition.id
                         WHERE series_work.series_id = series.id AND file.missing_since IS NULL
                           AND (?2 IS NULL OR file.library_id = ?2)
                           AND +file.library_id IN (
                               SELECT library_id FROM visible_library WHERE profile_id = ?3)))
               GROUP BY start ORDER BY start"#,
            text,
            filter.library,
            profile,
        )
        .fetch_all(&self.reader)
        .await?;
        Ok(places)
    }

    /// The ranges of numbers in the works of a series from [`Self::works_visible_to`], in
    /// the order of that list. Empty when the profile can't read anything in it.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn ranges_visible_to(
        &self,
        profile: ProfileId,
        series: SeriesId,
        library: Option<LibraryId>,
    ) -> Result<Vec<RangePlace>> {
        let works = sqlx::query_as!(
            NumberedWork,
            r#"SELECT CASE WHEN number_text IS NULL THEN 4
                           ELSE (number_unit IS NOT 'volume') * 2 + (number_sort IS NULL)
                      END AS "rank!: i64",
                      COALESCE(number_sort, 0.0) AS "number!: f64",
                      number_text AS text, number_unit AS unit
               FROM series_work
               WHERE series_id = ?1 AND EXISTS (
                   SELECT 1 FROM edition
                   JOIN rendition ON rendition.edition_id = edition.id
                   JOIN file ON file.rendition_id = rendition.id
                   WHERE edition.work_id = series_work.work_id AND file.missing_since IS NULL
                     AND (?2 IS NULL OR file.library_id = ?2)
                     AND +file.library_id IN (
                         SELECT library_id FROM visible_library WHERE profile_id = ?3))
               ORDER BY 1, 2, sort_name, work_id"#,
            series,
            library,
            profile,
        )
        .fetch_all(&self.reader)
        .await?;
        let mut places = Vec::new();
        for group in works.chunk_by(|one, next| one.rank == next.rank) {
            let unit = group.iter().find_map(|work| work.unit.as_deref());
            let unit = unit.map(str::parse).transpose()?;
            let numbers: Vec<_> = group.iter().map(|work| work.number).collect();
            for range in split_into_ranges(&numbers) {
                places.push(range_place(&group[range], unit));
            }
        }
        Ok(places)
    }
}

/// The works have the same rank, and there is at least one.
fn range_place(works: &[NumberedWork], unit: Option<CoverageUnit>) -> RangePlace {
    let first = &works[0];
    // Only the even ranks can be sorted by number, but the last one has none.
    let is_numbered = matches!(first.rank, 0 | 2);
    let last = works.last().and_then(|work| work.text.clone());
    RangePlace {
        unit,
        numbers: first.text.clone().zip(last).filter(|_| is_numbered),
        works: works.iter().map(|_| 1).sum(),
        start: WorkOrder {
            rank: first.rank,
            number: first.number,
            name: String::new(),
            id: WorkId(0),
        },
    }
}
