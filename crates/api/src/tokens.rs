// SPDX-License-Identifier: AGPL-3.0-only

use std::{sync::Arc, time::Instant};

use axum::{
    Json,
    extract::State,
    http::{HeaderMap, StatusCode, header},
    response::IntoResponse,
};
use bayun_storage::{ProfileId, TokenId, UnixMillis};
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;

use crate::{
    App,
    cookie::TokenCookie,
    list::{Page, Part},
    problem::Problem,
    request::{self, Account, Client, PathId, Query, WholeAccount},
    secrets::{hash_code, hash_secret, is_password, new_code, new_token},
    values::{Id, Moment, Name},
};

/// How long a pairing code works (ADR-0012).
const CODE_LIFETIME_MS: i64 = 10 * 60 * 1000;

/// A login and password that connect a device.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct SignIn {
    /// The login of the account.
    login: String,
    /// The password of the account.
    #[schema(format = Password)]
    password: String,
    /// The name of this device on the list of devices.
    device_name: Name,
    /// For the web app: the token comes only in a cookie, which scripts can't read.
    /// Requests that change something then need the header `X-Bayun-App: 1`.
    #[serde(default)]
    in_cookie: bool,
}

/// A one-time code that connects a device.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct Pairing {
    /// The code. Small letters, spaces and a missing dash are fine.
    #[schema(example = "K7QP-2M9X")]
    code: String,
    /// The same as when signing in.
    #[serde(default)]
    in_cookie: bool,
}

/// A new device and its token.
#[derive(Serialize, ToSchema)]
pub(crate) struct NewToken {
    /// Sent with every request as `Authorization: Bearer`. The server shows it only
    /// this once. `null` when it is in a cookie.
    #[schema(required)]
    token: Option<String>,
    /// The connected device.
    device: Device,
}

/// A device connected to an account.
#[derive(Serialize, ToSchema)]
pub(crate) struct Device {
    /// The ID that disconnects the device.
    id: Id,
    /// The name given by a person.
    #[serde(rename = "device_name")]
    name: String,
    /// The only profile the device can use. `null` means all profiles of the account.
    #[schema(required)]
    profile_id: Option<Id>,
    /// When the device was connected.
    created_at: Moment,
}

impl From<bayun_storage::Device> for Device {
    fn from(device: bayun_storage::Device) -> Self {
        Self {
            id: Id(device.id.0),
            name: device.name,
            profile_id: device.profile.map(|profile| Id(profile.0)),
            created_at: Moment(device.created_at),
        }
    }
}

/// What a new pairing code is for.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct NewPairingCode {
    /// The name of the new device on the list of devices.
    device_name: Name,
    /// The only profile the new device can use. Without it, the device can use all
    /// profiles of the account.
    profile_id: Option<Id>,
}

/// A one-time code for a new device.
#[derive(Serialize, ToSchema)]
pub(crate) struct PairingCode {
    /// The code to type or put in a link.
    #[schema(example = "K7QP-2M9X")]
    code: String,
    /// When the code stops working.
    expires_at: Moment,
}

/// Sign in
///
/// Connects a device with a login and password.
#[utoipa::path(
    post,
    path = "/api/v1/tokens",
    request_body(content = SignIn, description = "The account and the name of the device"),
    tag = "devices",
    operation_id = "sign_in",
    security(()),
    responses(
        (status = 201, description = "The device is connected", body = NewToken),
        (status = 400, description = "A field is missing, unknown or wrong", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "Wrong login or password", body = Problem,
            content_type = "application/problem+json"),
        (status = 429, description = "Too many attempts, `Retry-After` says how many seconds to wait", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn sign_in(
    State(app): State<Arc<App>>,
    Client(client): Client,
    headers: HeaderMap,
    request::Json(body): request::Json<SignIn>,
) -> Result<impl IntoResponse, Problem> {
    let attempts = &app.attempts;
    let wait = attempts.start(client, Instant::now());
    wait.map_err(Problem::too_many_attempts)?;

    let (user, hash) = app.database.password_hash(&body.login).await?.unzip();
    let is_right = app
        .hash(move || is_password(&body.password, hash.as_deref()))
        .await?
        .map_err(|error| Problem::internal(&error))?;
    let user = user
        .filter(|_| is_right)
        .ok_or_else(Problem::wrong_password)?;
    attempts.succeeded(client);

    let token = new_token()?;
    let device = app
        .database
        .add_device(
            user,
            &body.device_name.0,
            &hash_secret(&token),
            Moment::now().0,
        )
        .await?;
    let cookie = body.in_cookie.then_some(&headers);
    Ok(connected(token, device, cookie))
}

/// Pair a device
///
/// Connects a device with a one-time code from a device that is already connected.
#[utoipa::path(
    post,
    path = "/api/v1/tokens/pair",
    request_body(content = Pairing, description = "The code from the other device"),
    tag = "devices",
    security(()),
    responses(
        (status = 201, description = "The device is connected", body = NewToken),
        (status = 400, description = "A field is missing, unknown or wrong", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "The code is wrong, used or expired", body = Problem,
            content_type = "application/problem+json"),
        (status = 429, description = "Too many attempts, `Retry-After` says how many seconds to wait", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn pair(
    State(app): State<Arc<App>>,
    Client(client): Client,
    headers: HeaderMap,
    request::Json(body): request::Json<Pairing>,
) -> Result<impl IntoResponse, Problem> {
    let wait = app.attempts.start(client, Instant::now());
    wait.map_err(Problem::too_many_attempts)?;

    let token = new_token()?;
    let device = app
        .database
        .use_pairing_code(
            &hash_code(&body.code),
            &hash_secret(&token),
            Moment::now().0,
        )
        .await?
        .ok_or_else(Problem::wrong_code)?;
    app.attempts.succeeded(client);
    let cookie = body.in_cookie.then_some(&headers);
    Ok(connected(token, device, cookie))
}

/// List devices
///
/// Sends the connected devices of the account, the oldest first.
#[utoipa::path(
    get,
    path = "/api/v1/tokens",
    tag = "devices",
    params(Part),
    responses(
        (status = 200, description = "Connected devices", body = Page<Device>),
        (status = 400, description = "A parameter is unknown or wrong", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only one profile", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn devices(
    State(app): State<Arc<App>>,
    WholeAccount(account): WholeAccount,
    Query(query): Query<Part>,
) -> Result<Json<Page<Device>>, Problem> {
    let after = query.cursor.map(|Id(id)| TokenId(id));
    let devices = app
        .database
        .devices(account.user, after, query.limit.0 + 1)
        .await?;
    let devices = devices.into_iter().map(Device::from).collect();
    Ok(Json(Page::new(devices, query.limit, |device| {
        device.id.0.to_string()
    })))
}

/// Disconnect a device
///
/// Its token stops working at once, and so do unused pairing codes of the
/// account. A device that can use only one profile can disconnect only itself.
#[utoipa::path(
    delete,
    path = "/api/v1/tokens/{id}",
    tag = "devices",
    params(("id" = String, Path, description = "The ID of the device")),
    responses(
        (status = 204, description = "The device is disconnected"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only one profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "The account has no such device", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn disconnect(
    State(app): State<Arc<App>>,
    Account(account): Account,
    PathId(id): PathId,
    headers: HeaderMap,
) -> Result<impl IntoResponse, Problem> {
    let device = TokenId(id);
    if account.profile.is_some() && device != account.token {
        return Err(Problem::forbidden());
    }
    let now = Moment::now().0;
    let existed = app
        .database
        .disconnect_device(account.user, device, now)
        .await?;
    if !existed {
        return Err(Problem::not_found());
    }
    let own_cookie = TokenCookie::read(&headers).filter(|_| device == account.token);
    let cookie = own_cookie.map(|cookie| [cookie.delete()]);
    Ok((StatusCode::NO_CONTENT, cookie, ()))
}

/// A code that connects one device, before it is saved (ADR-0012).
#[derive(Debug)]
#[non_exhaustive]
pub struct NewCode {
    /// What the person types or pastes, such as `K7QP-2M9X`.
    pub code: String,
    /// What the database keeps.
    pub hash: String,
    /// When it stops working.
    pub expires_at: UnixMillis,
}

impl NewCode {
    /// Makes a code that works for 10 minutes from `now`.
    ///
    /// # Errors
    ///
    /// When the system gives no random numbers.
    pub fn generate(now: UnixMillis) -> Result<Self, getrandom::Error> {
        let code = new_code()?;
        Ok(Self {
            hash: hash_code(&code),
            code,
            expires_at: UnixMillis(now.0 + CODE_LIFETIME_MS),
        })
    }
}

/// Create a pairing code
///
/// The code connects one device within 10 minutes.
#[utoipa::path(
    post,
    path = "/api/v1/pairing-codes",
    request_body(content = NewPairingCode, description = "The device to connect"),
    tag = "devices",
    responses(
        (status = 201, description = "The code is ready", body = PairingCode),
        (status = 400, description = "A field is missing, unknown or wrong", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only one profile", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn create_pairing_code(
    State(app): State<Arc<App>>,
    WholeAccount(account): WholeAccount,
    request::Json(body): request::Json<NewPairingCode>,
) -> Result<impl IntoResponse, Problem> {
    let now = Moment::now().0;
    let new = NewCode::generate(now)?;
    let profile = body.profile_id.map(|Id(id)| ProfileId(id));
    let is_saved = app
        .database
        .add_pairing_code(
            account.user,
            profile,
            &body.device_name.0,
            &new.hash,
            now,
            new.expires_at,
        )
        .await?;
    if !is_saved {
        return Err(Problem::invalid_request(
            "profile_id: the account has no such profile",
        ));
    }
    Ok(created(PairingCode {
        code: new.code,
        expires_at: Moment(new.expires_at),
    }))
}

/// The answer to a new device. `headers` of the request are there when the token has to
/// go to a cookie.
fn connected(
    token: String,
    device: bayun_storage::Device,
    headers: Option<&HeaderMap>,
) -> impl IntoResponse + use<> {
    let device = device.into();
    let (cookie, token) = match headers {
        Some(headers) => (Some([TokenCookie::new(headers, token).save()]), None),
        None => (None, Some(token)),
    };
    (cookie, created(NewToken { token, device }))
}

/// An answer that holds a secret, so nothing on the way may keep it.
fn created<T: Serialize>(body: T) -> impl IntoResponse {
    let no_store = [(header::CACHE_CONTROL, "no-store")];
    (StatusCode::CREATED, no_store, Json(body))
}
