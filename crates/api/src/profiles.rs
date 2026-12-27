// SPDX-License-Identifier: AGPL-3.0-only

use std::sync::Arc;

use axum::{Json, extract::State, http::StatusCode};
use bayun_storage::{ProfileChange, ProfileId, UserId};
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;

use crate::{
    App,
    accounts::library_ids,
    list::{Page, Part},
    problem::Problem,
    request::{self, PathId, Query, WholeAccount},
    values::{Id, Name, not_null},
};

/// A person who reads.
#[derive(Serialize, ToSchema)]
pub(crate) struct Profile {
    /// The ID to send in `X-Profile-Id`.
    id: Id,
    /// The name, unique in the account.
    name: String,
    /// The libraries that the profile can read.
    library_ids: Vec<Id>,
    /// Whether its history of reading is saved.
    saves_history: bool,
}

impl From<bayun_storage::Profile> for Profile {
    fn from(profile: bayun_storage::Profile) -> Self {
        Self {
            id: Id(profile.id.0),
            name: profile.name,
            library_ids: profile.libraries.iter().map(|id| Id(id.0)).collect(),
            saves_history: profile.saves_history,
        }
    }
}

/// A profile to add.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct AddProfile {
    /// The name, unique in the account.
    name: Name,
    /// The libraries that the profile can read, all from the account. None by default.
    #[serde(default)]
    library_ids: Vec<Id>,
}

/// What to change in a profile. A field that is left out stays as it was.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct ChangeProfile {
    /// The name, unique in the account.
    #[serde(default, deserialize_with = "not_null")]
    #[schema(nullable = false)]
    name: Option<Name>,
    /// All libraries that the profile can read from now on, all from the account.
    #[serde(default, deserialize_with = "not_null")]
    #[schema(nullable = false)]
    library_ids: Option<Vec<Id>>,
    /// Whether its history of reading is saved from now on. What was saved earlier stays
    /// until it is deleted.
    #[serde(default, deserialize_with = "not_null")]
    #[schema(nullable = false)]
    saves_history: Option<bool>,
}

/// List profiles
///
/// Sends the profiles of the account, the oldest first.
#[utoipa::path(
    get,
    path = "/api/v1/profiles",
    tag = "account",
    params(Part),
    responses(
        (status = 200, description = "Profiles of the account", body = Page<Profile>),
        (status = 400, description = "A parameter is unknown or wrong", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only one profile", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn profiles(
    State(app): State<Arc<App>>,
    WholeAccount(account): WholeAccount,
    Query(part): Query<Part>,
) -> Result<Json<Page<Profile>>, Problem> {
    let after = part.cursor.map(|Id(id)| ProfileId(id));
    let profiles = app
        .database
        .profiles(account.user, after, part.limit.0 + 1)
        .await?;
    let profiles = profiles.into_iter().map(Profile::from).collect();
    Ok(Json(Page::new(profiles, part.limit, |profile| {
        profile.id.0.to_string()
    })))
}

/// Add a profile
#[utoipa::path(
    post,
    path = "/api/v1/profiles",
    request_body(content = AddProfile, description = "The profile"),
    tag = "account",
    responses(
        (status = 201, description = "The profile is added", body = Profile),
        (status = 400, description = "A field is missing, unknown or wrong, or the account can't use a library", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only one profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 409, description = "Another profile of the account has the name", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn add_profile(
    State(app): State<Arc<App>>,
    WholeAccount(account): WholeAccount,
    request::Json(body): request::Json<AddProfile>,
) -> Result<(StatusCode, Json<Profile>), Problem> {
    let libraries = library_ids(&body.library_ids);
    let id = app
        .database
        .add_profile(account.user, &body.name.0, &libraries)
        .await?;
    Ok((StatusCode::CREATED, profile(&app, account.user, id).await?))
}

/// Change a profile
#[utoipa::path(
    patch,
    path = "/api/v1/profiles/{id}",
    request_body(content = ChangeProfile, description = "What to change"),
    tag = "account",
    params(("id" = String, Path, description = "The ID of the profile")),
    responses(
        (status = 200, description = "The changed profile", body = Profile),
        (status = 400, description = "A field is unknown or wrong, or the account can't use a library", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only one profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 409, description = "Another profile of the account has the name", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn change_profile(
    State(app): State<Arc<App>>,
    WholeAccount(account): WholeAccount,
    PathId(id): PathId,
    request::Json(body): request::Json<ChangeProfile>,
) -> Result<Json<Profile>, Problem> {
    let change = ProfileChange {
        name: body.name.map(|Name(name)| name),
        libraries: body.library_ids.as_deref().map(library_ids),
        saves_history: body.saves_history,
    };
    // When the account has no such profile, reading it below says so.
    app.database
        .change_profile(account.user, ProfileId(id), &change)
        .await?;
    profile(&app, account.user, ProfileId(id)).await
}

/// Delete a profile
///
/// Deletes it with its progress and history. This can't be undone. Devices limited to it
/// are disconnected.
#[utoipa::path(
    delete,
    path = "/api/v1/profiles/{id}",
    tag = "account",
    params(("id" = String, Path, description = "The ID of the profile")),
    responses(
        (status = 204, description = "The profile is deleted"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only one profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 409, description = "This is the last profile of the account", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn delete_profile(
    State(app): State<Arc<App>>,
    WholeAccount(account): WholeAccount,
    PathId(id): PathId,
) -> Result<StatusCode, Problem> {
    let existed = app
        .database
        .delete_profile(account.user, ProfileId(id))
        .await?;
    existed
        .then_some(StatusCode::NO_CONTENT)
        .ok_or_else(Problem::not_found)
}

async fn profile(app: &App, user: UserId, id: ProfileId) -> Result<Json<Profile>, Problem> {
    let profile = app.database.profile(user, id).await?;
    profile
        .map(|profile| Json(profile.into()))
        .ok_or_else(Problem::not_found)
}
