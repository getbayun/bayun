// SPDX-License-Identifier: AGPL-3.0-only

//! Places in long lists to start from (ADR-0089).

use std::sync::Arc;

use axum::{Json, extract::State};
use bayun_storage::{CatalogueFilter, LetterPlace, LibraryId, RangePlace, SeriesId};
use serde::{Deserialize, Serialize};
use utoipa::{IntoParams, ToSchema};

use crate::{
    App,
    catalogue::{series_cursor, work_cursor},
    list::Page,
    problem::Problem,
    request::{PathId, Profile, Query},
    values::{Id, NumberUnit},
};

/// Series next to each other whose titles start with the same letter.
#[derive(Serialize, ToSchema)]
pub(crate) struct SeriesLetter {
    /// From `A` to `Z`, `#` for everything before `A`, such as digits, or `…` for
    /// everything after `Z`, such as other scripts. More can come later.
    #[schema(example = "M")]
    letter: String,
    /// How many series there are.
    series_count: u32,
    /// Sent as `cursor` to the list of series with the same filters, it gives the part
    /// that starts here.
    cursor: String,
}

impl From<LetterPlace> for SeriesLetter {
    fn from(place: LetterPlace) -> Self {
        let letter = match place.letter {
            Some(letter) => letter.to_uppercase(),
            None if place.start.is_empty() => "#".into(),
            None => "…".into(),
        };
        Self {
            letter,
            series_count: place.series,
            // Before every series with this title, because identifiers start from 1.
            cursor: series_cursor(&place.start, SeriesId(0)),
        }
    }
}

/// Works of a series that are next to each other in the order of reading.
#[derive(Serialize, ToSchema)]
pub(crate) struct WorkRange {
    /// What the numbers count. `null` when it is unknown or there are no numbers. Chapters
    /// can have works with an unknown unit among them.
    #[schema(required)]
    number_unit: Option<NumberUnit>,
    /// The first number. `null` for works that can't be sorted by number.
    #[schema(required)]
    first_number: Option<String>,
    /// The last number.
    #[schema(required)]
    last_number: Option<String>,
    /// How many works there are.
    work_count: u32,
    /// Sent as `cursor` to the list of works with the same `series_id` and `library_id`,
    /// it gives the part that starts here.
    cursor: String,
}

impl From<RangePlace> for WorkRange {
    fn from(place: RangePlace) -> Self {
        let (first_number, last_number) = place.numbers.unzip();
        Self {
            number_unit: place.unit.map(Into::into),
            first_number,
            last_number,
            work_count: place.works,
            cursor: work_cursor(&place.start),
        }
    }
}

/// Which series to count.
#[derive(Deserialize, IntoParams)]
#[serde(deny_unknown_fields)]
#[into_params(parameter_in = Query)]
pub(crate) struct LettersQuery {
    /// Only series with this text anywhere in one of their titles. Case, accents, spaces
    /// and punctuation don't matter.
    q: Option<String>,
    /// Only series with something in this library.
    #[param(value_type = Option<String>)]
    library_id: Option<Id>,
}

/// List letters of series
///
/// Sends the letters that titles in the list of series start with, in its order, and how
/// many series each one has. All of them are in one part.
#[utoipa::path(
    get,
    path = "/api/v1/series/letters",
    tag = "library",
    params(
        LettersQuery,
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "Letters", body = Page<SeriesLetter>),
        (status = 400, description = "A parameter is wrong or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn letters(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    Query(query): Query<LettersQuery>,
) -> Result<Json<Page<SeriesLetter>>, Problem> {
    let filter = CatalogueFilter {
        text: query.q,
        library: query.library_id.map(|Id(id)| LibraryId(id)),
        ..CatalogueFilter::default()
    };
    let places = app.database.letters_visible_to(profile, &filter).await?;
    Ok(Json(Page {
        items: places.into_iter().map(Into::into).collect(),
        next_cursor: None,
    }))
}

/// Which works to count.
#[derive(Deserialize, IntoParams)]
#[serde(deny_unknown_fields)]
#[into_params(parameter_in = Query)]
pub(crate) struct RangesQuery {
    /// Only works with a file in this library.
    #[param(value_type = Option<String>)]
    library_id: Option<Id>,
}

/// List ranges of numbers in a series
///
/// Sends ranges such as volumes 1 to 10, in the order of reading, and how many works each
/// one has. All of them are in one part.
#[utoipa::path(
    get,
    path = "/api/v1/series/{id}/ranges",
    tag = "library",
    params(
        ("id" = String, Path, description = "The ID of the series"),
        RangesQuery,
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "Ranges", body = Page<WorkRange>),
        (status = 400, description = "A parameter is wrong or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such series, or the profile can't read anything in it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn ranges(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
    Query(query): Query<RangesQuery>,
) -> Result<Json<Page<WorkRange>>, Problem> {
    let library = query.library_id.map(|Id(id)| LibraryId(id));
    let places = app
        .database
        .ranges_visible_to(profile, SeriesId(id), library)
        .await?;
    if places.is_empty() {
        return Err(Problem::not_found());
    }
    Ok(Json(Page {
        items: places.into_iter().map(Into::into).collect(),
        next_cursor: None,
    }))
}
