// SPDX-License-Identifier: AGPL-3.0-only

//! What is known about an edition, and correcting it by hand (ADR-0026).

use std::{num::NonZeroU32, sync::Arc};

use axum::{Json, extract::State};
use bayun_domain::{self as domain, SequenceNumber};
use bayun_storage::{EditionChange, EditionId, PlaceInLine, SeriesId};
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;

use crate::{
    App,
    problem::Problem,
    request::{self, Administrator, PathId},
    values::{Id, Kind, LanguageTag, Name, NumberUnit, PublicationDate, Title, not_null, nullable},
};

/// What is known about an edition.
#[derive(Serialize, ToSchema)]
pub(crate) struct EditionDetails {
    /// The ID of the edition.
    id: Id,
    /// What it is.
    kind: Kind,
    /// The title, when it differs from the title of the work.
    #[schema(required)]
    title: Option<String>,
    /// The edition as the book states it.
    #[schema(required, example = "2nd revised edition")]
    statement: Option<String>,
    /// The number of the edition. `null` means unknown, not the first one.
    #[schema(required, example = 2)]
    edition_number: Option<u32>,
    /// The place in a publication line, such as Deluxe 1.
    #[schema(required)]
    line: Option<Line>,
    /// The language.
    #[schema(required, example = "en")]
    language: Option<String>,
    /// The publisher.
    #[schema(required)]
    publisher: Option<String>,
    /// The date of publication, which can be only a year or a month.
    #[schema(required, example = "2026-05")]
    published: Option<String>,
    /// The volumes or chapters of the series that it contains. Empty when they aren't known.
    coverage: Vec<Coverage>,
}

/// The place of an edition in a publication line of a series.
#[derive(Serialize, ToSchema)]
pub(crate) struct Line {
    /// The ID of the series.
    series_id: Id,
    /// The name of the line.
    #[schema(example = "Deluxe")]
    name: String,
    /// The number in the line, if it is known.
    #[schema(required, example = "1")]
    number: Option<String>,
}

/// Volumes or chapters that an edition contains. Both ends are included.
#[derive(Clone, Copy, Serialize, Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct Coverage {
    /// What the numbers count.
    unit: NumberUnit,
    /// The first number.
    #[schema(example = 1)]
    from: f64,
    /// The last number.
    #[schema(example = 3)]
    to: f64,
}

impl From<bayun_storage::EditionDetails> for EditionDetails {
    fn from(edition: bayun_storage::EditionDetails) -> Self {
        let line = edition.line.map(|line| Line {
            series_id: Id(line.series.0),
            name: line.name,
            number: line.number.map(|number| number.text),
        });
        let coverage = edition.coverage.into_iter().map(|coverage| Coverage {
            unit: coverage.unit().into(),
            from: coverage.from(),
            to: coverage.to(),
        });
        Self {
            id: Id(edition.id.0),
            kind: edition.kind.into(),
            title: edition.title,
            statement: edition.statement,
            edition_number: edition.number,
            line,
            language: edition.language,
            publisher: edition.publisher,
            published: edition.published,
            coverage: coverage.collect(),
        }
    }
}

/// What to correct in an edition. A field that is left out stays as it was, and `null`
/// clears it.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
#[expect(clippy::option_option, reason = "null and a missing field differ")]
pub(crate) struct CorrectEdition {
    /// The title, when it differs from the title of the work.
    #[serde(default, deserialize_with = "nullable")]
    #[schema(value_type = Option<Title>)]
    title: Option<Option<Title>>,
    /// The edition as the book states it, such as "2nd revised edition".
    #[serde(default, deserialize_with = "nullable")]
    #[schema(value_type = Option<Title>)]
    statement: Option<Option<Title>>,
    /// The number of the edition.
    #[serde(default, deserialize_with = "nullable")]
    #[schema(value_type = Option<u32>, minimum = 1)]
    edition_number: Option<Option<NonZeroU32>>,
    /// The place in a publication line.
    #[serde(default, deserialize_with = "nullable")]
    #[schema(value_type = Option<SetLine>)]
    line: Option<Option<SetLine>>,
    /// The language.
    #[serde(default, deserialize_with = "nullable")]
    #[schema(value_type = Option<LanguageTag>)]
    language: Option<Option<LanguageTag>>,
    /// The publisher.
    #[serde(default, deserialize_with = "nullable")]
    #[schema(value_type = Option<Title>)]
    publisher: Option<Option<Title>>,
    /// The date of publication.
    #[serde(default, deserialize_with = "nullable")]
    #[schema(value_type = Option<PublicationDate>)]
    published: Option<Option<PublicationDate>>,
    /// The volumes or chapters of the series that it contains, without overlaps. An empty
    /// list clears them.
    #[serde(default, deserialize_with = "not_null")]
    #[schema(nullable = false)]
    coverage: Option<Vec<Coverage>>,
}

/// A place in a publication line. The server adds a line with a new name, and deletes one
/// that no edition uses.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct SetLine {
    /// The ID of a series that the work belongs to.
    series_id: Id,
    /// The name of the line, such as "Deluxe".
    name: Name,
    /// The number in the line, if it is known.
    #[serde(default)]
    number: Option<Name>,
}

/// Correct an edition
///
/// A scan doesn't change the fields of this request any more, also those that it clears.
/// An edition that contains volumes is a collected one, such as Deluxe 1, so its work has
/// no number in the series. When it doesn't contain volumes any more, the server asks for
/// a scan, which gives the number back.
#[utoipa::path(
    patch,
    path = "/api/v1/admin/editions/{id}",
    request_body(content = CorrectEdition, description = "What to correct"),
    tag = "administration",
    params(("id" = String, Path, description = "The ID of the edition")),
    responses(
        (status = 200, description = "The corrected edition", body = EditionDetails),
        (status = 400, description = "A field is unknown or wrong, or the work isn't in the series of the line", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such edition", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn correct_edition(
    State(app): State<Arc<App>>,
    _: Administrator,
    PathId(id): PathId,
    request::Json(body): request::Json<CorrectEdition>,
) -> Result<Json<EditionDetails>, Problem> {
    let text = |field: Option<Option<Title>>| field.map(|text| text.map(|Title(text)| text));
    let line = body.line.map(|line| {
        line.map(|line| PlaceInLine {
            series: SeriesId(line.series_id.0),
            name: line.name.0,
            number: line
                .number
                .map(|Name(number)| SequenceNumber::read(&number)),
        })
    });
    let change = EditionChange {
        title: text(body.title),
        statement: text(body.statement),
        number: body
            .edition_number
            .map(|number| number.map(NonZeroU32::get)),
        line,
        language: body
            .language
            .map(|language| language.map(|LanguageTag(tag)| tag)),
        publisher: text(body.publisher),
        published: body
            .published
            .map(|date| date.map(|PublicationDate(date)| date)),
        coverage: body
            .coverage
            .map(|coverage| ranges(&coverage))
            .transpose()?,
    };
    let id = EditionId(id);
    let to_scan = app.database.correct_edition(id, &change).await?;
    for library in to_scan.ok_or_else(Problem::not_found)? {
        app.scans.request(library);
    }
    let edition = app.database.edition(id).await?;
    Ok(Json(edition.ok_or_else(Problem::not_found)?.into()))
}

fn ranges(coverage: &[Coverage]) -> Result<Vec<domain::Coverage>, Problem> {
    let ranges = coverage
        .iter()
        .map(|range| domain::Coverage::new(range.unit.into(), range.from, range.to));
    let mut ranges: Vec<_> = ranges
        .collect::<Result<_, _>>()
        .map_err(|error| Problem::invalid_request(format!("coverage: {error}")))?;
    ranges.sort_by(|one, other| {
        let units = one.unit().as_str().cmp(other.unit().as_str());
        units.then(one.from().total_cmp(&other.from()))
    });
    let overlap = |pair: &[domain::Coverage]| {
        pair[0].unit() == pair[1].unit() && pair[1].from() <= pair[0].to()
    };
    if ranges.windows(2).any(overlap) {
        return Err(Problem::invalid_request("coverage: the ranges overlap"));
    }
    Ok(ranges)
}
