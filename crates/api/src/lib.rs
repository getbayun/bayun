// SPDX-License-Identifier: AGPL-3.0-only

//! The REST API (ADR-0011) and the rules every answer follows (ADR-0071).

mod attempts;
mod health;
mod list;
mod problem;
mod request;
mod secrets;
mod tokens;
mod values;

use std::{net::IpAddr, sync::Arc};

use axum::Router;
use bayun_storage::Database;
use tokio::sync::Semaphore;
use utoipa::{
    Modify, OpenApi,
    openapi::security::{HttpAuthScheme, HttpBuilder, SecurityScheme},
};
use utoipa_axum::{router::OpenApiRouter, routes};

use crate::{attempts::Attempts, problem::Problem};

pub use secrets::{PasswordError, hash_password};

/// Hashing a password takes 19 MiB of memory on purpose, and a home server can be small.
const HASHED_AT_ONCE: usize = 2;

/// What the handlers share.
struct App {
    database: Database,
    trusted_proxies: Vec<IpAddr>,
    attempts: Attempts,
    hashing: Arc<Semaphore>,
}

#[derive(OpenApi)]
#[openapi(
    info(
        title = "Bayun API",
        description = "The API of a Bayun server. It can change until server version 1.0.",
        version = "1",
    ),
    tags(
        (name = "server", description = "The server itself"),
        (name = "devices", description = "Signing in and connecting devices"),
    ),
    security(("token" = [])),
    modifiers(&Token),
)]
struct Description;

struct Token;

impl Modify for Token {
    fn modify(&self, description: &mut utoipa::openapi::OpenApi) {
        let scheme = HttpBuilder::new()
            .scheme(HttpAuthScheme::Bearer)
            .description(Some("The token of a device"));
        description
            .components
            .get_or_insert_default()
            .add_security_scheme("token", SecurityScheme::Http(scheme.build()));
    }
}

fn routes() -> OpenApiRouter<Arc<App>> {
    OpenApiRouter::with_openapi(Description::openapi())
        .routes(routes!(health::health))
        .routes(routes!(tokens::sign_in, tokens::devices))
        .routes(routes!(tokens::pair))
        .routes(routes!(tokens::disconnect))
        .routes(routes!(tokens::create_pairing_code))
}

/// All addresses of the server. It has to be served with the address of the client as
/// [`axum::extract::ConnectInfo`]. Only `trusted_proxies` can name another one in
/// `X-Forwarded-For`.
pub fn router(database: Database, trusted_proxies: &[IpAddr]) -> Router {
    let app = App {
        database,
        trusted_proxies: trusted_proxies.iter().map(IpAddr::to_canonical).collect(),
        attempts: Attempts::default(),
        hashing: Arc::new(Semaphore::new(HASHED_AT_ONCE)),
    };
    let (router, _) = routes().split_for_parts();
    router
        .fallback(async || Problem::not_found())
        .method_not_allowed_fallback(async || Problem::method_not_allowed())
        .with_state(Arc::new(app))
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

    async fn answer(method: Method, uri: &str) -> (StatusCode, String, Value) {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("bayun.db");
        let database = Database::open(&path).await.unwrap();
        let answer = send(router(database.clone(), &[]), method, uri).await;
        database.close().await;
        answer
    }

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
        let answer = answer(Method::GET, "/health").await;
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
            let (code, content_type, body) = answer(method, uri).await;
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
        let generated = routes().split_for_parts().1.to_pretty_json().unwrap() + "\n";
        if env::var_os("UPDATE_OPENAPI").is_some() {
            fs::write(path, &generated).unwrap();
        }
        assert!(
            fs::read_to_string(path).unwrap_or_default() == generated,
            "openapi.json is out of date, CONTRIBUTING.md says how to refresh it",
        );
    }
}
