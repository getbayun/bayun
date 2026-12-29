// SPDX-License-Identifier: AGPL-3.0-only

//! Series and works, as a profile sees them (ADR-0033, ADR-0076, ADR-0086).

use std::{cmp::Reverse, sync::Arc};

use axum::{Json, extract::State, http::StatusCode};
use bayun_domain::{self as domain, Fraction};
use bayun_storage::{
    CatalogueFilter, ContinueOrder, LibraryId, RenditionId, SeriesId, SeriesSummary, SeriesTitle,
    TitleId, UnixMillis, VisibleEdition, VisibleRendition, WorkDetails, WorkId, WorkInSeries,
    WorkOrder, WorkSummary, WorkToContinue,
};
use serde::{Deserialize, Serialize};
use utoipa::{IntoParams, ToSchema};

use crate::{
    App,
    editions::EditionDetails,
    list::{Cursor, Limit, Page},
    problem::Problem,
    reading::{Position, ReadingProgress, current},
    request::{self, Administrator, PathId, Profile, Query},
    thumbnails::Cover,
    values::{Id, Kind, LanguageTag, Moment, NumberUnit, Title},
};

/// A series and what the profile can read in it.
#[derive(Serialize, ToSchema)]
pub(crate) struct Series {
    /// The ID of the series.
    id: Id,
    /// The main title.
    #[schema(example = "Senvar")]
    title: String,
    /// How many works it has: volumes, chapters and others.
    work_count: u32,
    /// How many works are volumes.
    volume_count: u32,
    /// How many works are chapters. A number without a marker isn't counted here.
    chapter_count: u32,
    /// How many of the works the profile has read.
    read_count: u32,
    /// The year of the oldest edition.
    #[schema(required)]
    first_year: Option<u32>,
    /// The year of the newest edition. It doesn't say that the series is finished.
    #[schema(required)]
    last_year: Option<u32>,
    /// The cover of the first work that has one. `null` when it isn't made yet or there is
    /// none.
    #[schema(required)]
    cover: Option<Cover>,
}

impl From<SeriesSummary> for Series {
    fn from(series: SeriesSummary) -> Self {
        Self {
            id: Id(series.id.0),
            title: series.title,
            work_count: series.works,
            volume_count: series.volumes,
            chapter_count: series.chapters,
            read_count: series.read,
            first_year: series.first_year,
            last_year: series.last_year,
            cover: series.cover.map(Into::into),
        }
    }
}

/// A series with all its titles.
#[derive(Serialize, ToSchema)]
pub(crate) struct SeriesDetails {
    #[serde(flatten)]
    series: Series,
    /// Titles next to the main one, the oldest first.
    other_titles: Vec<OtherTitle>,
}

/// A title of a series next to the main one.
#[derive(Serialize, ToSchema)]
pub(crate) struct OtherTitle {
    /// The ID of the title.
    id: Id,
    /// The title.
    title: String,
    /// The language as a BCP 47 tag, which can also hold the script. `null` when it isn't
    /// known.
    #[schema(required, example = "ja-Latn")]
    language: Option<String>,
    /// Who added it. `manual` means an administrator. New ones can come later.
    #[schema(example = "manual")]
    source: String,
}

impl From<SeriesTitle> for OtherTitle {
    fn from(title: SeriesTitle) -> Self {
        Self {
            id: Id(title.id.0),
            title: title.title,
            language: title.language,
            source: title.source,
        }
    }
}

/// A title to add to a series.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct AddTitle {
    /// The title.
    title: Title,
    /// The language, if it is known.
    #[serde(default)]
    language: Option<LanguageTag>,
}

/// A book, volume, chapter or issue. The details are those of its first edition that the
/// profile can read.
#[derive(Serialize, ToSchema)]
pub(crate) struct Work {
    /// The ID of the work.
    id: Id,
    /// The title.
    #[schema(example = "Senvar v01")]
    title: String,
    /// The number in the series given in `series_id`. `null` without it or when the number
    /// isn't known.
    #[schema(required, example = "10.5")]
    number: Option<String>,
    /// What the number counts. `null` when it isn't known.
    #[schema(required)]
    number_unit: Option<NumberUnit>,
    /// What it is.
    kind: Kind,
    /// The language.
    #[schema(required, example = "en")]
    language: Option<String>,
    /// The date of publication, which can be only a year or a month.
    #[schema(required, example = "2026-05")]
    published: Option<String>,
    /// How many pages it has.
    page_count: u32,
    /// The cover, or `null` when there is no thumbnail of it, also when it isn't made yet.
    #[schema(required)]
    cover: Option<Cover>,
    /// Where the profile is in it. `null` when it wasn't opened yet or is marked as not
    /// read.
    #[schema(required)]
    progress: Option<WorkProgress>,
}

/// Where a profile is in a work, in the rendition that it used last.
#[derive(Serialize, ToSchema)]
pub(crate) struct WorkProgress {
    /// The ID of the rendition.
    rendition_id: Id,
    /// The place in the rendition.
    #[schema(value_type = Position)]
    position: domain::Position,
    /// The place as a share of the whole, from 0 to 1.
    #[schema(value_type = f64, minimum = 0, maximum = 1)]
    fraction: Fraction,
    /// How many pages the rendition has.
    page_count: u32,
    /// Whether the work is read in any of its renditions. Reading it again doesn't change
    /// this.
    is_read: bool,
    /// The time of the report that the place comes from.
    updated_at: Moment,
}

impl From<bayun_storage::WorkProgress> for WorkProgress {
    fn from(progress: bayun_storage::WorkProgress) -> Self {
        Self {
            rendition_id: Id(progress.rendition.0),
            position: progress.position,
            fraction: progress.fraction,
            page_count: progress.pages,
            is_read: progress.is_read,
            updated_at: Moment(progress.updated_at),
        }
    }
}

/// A work to go on with.
#[derive(Serialize, ToSchema)]
pub(crate) struct NextWork {
    /// The work. Its number is the one in `series`.
    work: Work,
    /// The series that it goes on with. `null` when it has none.
    #[schema(required)]
    series: Option<SeriesName>,
}

/// A series by its name.
#[derive(Serialize, ToSchema)]
pub(crate) struct SeriesName {
    /// The ID of the series.
    id: Id,
    /// The main title.
    #[schema(example = "Senvar")]
    title: String,
}

impl From<WorkToContinue> for NextWork {
    fn from(next: WorkToContinue) -> Self {
        Self {
            work: next.work.into(),
            series: next.series.map(|(id, title)| SeriesName {
                id: Id(id.0),
                title,
            }),
        }
    }
}

impl From<WorkSummary> for Work {
    fn from(work: WorkSummary) -> Self {
        Self {
            id: Id(work.id.0),
            title: work.title,
            number: work.number,
            number_unit: work.unit.map(Into::into),
            kind: work.kind.into(),
            language: work.language,
            published: work.published,
            page_count: work.pages,
            cover: work.cover.map(Into::into),
            progress: work.progress.map(Into::into),
        }
    }
}

/// A work with everything that the profile can read in it.
#[derive(Serialize, ToSchema)]
pub(crate) struct FullWork {
    /// The ID of the work.
    id: Id,
    /// The title.
    title: String,
    /// When the work, not one of its editions, was first published.
    #[schema(required, example = "2026")]
    first_published: Option<String>,
    /// The series it belongs to.
    series: Vec<PlaceInSeries>,
    /// Its editions, the oldest in the library first.
    editions: Vec<Edition>,
}

/// The place of a work in a series.
#[derive(Serialize, ToSchema)]
pub(crate) struct PlaceInSeries {
    /// The ID of the series.
    series_id: Id,
    /// The main title of the series.
    title: String,
    /// The number, if it is known.
    #[schema(required, example = "10.5")]
    number: Option<String>,
    /// What the number counts. `null` when it isn't known.
    #[schema(required)]
    number_unit: Option<NumberUnit>,
    /// What to read after this work: the next one in the series that the profile hasn't
    /// read. After a volume comes a volume, and after a chapter a chapter. `null` when
    /// there is none.
    #[schema(required)]
    next: Option<Work>,
}

/// An edition of a work with its formats.
#[derive(Serialize, ToSchema)]
pub(crate) struct Edition {
    #[serde(flatten)]
    details: EditionDetails,
    /// The formats it is available in. Each has its own reading progress.
    renditions: Vec<Rendition>,
}

/// An edition in one format.
#[derive(Serialize, ToSchema)]
pub(crate) struct Rendition {
    /// The ID of the rendition.
    id: Id,
    /// The format, such as `cbz`. New ones can come later.
    #[schema(example = "cbz")]
    format: &'static str,
    /// How many pages it has.
    page_count: u32,
    /// The cover, or `null` when there is no thumbnail of it, also when it isn't made yet.
    #[schema(required)]
    cover: Option<Cover>,
    /// Where the profile is in it.
    progress: ReadingProgress,
}

impl From<WorkDetails> for FullWork {
    fn from(work: WorkDetails) -> Self {
        Self {
            id: Id(work.id.0),
            title: work.title,
            first_published: work.first_published,
            series: work.series.into_iter().map(Into::into).collect(),
            editions: work.editions.into_iter().map(Into::into).collect(),
        }
    }
}

impl From<WorkInSeries> for PlaceInSeries {
    fn from(place: WorkInSeries) -> Self {
        Self {
            series_id: Id(place.series.0),
            title: place.title,
            number: place.number,
            number_unit: place.unit.map(Into::into),
            next: place.next.map(Into::into),
        }
    }
}

impl From<VisibleEdition> for Edition {
    fn from(edition: VisibleEdition) -> Self {
        Self {
            details: edition.details.into(),
            renditions: edition.renditions.into_iter().map(Into::into).collect(),
        }
    }
}

impl From<VisibleRendition> for Rendition {
    fn from(rendition: VisibleRendition) -> Self {
        Self {
            id: Id(rendition.id.0),
            format: rendition.format.as_str(),
            page_count: rendition.pages,
            cover: rendition.cover.map(Into::into),
            progress: ReadingProgress::default(),
        }
    }
}

/// Which series to send.
#[derive(Deserialize, IntoParams)]
#[serde(deny_unknown_fields)]
#[into_params(parameter_in = Query)]
pub(crate) struct SeriesQuery {
    /// Only series with this text anywhere in one of their titles. Case, accents, spaces
    /// and punctuation don't matter.
    q: Option<String>,
    /// Only series with something in this library.
    #[param(value_type = Option<String>)]
    library_id: Option<Id>,
    /// The largest number of series to send.
    #[serde(default)]
    #[param(inline, required = false)]
    limit: Limit,
    /// `next_cursor` from the previous part.
    #[param(value_type = Option<String>)]
    cursor: Option<Cursor<(String, i64)>>,
}

/// List series
///
/// Sends the series in which the profile can read something, by title.
#[utoipa::path(
    get,
    path = "/api/v1/series",
    tag = "library",
    params(
        SeriesQuery,
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "Series", body = Page<Series>),
        (status = 400, description = "A parameter is wrong or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn list_series(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    Query(query): Query<SeriesQuery>,
) -> Result<Json<Page<Series>>, Problem> {
    let filter = CatalogueFilter {
        text: query.q,
        library: query.library_id.map(|Id(id)| LibraryId(id)),
        ..CatalogueFilter::default()
    };
    let after = query.cursor.as_ref();
    let after = after.map(|Cursor((title, id))| (title.as_str(), SeriesId(*id)));
    let series = app
        .database
        .series_visible_to(profile, &filter, after, query.limit.0 + 1)
        .await?;
    Ok(Json(Page::from_rows(series, query.limit, |last| {
        series_cursor(&last.sort_title, last.id)
    })))
}

/// The place in the list of series after the one with this title to sort by.
pub(crate) fn series_cursor(sort_title: &str, id: SeriesId) -> String {
    Cursor((sort_title, id.0)).to_string()
}

/// Get a series
#[utoipa::path(
    get,
    path = "/api/v1/series/{id}",
    tag = "library",
    params(
        ("id" = String, Path, description = "The ID of the series"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The series", body = SeriesDetails),
        (status = 400, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such series, or the profile can't read anything in it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn one_series(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
) -> Result<Json<SeriesDetails>, Problem> {
    let found = app
        .database
        .one_series_visible_to(profile, SeriesId(id))
        .await?;
    let (series, titles) = found.ok_or_else(Problem::not_found)?;
    Ok(Json(SeriesDetails {
        series: series.into(),
        other_titles: titles.into_iter().map(Into::into).collect(),
    }))
}

/// Which works to send.
#[derive(Deserialize, IntoParams)]
#[serde(deny_unknown_fields)]
#[into_params(parameter_in = Query)]
pub(crate) struct WorksQuery {
    /// Only works with this text anywhere in the title. Case, accents, spaces and
    /// punctuation don't matter.
    q: Option<String>,
    /// Only works with an edition of this kind.
    #[param(inline)]
    kind: Option<Kind>,
    /// Only works of this series, in the order of reading.
    #[param(value_type = Option<String>)]
    series_id: Option<Id>,
    /// Only works that aren't in any series. Changes nothing together with `series_id`.
    #[serde(default)]
    #[param(required = false)]
    without_series: bool,
    /// Only works with a file in this library.
    #[param(value_type = Option<String>)]
    library_id: Option<Id>,
    /// The largest number of works to send.
    #[serde(default)]
    #[param(inline, required = false)]
    limit: Limit,
    /// `next_cursor` from the previous part.
    #[param(value_type = Option<String>)]
    cursor: Option<Cursor<(i64, f64, String, i64)>>,
}

/// List works
///
/// Sends the works that the profile can read, by title. With `series_id`, volumes come
/// first, then chapters and other numbers, then works without a number.
#[utoipa::path(
    get,
    path = "/api/v1/works",
    tag = "library",
    params(
        WorksQuery,
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "Works", body = Page<Work>),
        (status = 400, description = "A parameter is wrong or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn list_works(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    Query(query): Query<WorksQuery>,
) -> Result<Json<Page<Work>>, Problem> {
    let filter = CatalogueFilter {
        text: query.q,
        library: query.library_id.map(|Id(id)| LibraryId(id)),
        kind: query.kind.map(Into::into),
        without_series: query.without_series,
    };
    let series = query.series_id.map(|Id(id)| SeriesId(id));
    let after = query
        .cursor
        .map(|Cursor((rank, number, name, id))| WorkOrder {
            rank,
            number,
            name,
            id: WorkId(id),
        });
    let works = app
        .database
        .works_visible_to(profile, series, &filter, after.as_ref(), query.limit.0 + 1)
        .await?;
    Ok(Json(Page::from_rows(works, query.limit, |last| {
        work_cursor(&last.order)
    })))
}

/// The place in the list of works after the one with this order.
pub(crate) fn work_cursor(order: &WorkOrder) -> String {
    Cursor((order.rank, order.number, &order.name, order.id.0)).to_string()
}

/// Which part of the works to continue to send.
#[derive(Deserialize, IntoParams)]
#[serde(deny_unknown_fields)]
#[into_params(parameter_in = Query)]
pub(crate) struct ContinueQuery {
    /// The largest number of works to send.
    #[serde(default)]
    #[param(inline, required = false)]
    limit: Limit,
    /// `next_cursor` from the previous part.
    #[param(value_type = Option<String>)]
    cursor: Option<Cursor<(i64, i64)>>,
}

/// List works to continue
///
/// Sends at most one work of each series, the last read series first: the work that the
/// profile has started, or the next one that isn't read after a work that is.
#[utoipa::path(
    get,
    path = "/api/v1/continue-reading",
    tag = "library",
    params(
        ContinueQuery,
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "Works to continue", body = Page<NextWork>),
        (status = 400, description = "A parameter is wrong or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn continue_reading(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    Query(query): Query<ContinueQuery>,
) -> Result<Json<Page<NextWork>>, Problem> {
    let after = query
        .cursor
        .map(|Cursor((time, place))| ContinueOrder(Reverse(UnixMillis(time)), place));
    let works = app
        .database
        .works_to_continue(profile, after, query.limit.0 + 1)
        .await?;
    Ok(Json(Page::from_rows(works, query.limit, |last| {
        let ContinueOrder(Reverse(time), place) = last.order;
        Cursor((time.0, place)).to_string()
    })))
}

/// Get a work
#[utoipa::path(
    get,
    path = "/api/v1/works/{id}",
    tag = "library",
    params(
        ("id" = String, Path, description = "The ID of the work"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The work", body = FullWork),
        (status = 400, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such work, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn one_work(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
) -> Result<Json<FullWork>, Problem> {
    let work = app.database.work_visible_to(profile, WorkId(id)).await?;
    let mut work: FullWork = work.ok_or_else(Problem::not_found)?.into();
    for edition in &mut work.editions {
        for rendition in &mut edition.renditions {
            rendition.progress = current(&app, profile, RenditionId(rendition.id.0)).await?;
        }
    }
    Ok(Json(work))
}

/// Add a title to a series
///
/// The series can then also be found by this title. The main title stays.
#[utoipa::path(
    post,
    path = "/api/v1/admin/series/{id}/titles",
    request_body(content = AddTitle, description = "The title"),
    tag = "administration",
    params(("id" = String, Path, description = "The ID of the series")),
    responses(
        (status = 201, description = "The title is added", body = OtherTitle),
        (status = 400, description = "A field is missing, unknown or wrong", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such series", body = Problem,
            content_type = "application/problem+json"),
        (status = 409, description = "The series already has this title", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn add_title(
    State(app): State<Arc<App>>,
    _: Administrator,
    PathId(id): PathId,
    request::Json(body): request::Json<AddTitle>,
) -> Result<(StatusCode, Json<OtherTitle>), Problem> {
    let language = body.language.as_ref().map(|LanguageTag(tag)| &**tag);
    let title = app
        .database
        .add_series_title(SeriesId(id), &body.title.0, language)
        .await?;
    let title = title.ok_or_else(Problem::not_found)?;
    Ok((StatusCode::CREATED, Json(title.into())))
}

/// Delete a title of a series
///
/// The main title comes from the folder and can't be deleted.
#[utoipa::path(
    delete,
    path = "/api/v1/admin/titles/{id}",
    tag = "administration",
    params(("id" = String, Path, description = "The ID of the title")),
    responses(
        (status = 204, description = "The title is deleted"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such title", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn delete_title(
    State(app): State<Arc<App>>,
    _: Administrator,
    PathId(id): PathId,
) -> Result<StatusCode, Problem> {
    let existed = app.database.delete_series_title(TitleId(id)).await?;
    existed
        .then_some(StatusCode::NO_CONTENT)
        .ok_or_else(Problem::not_found)
}
