// SPDX-License-Identifier: AGPL-3.0-only

use std::sync::Arc;

use axum::{
    Json,
    extract::State,
    http::{HeaderMap, StatusCode},
    response::IntoResponse,
};
use bayun_storage::{AccountChange, LibraryId, UserId};
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;

use crate::{
    App,
    cookie::TokenCookie,
    libraries::Library,
    list::{Page, Part},
    problem::Problem,
    request::{self, Administrator, PathId, Query, WholeAccount},
    secrets::{PasswordError, hash_password},
    values::{Id, Login, not_null},
};

/// The account of the device.
#[derive(Serialize, ToSchema)]
pub(crate) struct OwnAccount {
    /// The ID of the account.
    id: Id,
    /// The name for signing in.
    login: String,
    /// Whether the account can manage the server.
    is_admin: bool,
    /// The libraries that the profiles of the account can get.
    libraries: Vec<Library>,
}

/// An account and what it can use.
#[derive(Serialize, ToSchema)]
pub(crate) struct Account {
    /// The ID of the account.
    id: Id,
    /// The name for signing in.
    login: String,
    /// Whether the account can manage the server.
    is_admin: bool,
    /// The libraries that the profiles of the account can get.
    library_ids: Vec<Id>,
}

impl From<bayun_storage::Account> for Account {
    fn from(account: bayun_storage::Account) -> Self {
        Self {
            id: Id(account.id.0),
            login: account.login,
            is_admin: account.is_admin,
            library_ids: account.libraries.iter().map(|id| Id(id.0)).collect(),
        }
    }
}

/// An account to add.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct AddAccount {
    /// The name for signing in.
    login: Login,
    /// The password.
    #[schema(format = Password, min_length = 8)]
    password: String,
    /// Whether the account can manage the server.
    #[serde(default)]
    is_admin: bool,
    /// The libraries that the profiles of the account can get. None by default.
    #[serde(default)]
    library_ids: Vec<Id>,
}

/// What to change in an account. A field that is left out stays as it was.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct ChangeAccount {
    /// The name for signing in.
    #[serde(default, deserialize_with = "not_null")]
    #[schema(nullable = false)]
    login: Option<Login>,
    /// Whether the account can manage the server.
    #[serde(default, deserialize_with = "not_null")]
    #[schema(nullable = false)]
    is_admin: Option<bool>,
    /// All libraries that the profiles of the account can get from now on. The profiles
    /// lose the others.
    #[serde(default, deserialize_with = "not_null")]
    #[schema(nullable = false)]
    library_ids: Option<Vec<Id>>,
}

/// Get the account
///
/// Sends the account of the device and the libraries that its profiles can get.
#[utoipa::path(
    get,
    path = "/api/v1/account",
    tag = "account",
    operation_id = "account",
    responses(
        (status = 200, description = "The account", body = OwnAccount),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only one profile", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn own_account(
    State(app): State<Arc<App>>,
    WholeAccount(account): WholeAccount,
    headers: HeaderMap,
) -> Result<impl IntoResponse, Problem> {
    let user = account.user;
    let account = app.database.account(user).await?;
    // It could be deleted a moment ago, and then the token doesn't work any more.
    let account = account.ok_or_else(Problem::unauthorized)?;
    let libraries = app.database.account_libraries(user).await?;
    let account = OwnAccount {
        id: Id(account.id.0),
        login: account.login,
        is_admin: account.is_admin,
        libraries: libraries.into_iter().map(Library::from).collect(),
    };
    // The web app asks for its account when it starts, so a used cookie never ends.
    // shortcut: a browser limited to one profile signs in again after 400 days, renew
    // its cookie elsewhere when that matters
    let cookie = TokenCookie::read(&headers).map(|cookie| [cookie.save()]);
    Ok((cookie, Json(account)))
}

/// List accounts
///
/// Sends all accounts, the oldest first.
#[utoipa::path(
    get,
    path = "/api/v1/admin/accounts",
    tag = "administration",
    params(Part),
    responses(
        (status = 200, description = "All accounts", body = Page<Account>),
        (status = 400, description = "A parameter is unknown or wrong", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn accounts(
    State(app): State<Arc<App>>,
    _: Administrator,
    Query(part): Query<Part>,
) -> Result<Json<Page<Account>>, Problem> {
    let after = part.cursor.map(|Id(id)| UserId(id));
    let accounts = app.database.accounts(after, part.limit.0 + 1).await?;
    let accounts = accounts.into_iter().map(Account::from).collect();
    Ok(Json(Page::new(accounts, part.limit, |account| {
        account.id.0.to_string()
    })))
}

/// Add an account
///
/// Its first profile gets the name of the login and no libraries.
#[utoipa::path(
    post,
    path = "/api/v1/admin/accounts",
    request_body(content = AddAccount, description = "The account"),
    tag = "administration",
    responses(
        (status = 201, description = "The account is added", body = Account),
        (status = 400, description = "A field is missing, unknown or wrong", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
        (status = 409, description = "Another account has the login", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn add_account(
    State(app): State<Arc<App>>,
    _: Administrator,
    request::Json(body): request::Json<AddAccount>,
) -> Result<(StatusCode, Json<Account>), Problem> {
    let hash = app.hash(move || hash_password(&body.password)).await?;
    let hash = hash.map_err(|error| match error {
        PasswordError::TooShort => Problem::invalid_request(format!("password: {error}")),
        PasswordError::Hash(_) => Problem::internal(&error),
    })?;
    let libraries = library_ids(&body.library_ids);
    let id = app
        .database
        .add_account(&body.login.0, &hash, body.is_admin, &libraries)
        .await?;
    Ok((StatusCode::CREATED, account(&app, id).await?))
}

/// Change an account
#[utoipa::path(
    patch,
    path = "/api/v1/admin/accounts/{id}",
    request_body(content = ChangeAccount, description = "What to change"),
    tag = "administration",
    params(("id" = String, Path, description = "The ID of the account")),
    responses(
        (status = 200, description = "The changed account", body = Account),
        (status = 400, description = "A field is unknown or wrong", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such account", body = Problem,
            content_type = "application/problem+json"),
        (status = 409, description = "Another account has the login, or this is the last administrator", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn change_account(
    State(app): State<Arc<App>>,
    _: Administrator,
    PathId(id): PathId,
    request::Json(body): request::Json<ChangeAccount>,
) -> Result<Json<Account>, Problem> {
    let change = AccountChange {
        login: body.login.map(|Login(login)| login),
        is_admin: body.is_admin,
        libraries: body.library_ids.as_deref().map(library_ids),
    };
    // When there is no such account, reading it below says so.
    app.database.change_account(UserId(id), &change).await?;
    account(&app, UserId(id)).await
}

/// Delete an account
///
/// Deletes it with its profiles, devices, progress and history. This can't be undone.
#[utoipa::path(
    delete,
    path = "/api/v1/admin/accounts/{id}",
    tag = "administration",
    params(("id" = String, Path, description = "The ID of the account")),
    responses(
        (status = 204, description = "The account is deleted"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such account", body = Problem,
            content_type = "application/problem+json"),
        (status = 409, description = "This is the last administrator", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn delete_account(
    State(app): State<Arc<App>>,
    _: Administrator,
    PathId(id): PathId,
) -> Result<StatusCode, Problem> {
    let existed = app.database.delete_account(UserId(id)).await?;
    existed
        .then_some(StatusCode::NO_CONTENT)
        .ok_or_else(Problem::not_found)
}

async fn account(app: &App, id: UserId) -> Result<Json<Account>, Problem> {
    let account = app.database.account(id).await?;
    account
        .map(|account| Json(account.into()))
        .ok_or_else(Problem::not_found)
}

pub(crate) fn library_ids(ids: &[Id]) -> Vec<LibraryId> {
    ids.iter().map(|&Id(id)| LibraryId(id)).collect()
}
