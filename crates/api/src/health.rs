// SPDX-License-Identifier: AGPL-3.0-only

use axum::Json;
use serde::Serialize;
use utoipa::ToSchema;

use crate::{problem::Problem, request::Account};

/// Whether the server works.
#[derive(Serialize, ToSchema)]
pub(crate) struct Health {
    /// Always `ok`. A server that doesn't work doesn't answer.
    #[schema(example = "ok")]
    status: &'static str,
}

/// Check the server
///
/// Says only that the server works. It needs no token.
#[utoipa::path(
    get,
    path = "/health",
    tag = "server",
    security(()),
    responses((status = 200, description = "The server works", body = Health)),
)]
pub(crate) async fn health() -> Json<Health> {
    Json(Health { status: "ok" })
}

/// Which server it is.
#[derive(Serialize, ToSchema)]
pub(crate) struct ServerVersion {
    /// The version of the server, the same as of its release.
    #[schema(example = "0.1.0")]
    version: &'static str,
}

/// Get the version of the server
///
/// An app uses it to tell whether its next version works with this server. Only connected
/// devices see it.
#[utoipa::path(
    get,
    path = "/api/v1/server",
    tag = "server",
    responses(
        (status = 200, description = "The version", body = ServerVersion),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn version(_: Account) -> Json<ServerVersion> {
    let version = env!("CARGO_PKG_VERSION");
    Json(ServerVersion { version })
}
