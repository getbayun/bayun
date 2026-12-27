// SPDX-License-Identifier: AGPL-3.0-only

//! Where a profile is in a rendition, and what it read before (ADR-0041, ADR-0077).

use std::sync::Arc;

use axum::{Json, extract::State, http::StatusCode};
use bayun_domain::{self as domain, Fraction};
use bayun_storage::{PlaceReport, ProfileId, ReadingRun, ReadingSession, RenditionId, RunId};
use serde::{Deserialize, Serialize};
use utoipa::{IntoParams, ToSchema};

use crate::{
    App,
    list::Page,
    problem::Problem,
    request::{self, PathId, Profile, Query},
    values::{Id, Moment},
};

/// A place in a comic. Other formats will have other fields.
#[derive(Debug, Clone, Copy, Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct Position {
    /// What the place is.
    #[serde(rename = "type")]
    kind: PositionKind,
    /// The number of the page, from 0.
    index: u32,
}

/// What a place is. New ones can come later.
#[derive(Debug, Clone, Copy, Deserialize, ToSchema)]
#[serde(rename_all = "snake_case")]
enum PositionKind {
    /// A page.
    Page,
}

/// Where a profile is in a rendition.
#[derive(Default, Serialize, ToSchema)]
pub(crate) struct ReadingProgress {
    /// The current place. `null` when it wasn't opened yet or is marked as not read.
    #[schema(value_type = Option<Position>, required)]
    position: Option<domain::Position>,
    /// The current place as a share of the whole, from 0 to 1.
    #[schema(value_type = Option<f64>, required, minimum = 0, maximum = 1)]
    fraction: Option<Fraction>,
    /// Whether it is read. Reading it again doesn't change this.
    is_read: bool,
    /// How many times it was read to the end, as far as the history knows.
    times_read: u32,
    /// When it was last read to the end, as far as the history knows.
    #[schema(required, value_type = Option<String>, format = DateTime)]
    last_finished_at: Option<Moment>,
    /// The time of the report that this comes from.
    #[schema(required, value_type = Option<String>, format = DateTime)]
    updated_at: Option<Moment>,
}

impl From<bayun_storage::Progress> for ReadingProgress {
    fn from(progress: bayun_storage::Progress) -> Self {
        let (position, fraction) = progress.place.unzip();
        Self {
            position,
            fraction,
            is_read: progress.is_read,
            times_read: progress.times_read,
            last_finished_at: progress.last_finished_at.map(Moment),
            updated_at: progress.updated_at.map(Moment),
        }
    }
}

/// Where the person was.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct Report {
    /// The place. With two pages on the screen, the later one.
    position: Position,
    /// When the person was there.
    read_at: Moment,
}

/// One reading from the start to the end.
#[derive(Serialize, ToSchema)]
pub(crate) struct Reading {
    /// The ID of the reading.
    id: Id,
    /// When it began.
    started_at: Moment,
    /// When the person got to the end. `null` when that didn't happen.
    #[schema(required, value_type = Option<String>, format = DateTime)]
    finished_at: Option<Moment>,
    /// Whether it still goes on. One that doesn't and has no `finished_at` was left
    /// unfinished.
    is_open: bool,
}

impl From<ReadingRun> for Reading {
    fn from(run: ReadingRun) -> Self {
        Self {
            id: Id(run.id.0),
            started_at: Moment(run.started_at),
            finished_at: run.finished_at.map(Moment),
            is_open: run.finished_at.is_none() && run.abandoned_at.is_none(),
        }
    }
}

/// A reading to begin.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct StartReading {
    /// When the person asked for it.
    started_at: Moment,
}

/// An identifier that a client chooses.
#[derive(Deserialize, ToSchema)]
#[serde(try_from = "String")]
#[schema(value_type = String, min_length = 1, max_length = 100, example = "01JG3Z8Q6T")]
pub(crate) struct ClientId(String);

impl TryFrom<String> for ClientId {
    type Error = &'static str;

    fn try_from(id: String) -> Result<Self, Self::Error> {
        match id.chars().count() {
            1..=100 => Ok(Self(id)),
            _ => Err("client_id has to have from 1 to 100 characters"),
        }
    }
}

/// One sitting.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct Session {
    /// Chosen by the client and different for every session of the profile, so that the
    /// same one sent again isn't saved twice.
    client_id: ClientId,
    /// When it began. The client leaves out long breaks.
    started_at: Moment,
    /// When it ended.
    ended_at: Moment,
    /// The place at the start.
    start_position: Position,
    /// The place at the end.
    end_position: Position,
}

/// When something was marked.
#[derive(Deserialize, IntoParams)]
#[serde(deny_unknown_fields)]
#[into_params(parameter_in = Query)]
pub(crate) struct MarkQuery {
    /// When the person marked it.
    #[param(value_type = String, format = DateTime, example = "2026-12-27T01:55:08.123Z")]
    marked_at: Moment,
}

/// Get progress
///
/// Sends where the profile is. For a comic that wasn't opened yet the place is `null`.
#[utoipa::path(
    get,
    path = "/api/v1/renditions/{id}/progress",
    tag = "reading",
    params(
        ("id" = String, Path, description = "The ID of the rendition"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The progress", body = ReadingProgress),
        (status = 400, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such rendition, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn progress(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
) -> Result<Json<ReadingProgress>, Problem> {
    let rendition = RenditionId(id);
    page_count(&app, profile, rendition).await?;
    current(&app, profile, rendition).await.map(Json)
}

/// Save progress
///
/// The latest `read_at` wins, so an older report doesn't move the place. The last page
/// finishes a reading, also in an older report. After that, going back to the first 10% and
/// then past 25% begins a new one. The answer is the current progress.
#[utoipa::path(
    put,
    path = "/api/v1/renditions/{id}/progress",
    request_body(content = Report, description = "Where the person was"),
    tag = "reading",
    params(
        ("id" = String, Path, description = "The ID of the rendition"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The current progress", body = ReadingProgress),
        (status = 400, description = "A field is missing, unknown or wrong, there is no such page, the time is more than 5 minutes ahead, or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such rendition, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn save_progress(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
    request::Json(body): request::Json<Report>,
) -> Result<Json<ReadingProgress>, Problem> {
    let rendition = RenditionId(id);
    let pages = page_count(&app, profile, rendition).await?;
    let report = PlaceReport {
        position: body.position.into(),
        fraction: share(body.position, pages, "position")?,
        at: body.read_at.not_ahead("read_at")?.0,
    };
    app.database
        .save_progress(profile, rendition, &report)
        .await?;
    current(&app, profile, rendition).await.map(Json)
}

/// Mark as not read
///
/// Forgets the place and ends an open reading as unfinished. The history stays. Nothing
/// happens when the profile read something after `marked_at`. The answer is the current
/// progress.
#[utoipa::path(
    delete,
    path = "/api/v1/renditions/{id}/progress",
    tag = "reading",
    params(
        ("id" = String, Path, description = "The ID of the rendition"),
        MarkQuery,
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The current progress", body = ReadingProgress),
        (status = 400, description = "The time is missing, wrong or more than 5 minutes ahead, or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such rendition, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn mark_unread(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
    Query(query): Query<MarkQuery>,
) -> Result<Json<ReadingProgress>, Problem> {
    let rendition = RenditionId(id);
    page_count(&app, profile, rendition).await?;
    let at = query.marked_at.not_ahead("marked_at")?.0;
    app.database.mark_unread(profile, rendition, at).await?;
    current(&app, profile, rendition).await.map(Json)
}

/// List readings
///
/// Sends every reading of a rendition by the profile, the oldest first. Nobody else can
/// see them.
#[utoipa::path(
    get,
    path = "/api/v1/renditions/{id}/readings",
    tag = "reading",
    params(
        ("id" = String, Path, description = "The ID of the rendition"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "All readings in one part", body = Page<Reading>),
        (status = 400, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such rendition, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn readings(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
) -> Result<Json<Page<Reading>>, Problem> {
    let rendition = RenditionId(id);
    page_count(&app, profile, rendition).await?;
    let runs = app.database.runs(profile, rendition).await?;
    Ok(Json(Page {
        items: runs.into_iter().map(Into::into).collect(),
        next_cursor: None,
    }))
}

/// Begin a reading
///
/// For a button such as "Read again". The place moves to the first page, and an open
/// reading ends as unfinished. Sending the same request again changes nothing, and neither
/// does one older than the current place. The answer is the current progress.
#[utoipa::path(
    post,
    path = "/api/v1/renditions/{id}/readings",
    request_body(content = StartReading, description = "The reading"),
    tag = "reading",
    params(
        ("id" = String, Path, description = "The ID of the rendition"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The current progress", body = ReadingProgress),
        (status = 400, description = "A field is missing, unknown or wrong, the time is more than 5 minutes ahead, the rendition has no pages, or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such rendition, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn start_reading(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
    request::Json(body): request::Json<StartReading>,
) -> Result<Json<ReadingProgress>, Problem> {
    let rendition = RenditionId(id);
    let pages = page_count(&app, profile, rendition).await?;
    let position = Position {
        kind: PositionKind::Page,
        index: 0,
    };
    let first = PlaceReport {
        position: position.into(),
        fraction: share(position, pages, "id")?,
        at: body.started_at.not_ahead("started_at")?.0,
    };
    app.database
        .start_reading(profile, rendition, &first)
        .await?;
    current(&app, profile, rendition).await.map(Json)
}

/// Save a session
///
/// Saves one sitting for the history. It doesn't move the place and doesn't begin a
/// reading. Nothing is saved when the profile has its history turned off.
#[utoipa::path(
    post,
    path = "/api/v1/renditions/{id}/sessions",
    request_body(content = Session, description = "The session"),
    tag = "reading",
    params(
        ("id" = String, Path, description = "The ID of the rendition"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 204, description = "The session is saved, or was saved before"),
        (status = 400, description = "A field is missing, unknown or wrong, there is no such page, it ends before it begins or more than 5 minutes ahead, or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such rendition, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn save_session(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
    request::Json(body): request::Json<Session>,
) -> Result<StatusCode, Problem> {
    let rendition = RenditionId(id);
    let pages = page_count(&app, profile, rendition).await?;
    if body.ended_at.0 < body.started_at.0 {
        return Err(Problem::invalid_request(
            "ended_at: it is before started_at",
        ));
    }
    let session = ReadingSession {
        client_id: body.client_id.0,
        started_at: body.started_at.not_ahead("started_at")?.0,
        ended_at: body.ended_at.not_ahead("ended_at")?.0,
        start_fraction: share(body.start_position, pages, "start_position")?,
        end_fraction: share(body.end_position, pages, "end_position")?,
    };
    app.database
        .add_session(profile, rendition, &session)
        .await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Delete a reading
///
/// Deletes it with its sessions. This can't be undone. When it was the only finished one,
/// the comic isn't read any more, and a place on the last page is forgotten.
#[utoipa::path(
    delete,
    path = "/api/v1/readings/{id}",
    tag = "reading",
    params(
        ("id" = String, Path, description = "The ID of the reading"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 204, description = "The reading is deleted"),
        (status = 400, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "The profile has no such reading", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn delete_reading(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
) -> Result<StatusCode, Problem> {
    let existed = app.database.delete_run(profile, RunId(id)).await?;
    existed
        .then_some(StatusCode::NO_CONTENT)
        .ok_or_else(Problem::not_found)
}

/// Delete the history
///
/// Deletes all readings and sessions of the profile. This can't be undone. Places stay,
/// and what is read stays read.
#[utoipa::path(
    delete,
    path = "/api/v1/readings",
    tag = "reading",
    params(
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 204, description = "The history is deleted"),
        (status = 400, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn delete_history(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
) -> Result<StatusCode, Problem> {
    app.database.delete_history(profile).await?;
    Ok(StatusCode::NO_CONTENT)
}

/// The progress that every answer with a rendition has.
pub(crate) async fn current(
    app: &App,
    profile: ProfileId,
    rendition: RenditionId,
) -> Result<ReadingProgress, Problem> {
    let progress = app.database.progress(profile, rendition).await?;
    Ok(progress.into())
}

/// How many pages a rendition has, if the profile can read it.
async fn page_count(app: &App, profile: ProfileId, rendition: RenditionId) -> Result<u32, Problem> {
    let count = app
        .database
        .page_count_visible_to(profile, rendition)
        .await?;
    count.ok_or_else(Problem::not_found)
}

impl From<Position> for domain::Position {
    fn from(position: Position) -> Self {
        match position.kind {
            PositionKind::Page => Self::Page {
                index: position.index,
            },
        }
    }
}

/// The share of the whole after reading this page. The server works it out, so that it is
/// the same for every client.
fn share(position: Position, pages: u32, field: &str) -> Result<Fraction, Problem> {
    let index = position.index;
    if index >= pages {
        let detail = format!("{field}: the rendition has {pages} pages");
        return Err(Problem::invalid_request(detail));
    }
    let share = (f64::from(index) + 1.0) / f64::from(pages);
    Fraction::try_from(share).map_err(|error| Problem::internal(&error))
}
