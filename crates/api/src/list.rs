// SPDX-License-Identifier: AGPL-3.0-only

use axum::{extract::FromRequestParts, http::request::Parts};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use utoipa::ToSchema;

use crate::problem::Problem;

/// A part of a list. Every list has this shape.
#[derive(Debug, Serialize, ToSchema)]
pub(crate) struct Page<T> {
    /// The items of this part.
    pub(crate) items: Vec<T>,
    /// Sent back as `cursor`, it gives the next part. `null` at the end.
    #[schema(required)]
    pub(crate) next_cursor: Option<String>,
}

/// The largest number of items in one part of a list.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, ToSchema)]
#[serde(try_from = "u32")]
#[schema(minimum = 1, maximum = 200, default = 50)]
pub(crate) struct Limit(pub(crate) u32);

impl Default for Limit {
    fn default() -> Self {
        Self(50)
    }
}

impl TryFrom<u32> for Limit {
    type Error = &'static str;

    fn try_from(limit: u32) -> Result<Self, Self::Error> {
        match limit {
            1..=200 => Ok(Self(limit)),
            _ => Err("has to be from 1 to 200"),
        }
    }
}

/// The parameters after `?`. A wrong value gives a [`Problem`]. An unknown name does
/// too when `T` has `#[serde(deny_unknown_fields)]`, which ADR-0071 requires.
pub(crate) struct Query<T>(pub(crate) T);

impl<T: DeserializeOwned, S: Send + Sync> FromRequestParts<S> for Query<T> {
    type Rejection = Problem;

    async fn from_request_parts(parts: &mut Parts, state: &S) -> Result<Self, Problem> {
        axum::extract::Query::from_request_parts(parts, state)
            .await
            .map(|axum::extract::Query(parameters)| Self(parameters))
            .map_err(|error| Problem::invalid_request(error.body_text()))
    }
}

#[cfg(test)]
mod tests {
    use axum::{
        Json, Router,
        http::{Method, StatusCode},
        routing::get,
    };
    use serde_json::json;

    use super::*;
    use crate::tests::send;

    #[derive(Deserialize)]
    #[serde(deny_unknown_fields)]
    struct Parameters {
        #[serde(default)]
        limit: Limit,
        cursor: Option<String>,
    }

    fn router() -> Router {
        Router::new().route(
            "/",
            get(async |Query(parameters): Query<Parameters>| {
                Json(Page {
                    items: vec![parameters.limit.0],
                    next_cursor: parameters.cursor,
                })
            }),
        )
    }

    #[tokio::test]
    async fn a_list_has_items_and_a_cursor() {
        for (uri, expected) in [
            ("/", json!({"items": [50], "next_cursor": null})),
            (
                "/?limit=200&cursor=a",
                json!({"items": [200], "next_cursor": "a"}),
            ),
        ] {
            let (status, _, body) = send(router(), Method::GET, uri).await;
            assert_eq!((status, body), (StatusCode::OK, expected));
        }
    }

    #[tokio::test]
    async fn wrong_parameters_are_a_problem() {
        for (query, name) in [
            ("limit=0", "limit"),
            ("limit=201", "limit"),
            ("limit=ten", "limit"),
            ("colour=10", "colour"),
        ] {
            let (status, content_type, body) =
                send(router(), Method::GET, &format!("/?{query}")).await;
            assert_eq!(status, StatusCode::BAD_REQUEST, "{query}");
            assert_eq!(content_type, "application/problem+json");
            let detail = body["detail"].as_str().unwrap();
            assert!(detail.contains(name), "{detail}");
        }
    }
}
