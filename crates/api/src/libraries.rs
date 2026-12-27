// SPDX-License-Identifier: AGPL-3.0-only

use std::{fs, path::Path, sync::Arc};

use axum::{Json, extract::State, http::StatusCode};
use bayun_storage::{LibraryChange, LibraryId, NewLibrary};
use serde::{Deserialize, Serialize};
use tokio::task::spawn_blocking;
use utoipa::ToSchema;

use crate::{
    App,
    list::{Page, Part},
    problem::Problem,
    request::{self, Administrator, PathId, Profile, Query},
    values::{Id, Kind, Name, QuietHours, ScanInterval, not_null, nullable},
};

/// A library that someone can read.
#[derive(Serialize, ToSchema)]
pub(crate) struct Library {
    /// The ID of the library.
    id: Id,
    /// The name given by an administrator.
    name: String,
}

impl From<bayun_storage::Library> for Library {
    fn from(library: bayun_storage::Library) -> Self {
        Self {
            id: Id(library.id.0),
            name: library.name,
        }
    }
}

/// A library and its settings.
#[derive(Serialize, ToSchema)]
pub(crate) struct LibrarySettings {
    /// The ID of the library.
    id: Id,
    /// The name shown to people.
    name: String,
    /// The full path of the folder on the server.
    #[schema(example = "/libraries/comics")]
    root_path: String,
    /// What a file holds when its format doesn't settle it.
    default_kind: Kind,
    /// Minutes between full scans.
    #[schema(value_type = ScanInterval)]
    scan_interval_minutes: u64,
    /// When a full scan that is due may start. `null` means at any time. New files are
    /// added at any time.
    #[schema(required)]
    quiet_hours: Option<QuietHours>,
}

impl From<bayun_storage::Library> for LibrarySettings {
    fn from(library: bayun_storage::Library) -> Self {
        Self {
            id: Id(library.id.0),
            name: library.name,
            root_path: library.root_path,
            default_kind: library.default_kind.into(),
            scan_interval_minutes: library.scan_interval.as_secs() / 60,
            quiet_hours: library.quiet_hours.map(Into::into),
        }
    }
}

/// A library to add.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct AddLibrary {
    /// The name shown to people.
    name: Name,
    /// The full path of a folder that the server can open. The server only reads it.
    #[schema(example = "/libraries/comics")]
    root_path: String,
    /// What a file holds when its format doesn't settle it.
    default_kind: Kind,
}

/// What to change in a library. A field that is left out stays as it was.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct ChangeLibrary {
    /// The name shown to people.
    #[serde(default, deserialize_with = "not_null")]
    #[schema(nullable = false)]
    name: Option<Name>,
    /// The new place of the same folder.
    #[serde(default, deserialize_with = "not_null")]
    #[schema(nullable = false, example = "/libraries/comics")]
    root_path: Option<String>,
    /// What a new file holds when its format doesn't settle it.
    #[serde(default, deserialize_with = "not_null")]
    #[schema(nullable = false)]
    default_kind: Option<Kind>,
    /// Minutes between full scans.
    #[serde(default, deserialize_with = "not_null")]
    #[schema(nullable = false)]
    scan_interval_minutes: Option<ScanInterval>,
    /// When a full scan that is due may start. `null` removes the limit.
    #[serde(default, deserialize_with = "nullable")]
    #[schema(value_type = Option<QuietHours>)]
    #[expect(clippy::option_option, reason = "null and a missing field differ")]
    quiet_hours: Option<Option<QuietHours>>,
}

/// List libraries of a profile
///
/// Sends the libraries that the profile can read, the oldest first.
#[utoipa::path(
    get,
    path = "/api/v1/libraries",
    tag = "library",
    params(
        Part,
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "Libraries of the profile", body = Page<Library>),
        (status = 400, description = "A parameter is wrong or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn libraries(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    Query(part): Query<Part>,
) -> Result<Json<Page<Library>>, Problem> {
    let after = part.cursor.map(|Id(id)| LibraryId(id));
    let libraries = app
        .database
        .libraries_visible_to(profile, after, part.limit.0 + 1)
        .await?;
    let libraries = libraries.into_iter().map(Library::from).collect();
    Ok(Json(Page::new(libraries, part.limit, |library| {
        library.id.0.to_string()
    })))
}

/// List all libraries
///
/// Sends every library with its settings, the oldest first.
#[utoipa::path(
    get,
    path = "/api/v1/admin/libraries",
    tag = "administration",
    params(Part),
    responses(
        (status = 200, description = "All libraries", body = Page<LibrarySettings>),
        (status = 400, description = "A parameter is unknown or wrong", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn all_libraries(
    State(app): State<Arc<App>>,
    _: Administrator,
    Query(part): Query<Part>,
) -> Result<Json<Page<LibrarySettings>>, Problem> {
    let after = part.cursor.map(|Id(id)| LibraryId(id));
    let libraries = app.database.libraries(after, part.limit.0 + 1).await?;
    let libraries = libraries.into_iter().map(LibrarySettings::from).collect();
    Ok(Json(Page::new(libraries, part.limit, |library| {
        library.id.0.to_string()
    })))
}

/// Add a library
///
/// Its first scan starts at once. Nobody can read it until an account and then a profile
/// get it.
#[utoipa::path(
    post,
    path = "/api/v1/admin/libraries",
    request_body(content = AddLibrary, description = "The library"),
    tag = "administration",
    responses(
        (status = 201, description = "The library is added", body = LibrarySettings),
        (status = 400, description = "A field is missing, unknown or wrong, or the server can't open the folder", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
        (status = 409, description = "Another library has the folder, one inside it or one around it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn add_library(
    State(app): State<Arc<App>>,
    _: Administrator,
    request::Json(body): request::Json<AddLibrary>,
) -> Result<(StatusCode, Json<LibrarySettings>), Problem> {
    let library = NewLibrary {
        name: body.name.0,
        root_path: folder(body.root_path).await?,
        default_kind: body.default_kind.into(),
    };
    let id = app.database.add_library(&library).await?;
    app.scans.refresh(id);
    Ok((StatusCode::CREATED, settings(&app, id).await?))
}

/// Change a library
#[utoipa::path(
    patch,
    path = "/api/v1/admin/libraries/{id}",
    request_body(content = ChangeLibrary, description = "What to change"),
    tag = "administration",
    params(("id" = String, Path, description = "The ID of the library")),
    responses(
        (status = 200, description = "The changed library", body = LibrarySettings),
        (status = 400, description = "A field is unknown or wrong, or the server can't open the folder", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such library", body = Problem,
            content_type = "application/problem+json"),
        (status = 409, description = "Another library has the folder, one inside it or one around it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn change_library(
    State(app): State<Arc<App>>,
    _: Administrator,
    PathId(id): PathId,
    request::Json(body): request::Json<ChangeLibrary>,
) -> Result<Json<LibrarySettings>, Problem> {
    let root_path = match body.root_path {
        Some(path) => Some(folder(path).await?),
        None => None,
    };
    let change = LibraryChange {
        name: body.name.map(|Name(name)| name),
        root_path,
        default_kind: body.default_kind.map(Kind::into),
        scan_interval_minutes: body.scan_interval_minutes.map(|interval| interval.0),
        quiet_hours: body
            .quiet_hours
            .map(|hours| hours.and_then(QuietHours::stored)),
    };
    // When there is no such library, reading it below says so.
    if app.database.change_library(LibraryId(id), &change).await? {
        app.scans.refresh(LibraryId(id));
    }
    settings(&app, LibraryId(id)).await
}

/// Remove a library
///
/// The server forgets the library. Its files stay on the disk, and so do progress and
/// history in the database.
#[utoipa::path(
    delete,
    path = "/api/v1/admin/libraries/{id}",
    tag = "administration",
    params(("id" = String, Path, description = "The ID of the library")),
    responses(
        (status = 204, description = "The library is removed"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such library", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn remove_library(
    State(app): State<Arc<App>>,
    _: Administrator,
    PathId(id): PathId,
) -> Result<StatusCode, Problem> {
    let existed = app.database.remove_library(LibraryId(id)).await?;
    app.scans.remove(LibraryId(id));
    existed
        .then_some(StatusCode::NO_CONTENT)
        .ok_or_else(Problem::not_found)
}

async fn settings(app: &App, id: LibraryId) -> Result<Json<LibrarySettings>, Problem> {
    let library = app.database.library(id).await?;
    library
        .map(|library| Json(library.into()))
        .ok_or_else(Problem::not_found)
}

/// The real path of a folder that the server can open. Without links, two libraries
/// can't share a folder under different paths.
async fn folder(path: String) -> Result<String, Problem> {
    if !Path::new(&path).is_absolute() {
        return Err(Problem::invalid_request("root_path: not a full path"));
    }
    let found = spawn_blocking(move || {
        let folder = fs::canonicalize(path).ok()?;
        fs::read_dir(&folder).ok()?;
        folder.into_os_string().into_string().ok()
    })
    .await
    .map_err(|error| Problem::internal(&error))?;
    found.ok_or_else(|| Problem::invalid_request("root_path: the server can't open this folder"))
}
