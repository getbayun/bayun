// SPDX-License-Identifier: AGPL-3.0-only

//! What the server does in the background (ADR-0073).

use std::sync::Arc;

use axum::{Json, extract::State, http::StatusCode};
use bayun_scanner::{ActiveJob, ActiveState};
use bayun_storage::{FinishedJob, FinishedWork, JobFilter, JobId, LibraryId, ScanCounts};
use jiff::ZonedDateTime;
use serde::{Deserialize, Serialize};
use utoipa::{IntoParams, ToSchema};

use crate::{
    App,
    list::{Limit, Page},
    problem::Problem,
    request::{Administrator, PathId, Query},
    values::{Id, Moment},
};

/// What a job does.
#[derive(Serialize, ToSchema)]
#[serde(rename_all = "snake_case")]
pub(crate) enum JobKind {
    /// Looks for changes in a library.
    Scan,
    /// Makes the daily copy of the database.
    Backup,
}

/// How far a job is.
#[derive(Clone, Copy, PartialEq, Eq, Serialize, Deserialize, ToSchema)]
#[serde(rename_all = "snake_case")]
pub(crate) enum JobState {
    Running,
    Waiting,
    Planned,
    Finished,
}

/// One piece of work in the background.
#[derive(Serialize, ToSchema)]
pub(crate) struct Job {
    /// The ID of a finished job. `null` before that.
    #[schema(required)]
    id: Option<Id>,
    /// What it does. New kinds can come later.
    kind: JobKind,
    /// How far it is.
    state: JobState,
    /// The library it belongs to. `null` means the whole server.
    #[schema(required)]
    library_id: Option<Id>,
    /// The scanned folder inside the library. Empty for the whole library.
    #[schema(required)]
    folder: Option<String>,
    /// When a planned job should start.
    #[schema(required, value_type = Option<String>, format = DateTime)]
    starts_at: Option<Moment>,
    /// When it started.
    #[schema(required, value_type = Option<String>, format = DateTime)]
    started_at: Option<Moment>,
    /// When it ended.
    #[schema(required, value_type = Option<String>, format = DateTime)]
    ended_at: Option<Moment>,
    /// How much a running job has done.
    #[schema(required)]
    progress: Option<Progress>,
    /// What a finished job did. A backup has no files, so all its numbers are 0.
    #[schema(required)]
    result: Option<JobResult>,
}

/// How much a running job has done.
#[derive(Serialize, ToSchema)]
pub(crate) struct Progress {
    /// Files that it has checked.
    files_checked: usize,
    /// All files that it has to check. `null` while it is still looking for them.
    #[schema(required)]
    files_total: Option<usize>,
}

/// What a finished job did.
#[derive(Serialize, ToSchema)]
pub(crate) struct JobResult {
    /// Why it failed: `folder_unavailable`, `folder_empty` or `internal`, and for
    /// a backup also `disk_full`. New ones can come later. `null` means that it succeeded.
    #[schema(required)]
    error: Option<String>,
    /// New files.
    files_added: i64,
    /// Files with new contents in the same place.
    files_changed: i64,
    /// Files found in a new place.
    files_moved: i64,
    /// Files that were missing and are back.
    files_returned: i64,
    /// Files that are gone.
    files_missing: i64,
    /// CBR files, which the server doesn't open.
    files_skipped: i64,
    /// Files and folders that needed attention after it.
    needs_attention: i64,
}

impl From<ActiveJob> for Job {
    fn from(job: ActiveJob) -> Self {
        let (mut starts_at, mut started_at, mut progress) = (None, None, None);
        let state = match job.state {
            ActiveState::Running {
                started_at: started,
                checked,
                total,
            } => {
                started_at = Some(Moment(started));
                progress = Some(Progress {
                    files_checked: checked,
                    files_total: total,
                });
                JobState::Running
            }
            ActiveState::Waiting { .. } => JobState::Waiting,
            ActiveState::Planned { starts_at: starts } => {
                starts_at = Some(Moment(starts));
                JobState::Planned
            }
        };
        Self {
            id: None,
            kind: JobKind::Scan,
            state,
            library_id: Some(Id(job.library.0)),
            folder: Some(job.folder),
            starts_at,
            started_at,
            ended_at: None,
            progress,
            result: None,
        }
    }
}

impl From<FinishedJob> for Job {
    fn from(FinishedJob { id, work }: FinishedJob) -> Self {
        let (kind, library, folder) = match &work {
            FinishedWork::Scan(scan) => {
                let folder = Some(scan.folder.clone());
                (JobKind::Scan, Some(Id(scan.library.0)), folder)
            }
            FinishedWork::Backup(_) => (JobKind::Backup, None, None),
        };
        let (started_at, ended_at, error, counts) = match work {
            FinishedWork::Scan(scan) => (scan.started_at, scan.ended_at, scan.error, scan.counts),
            FinishedWork::Backup(backup) => (
                backup.started_at,
                backup.ended_at,
                backup.error,
                ScanCounts::default(),
            ),
        };
        Self {
            id: Some(Id(id.0)),
            kind,
            state: JobState::Finished,
            library_id: library,
            folder,
            starts_at: None,
            started_at: Some(Moment(started_at)),
            ended_at: Some(Moment(ended_at)),
            progress: None,
            result: Some(JobResult {
                error,
                files_added: counts.added,
                files_changed: counts.changed,
                files_moved: counts.moved,
                files_returned: counts.returned,
                files_missing: counts.missing,
                files_skipped: counts.skipped_cbr,
                needs_attention: counts.problems,
            }),
        }
    }
}

/// Which jobs to send.
#[derive(Deserialize, IntoParams)]
#[serde(deny_unknown_fields)]
#[into_params(parameter_in = Query)]
pub(crate) struct JobsQuery {
    /// Only jobs in this state.
    #[param(inline)]
    state: Option<JobState>,
    /// Only jobs of this library.
    #[param(value_type = Option<String>)]
    library_id: Option<Id>,
    /// Only finished jobs that failed or left files that need attention.
    #[serde(default)]
    #[param(required = false)]
    needs_attention: bool,
    /// The largest number of jobs to send.
    #[serde(default)]
    #[param(inline, required = false)]
    limit: Limit,
    /// `next_cursor` from the previous part.
    #[param(value_type = Option<String>)]
    cursor: Option<Cursor>,
}

/// Where the next part of the list starts. Jobs that haven't finished have no ID, so
/// they are counted.
#[derive(Clone, Copy, Deserialize)]
#[serde(try_from = "String")]
enum Cursor {
    Active(usize),
    Finished(JobId),
}

impl TryFrom<String> for Cursor {
    type Error = &'static str;

    fn try_from(text: String) -> Result<Self, Self::Error> {
        let cursor = match text.strip_prefix("active-") {
            Some(skipped) => skipped.parse().map(Self::Active),
            None => text.parse().map(|id| Self::Finished(JobId(id))),
        };
        cursor.map_err(|_| "not a cursor of this list")
    }
}

/// List jobs
///
/// Sends what the server does in the background: jobs that run, wait or are planned,
/// and then the finished ones, the latest first.
#[utoipa::path(
    get,
    path = "/api/v1/admin/jobs",
    tag = "administration",
    params(JobsQuery),
    responses(
        (status = 200, description = "Jobs", body = Page<Job>),
        (status = 400, description = "A parameter is unknown or wrong", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn jobs(
    State(app): State<Arc<App>>,
    _: Administrator,
    Query(query): Query<JobsQuery>,
) -> Result<Json<Page<Job>>, Problem> {
    let limit = query.limit.0 as usize;
    let library = query.library_id.map(|Id(id)| LibraryId(id));
    let is_wanted = |state| query.state.is_none_or(|wanted| wanted == state);

    let (skipped, before) = match query.cursor {
        None => (0, None),
        Some(Cursor::Active(skipped)) => (skipped, None),
        Some(Cursor::Finished(id)) => (usize::MAX, Some(id)),
    };
    let mut active = Vec::new();
    if !query.needs_attention {
        active = app.scans.active_jobs();
        active.retain(|job| library.is_none_or(|library| library == job.library));
    }
    let active = active.into_iter().map(Job::from);
    let active = active.filter(|job| is_wanted(job.state)).skip(skipped);
    // One more than the limit shows whether there is a next part.
    let mut jobs: Vec<_> = active.take(limit + 1).collect();
    let active = jobs.len();
    if active <= limit && is_wanted(JobState::Finished) {
        let filter = JobFilter {
            library,
            needs_attention: query.needs_attention,
            before,
        };
        let rest = query.limit.0 + 1 - u32::try_from(active).unwrap_or(u32::MAX);
        let finished = app.database.finished_jobs(filter, rest).await?;
        jobs.extend(finished.into_iter().map(Job::from));
    }

    let has_next = jobs.len() > limit;
    jobs.truncate(limit);
    let last = jobs.last().filter(|_| has_next);
    let next_cursor = last.map(|job| match job.id {
        Some(Id(id)) => id.to_string(),
        None => format!("active-{}", skipped + limit),
    });
    Ok(Json(Page {
        items: jobs,
        next_cursor,
    }))
}

/// Scan a library
///
/// Asks for a full scan. It joins one that already waits. The list of jobs shows how far
/// it is.
#[utoipa::path(
    post,
    path = "/api/v1/admin/libraries/{id}/scans",
    tag = "administration",
    params(("id" = String, Path, description = "The ID of the library")),
    responses(
        (status = 202, description = "The scan waits for its turn"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such library", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn scan(
    State(app): State<Arc<App>>,
    _: Administrator,
    PathId(id): PathId,
) -> Result<StatusCode, Problem> {
    let library = app.database.library(LibraryId(id)).await?;
    let library = library.ok_or_else(Problem::not_found)?;
    app.scans.request(library.id);
    Ok(StatusCode::ACCEPTED)
}

/// A file or folder that needs attention.
#[derive(Serialize, ToSchema)]
pub(crate) struct FileProblem {
    /// The path inside the library. Empty for its folder.
    path: String,
    /// What is wrong: `unreadable`, `name_not_unicode`, `still_changing`, `damaged`,
    /// `password`, `metadata`, `replaced`, `no_chapter_marker` or `same_number`. A comic
    /// that can be read, but has no thumbnail, has `cover_unsupported`, `cover_too_large`,
    /// `cover_damaged` or `cover_crashed`, which means that its cover stopped the server
    /// twice. New ones can come later.
    #[schema(example = "damaged")]
    problem: String,
    /// The path of the other file for `replaced` and `same_number`, otherwise the cause
    /// in English.
    #[schema(required)]
    detail: Option<String>,
}

/// Which part of the list of problems to send.
#[derive(Deserialize, IntoParams)]
#[serde(deny_unknown_fields)]
#[into_params(parameter_in = Query)]
pub(crate) struct ProblemsQuery {
    /// The largest number of problems to send.
    #[serde(default)]
    #[param(inline, required = false)]
    limit: Limit,
    /// `next_cursor` from the previous part.
    cursor: Option<String>,
}

/// List files that need attention
///
/// Sends the present problems of a library by path, not those of one scan.
#[utoipa::path(
    get,
    path = "/api/v1/admin/libraries/{id}/problems",
    tag = "administration",
    params(
        ("id" = String, Path, description = "The ID of the library"),
        ProblemsQuery,
    ),
    responses(
        (status = 200, description = "Files that need attention", body = Page<FileProblem>),
        (status = 400, description = "A parameter is unknown or wrong", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such library", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn problems(
    State(app): State<Arc<App>>,
    _: Administrator,
    PathId(id): PathId,
    Query(query): Query<ProblemsQuery>,
) -> Result<Json<Page<FileProblem>>, Problem> {
    // The name of a problem has no slash, so the path is everything after the first one.
    let after = match query.cursor.as_deref().map(|cursor| cursor.split_once('/')) {
        None => None,
        Some(Some((problem, path))) => Some((path, problem)),
        Some(None) => return Err(Problem::invalid_request("cursor: not from this list")),
    };
    let library = app.database.library(LibraryId(id)).await?;
    let library = library.ok_or_else(Problem::not_found)?;
    let problems = app
        .database
        .file_problems(library.id, after, query.limit.0 + 1)
        .await?;
    let problems = problems.into_iter().map(|problem| FileProblem {
        path: problem.relative_path,
        problem: problem.problem,
        detail: problem.detail,
    });
    Ok(Json(Page::new(problems.collect(), query.limit, |last| {
        format!("{}/{}", last.problem, last.path)
    })))
}

/// How the server is set up.
#[derive(Serialize, ToSchema)]
pub(crate) struct Server {
    /// The time zone of quiet hours. `null` when the system doesn't name it.
    #[schema(required, example = "Europe/Warsaw")]
    time_zone: Option<String>,
    /// How far its clock is from UTC now.
    #[schema(example = "+01:00")]
    utc_offset: String,
    /// How many bytes the thumbnails take in the cache folder.
    thumbnail_bytes: i64,
}

/// Get the server's settings
///
/// Sends what the server takes from its system, and the size of its cache.
#[utoipa::path(
    get,
    path = "/api/v1/admin/server",
    tag = "administration",
    responses(
        (status = 200, description = "The settings", body = Server),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn server(
    State(app): State<Arc<App>>,
    _: Administrator,
) -> Result<Json<Server>, Problem> {
    let now = ZonedDateTime::now();
    Ok(Json(Server {
        time_zone: now.time_zone().iana_name().map(Into::into),
        utc_offset: now.strftime("%:z").to_string(),
        thumbnail_bytes: app.database.cover_bytes().await?,
    }))
}
