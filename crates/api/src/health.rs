// SPDX-License-Identifier: AGPL-3.0-only

use axum::Json;
use serde::Serialize;
use utoipa::ToSchema;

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
