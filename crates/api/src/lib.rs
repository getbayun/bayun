// SPDX-License-Identifier: AGPL-3.0-only

//! The REST API (ADR-0011) and the rules every answer follows (ADR-0071).

mod health;
#[cfg_attr(
    not(test),
    expect(dead_code, reason = "the first list comes with accounts")
)]
mod list;
mod problem;

use axum::Router;
use utoipa::OpenApi;
use utoipa_axum::{router::OpenApiRouter, routes};

use crate::problem::Problem;

#[derive(OpenApi)]
#[openapi(
    info(
        title = "Bayun API",
        description = "The API of a Bayun server. It can change until server version 1.0.",
        version = "1",
    ),
    tags((name = "server", description = "The server itself")),
)]
struct Description;

/// All addresses of the server, and the description of the API made from them.
pub fn api() -> (Router, utoipa::openapi::OpenApi) {
    let (router, description) = OpenApiRouter::with_openapi(Description::openapi())
        .routes(routes!(health::health))
        .split_for_parts();
    let router = router
        .fallback(async || Problem::not_found())
        .method_not_allowed_fallback(async || Problem::method_not_allowed());
    (router, description)
}

#[cfg(test)]
mod tests {
    use std::{env, fs};

    use axum::{
        body::{Body, to_bytes},
        http::{Method, Request, StatusCode, header},
    };
    use serde_json::{Value, json};
    use tower::ServiceExt;

    use super::*;

    /// Sends a request without a body and returns the status, type and JSON of the answer.
    pub(crate) async fn send(
        router: Router,
        method: Method,
        uri: &str,
    ) -> (StatusCode, String, Value) {
        let request = Request::builder().method(method).uri(uri);
        let request = request.body(Body::empty()).unwrap();
        let response = router.oneshot(request).await.unwrap();
        let content_type = response.headers()[header::CONTENT_TYPE].to_str().unwrap();
        let (status, content_type) = (response.status(), content_type.to_owned());
        let body = to_bytes(response.into_body(), usize::MAX).await.unwrap();
        (status, content_type, serde_json::from_slice(&body).unwrap())
    }

    #[tokio::test]
    async fn health_needs_no_token() {
        let answer = send(api().0, Method::GET, "/health").await;
        let expected = json!({"status": "ok"});
        assert_eq!(
            answer,
            (StatusCode::OK, "application/json".into(), expected)
        );
    }

    #[tokio::test]
    async fn wrong_addresses_and_methods_get_a_problem() {
        for (method, uri, status, kind) in [
            (Method::GET, "/api/v1/nothing", 404, "not-found"),
            (Method::POST, "/health", 405, "method-not-allowed"),
        ] {
            let (code, content_type, body) = send(api().0, method, uri).await;
            assert_eq!(
                (code.as_u16(), &*content_type),
                (status, "application/problem+json")
            );
            assert_eq!(
                body["type"],
                format!("https://getbayun.com/problems/{kind}")
            );
            assert_eq!(body["status"], status);
            assert_eq!(body["detail"], Value::Null);
        }
    }

    #[test]
    fn openapi_json_matches_the_code() {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../openapi.json");
        let generated = api().1.to_pretty_json().unwrap() + "\n";
        if env::var_os("UPDATE_OPENAPI").is_some() {
            fs::write(path, &generated).unwrap();
        }
        assert!(
            fs::read_to_string(path).unwrap_or_default() == generated,
            "openapi.json is out of date, CONTRIBUTING.md says how to refresh it",
        );
    }
}
