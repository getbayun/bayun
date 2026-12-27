// SPDX-License-Identifier: AGPL-3.0-only

use axum::{
    Json,
    http::{HeaderValue, StatusCode, header},
    response::{IntoResponse, Response},
};
use serde::Serialize;
use utoipa::ToSchema;

/// Why a request failed (RFC 9457).
#[derive(Debug, Serialize, ToSchema)]
pub(crate) struct Problem {
    /// The kind of the problem. Clients recognise it by this and accept kinds they
    /// don't know. It doesn't have to open a page.
    #[serde(rename = "type")]
    #[schema(format = "uri", example = "https://getbayun.com/problems/not-found")]
    kind: &'static str,
    /// The kind in words, for people.
    #[schema(example = "Not found")]
    title: &'static str,
    /// The HTTP status.
    #[schema(minimum = 400, maximum = 599, example = 404)]
    status: u16,
    /// What went wrong this time, for people.
    #[schema(required)]
    detail: Option<String>,
}

impl Problem {
    pub(crate) fn not_found() -> Self {
        Self {
            kind: "https://getbayun.com/problems/not-found",
            title: "Not found",
            status: StatusCode::NOT_FOUND.as_u16(),
            detail: None,
        }
    }

    pub(crate) fn method_not_allowed() -> Self {
        Self {
            kind: "https://getbayun.com/problems/method-not-allowed",
            title: "This address doesn't support the method",
            status: StatusCode::METHOD_NOT_ALLOWED.as_u16(),
            detail: None,
        }
    }

    #[cfg_attr(
        not(test),
        expect(dead_code, reason = "the first parameters come with accounts")
    )]
    pub(crate) fn invalid_request(detail: String) -> Self {
        Self {
            kind: "https://getbayun.com/problems/invalid-request",
            title: "Invalid request",
            status: StatusCode::BAD_REQUEST.as_u16(),
            detail: Some(detail),
        }
    }
}

impl IntoResponse for Problem {
    fn into_response(self) -> Response {
        let status = StatusCode::from_u16(self.status).unwrap_or(StatusCode::INTERNAL_SERVER_ERROR);
        let content_type = HeaderValue::from_static("application/problem+json");
        (status, [(header::CONTENT_TYPE, content_type)], Json(self)).into_response()
    }
}
