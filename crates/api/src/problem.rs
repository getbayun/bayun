// SPDX-License-Identifier: AGPL-3.0-only

use std::{error::Error, time::Duration};

use axum::{
    Json,
    http::{HeaderName, HeaderValue, StatusCode, header},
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
    #[serde(skip)]
    /// In a box, because most problems have none and it is large.
    header: Option<Box<(HeaderName, HeaderValue)>>,
}

impl Problem {
    fn new(status: StatusCode, kind: &'static str, title: &'static str) -> Self {
        Self {
            kind,
            title,
            status: status.as_u16(),
            detail: None,
            header: None,
        }
    }

    fn unauthenticated(kind: &'static str, title: &'static str) -> Self {
        // HTTP requires this header with every 401.
        let header = (header::WWW_AUTHENTICATE, HeaderValue::from_static("Bearer"));
        Self {
            header: Some(Box::new(header)),
            ..Self::new(StatusCode::UNAUTHORIZED, kind, title)
        }
    }

    pub(crate) fn not_found() -> Self {
        let kind = "https://getbayun.com/problems/not-found";
        Self::new(StatusCode::NOT_FOUND, kind, "Not found")
    }

    pub(crate) fn method_not_allowed() -> Self {
        let kind = "https://getbayun.com/problems/method-not-allowed";
        let title = "This address doesn't support the method";
        Self::new(StatusCode::METHOD_NOT_ALLOWED, kind, title)
    }

    pub(crate) fn invalid_request(detail: impl Into<String>) -> Self {
        let kind = "https://getbayun.com/problems/invalid-request";
        Self {
            detail: Some(detail.into()),
            ..Self::new(StatusCode::BAD_REQUEST, kind, "Invalid request")
        }
    }

    /// There is no token, or its device was disconnected.
    pub(crate) fn unauthorized() -> Self {
        let kind = "https://getbayun.com/problems/unauthorized";
        Self::unauthenticated(kind, "A valid token is needed")
    }

    pub(crate) fn wrong_password() -> Self {
        let kind = "https://getbayun.com/problems/wrong-password";
        Self::unauthenticated(kind, "Wrong login or password")
    }

    pub(crate) fn wrong_code() -> Self {
        let kind = "https://getbayun.com/problems/wrong-code";
        let title = "The code is wrong, used or expired";
        Self::unauthenticated(kind, title)
    }

    pub(crate) fn forbidden() -> Self {
        let kind = "https://getbayun.com/problems/forbidden";
        let title = "This account or device isn't allowed to do it";
        Self::new(StatusCode::FORBIDDEN, kind, title)
    }

    fn conflict(kind: &'static str, title: &'static str) -> Self {
        Self::new(StatusCode::CONFLICT, kind, title)
    }

    pub(crate) fn too_many_attempts(wait: Duration) -> Self {
        let kind = "https://getbayun.com/problems/too-many-attempts";
        // Rounded up, so that a client doesn't come back too early.
        let seconds = HeaderValue::from(wait.as_secs() + 1);
        Self {
            header: Some(Box::new((header::RETRY_AFTER, seconds))),
            ..Self::new(StatusCode::TOO_MANY_REQUESTS, kind, "Too many attempts")
        }
    }

    /// The file isn't there or isn't the one from the last scan. The next scan, or the
    /// disk that comes back, can repair it.
    pub(crate) fn file_unavailable() -> Self {
        let kind = "https://getbayun.com/problems/file-unavailable";
        let title = "The file can't be read now";
        Self {
            header: Some(Box::new((
                header::RETRY_AFTER,
                HeaderValue::from_static("10"),
            ))),
            ..Self::new(StatusCode::SERVICE_UNAVAILABLE, kind, title)
        }
    }

    pub(crate) fn page_unreadable() -> Self {
        let kind = "https://getbayun.com/problems/page-unreadable";
        let title = "The page is damaged or too large";
        Self::new(StatusCode::INTERNAL_SERVER_ERROR, kind, title)
    }

    /// The page itself can be fine, only in a format such as AVIF.
    pub(crate) fn no_thumbnail() -> Self {
        let kind = "https://getbayun.com/problems/no-thumbnail";
        let title = "The server can't make a thumbnail of the page";
        Self::new(StatusCode::NOT_FOUND, kind, title)
    }

    /// The cause goes only to the log, because it can hold private details.
    pub(crate) fn internal(error: &(dyn Error + 'static)) -> Self {
        tracing::error!(error, "a request failed");
        let kind = "https://getbayun.com/problems/internal";
        let title = "The server failed, its log says why";
        Self::new(StatusCode::INTERNAL_SERVER_ERROR, kind, title)
    }
}

impl From<bayun_storage::Error> for Problem {
    fn from(error: bayun_storage::Error) -> Self {
        use bayun_storage::Error;
        match error {
            // The same for a library that doesn't exist and one the account can't use
            // (ADR-0033).
            Error::NoLibrary => Self::invalid_request("library_ids: there is no such library"),
            Error::NotInSeries => {
                Self::invalid_request("line: the work isn't in the series with this ID")
            }
            Error::LoginTaken => Self::conflict(
                "https://getbayun.com/problems/login-taken",
                "Another account has this login",
            ),
            Error::ProfileNameTaken => Self::conflict(
                "https://getbayun.com/problems/profile-name-taken",
                "Another profile of the account has this name",
            ),
            Error::FolderTaken => Self::conflict(
                "https://getbayun.com/problems/folder-taken",
                "Another library has this folder, one inside it or one around it",
            ),
            Error::SeriesTitleTaken => Self::conflict(
                "https://getbayun.com/problems/title-taken",
                "The series already has this title",
            ),
            Error::LastAdmin => Self::conflict(
                "https://getbayun.com/problems/last-administrator",
                "The last administrator has to stay",
            ),
            Error::LastProfile => Self::conflict(
                "https://getbayun.com/problems/last-profile",
                "The last profile of an account has to stay",
            ),
            error => Self::internal(&error),
        }
    }
}

impl From<getrandom::Error> for Problem {
    fn from(error: getrandom::Error) -> Self {
        Self::internal(&error)
    }
}

impl IntoResponse for Problem {
    fn into_response(mut self) -> Response {
        let status = StatusCode::from_u16(self.status).unwrap_or(StatusCode::INTERNAL_SERVER_ERROR);
        let content_type = HeaderValue::from_static("application/problem+json");
        let header = self.header.take();
        let mut response =
            (status, [(header::CONTENT_TYPE, content_type)], Json(self)).into_response();
        response.headers_mut().extend(header.map(|header| *header));
        response
    }
}
