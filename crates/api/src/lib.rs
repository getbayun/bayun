// SPDX-License-Identifier: AGPL-3.0-only

//! The REST API (ADR-0011) and the rules every answer follows (ADR-0071).

mod accounts;
mod attempts;
mod catalogue;
mod cookie;
mod duplicates;
mod editions;
mod health;
mod jobs;
mod jumps;
mod libraries;
mod list;
mod page_settings;
mod pages;
mod problem;
mod profiles;
mod reading;
mod request;
mod secrets;
mod thumbnails;
mod tokens;
mod values;

use std::{net::IpAddr, sync::Arc};

use axum::{
    Router,
    http::{HeaderValue, header},
    middleware::map_response,
    response::Response,
};
use bayun_scanner::Scans;
use bayun_storage::Database;
use tokio::{sync::Semaphore, task::spawn_blocking};
use utoipa::{
    Modify, OpenApi,
    openapi::security::{HttpAuthScheme, HttpBuilder, SecurityScheme},
};
use utoipa_axum::{router::OpenApiRouter, routes};

use crate::{attempts::Attempts, problem::Problem};

pub use secrets::{PasswordError, hash_password};
pub use tokens::NewCode;
pub use values::is_login;

/// Hashing a password takes 19 MiB of memory on purpose, and a home server can be small.
const HASHED_AT_ONCE: usize = 2;

/// Each page takes up to 100 MiB of memory, although a usual one has under 1 MiB.
const PAGES_READ_AT_ONCE: usize = 4;

/// Each takes up to 256 MiB of memory and a whole core. The pages that people read have
/// their own turns (ADR-0093).
const THUMBNAILS_MADE_AT_ONCE: usize = 1;

/// Each takes as much as a thumbnail. Someone waits for it, so it doesn't stand in the same
/// line.
const PAGES_CONVERTED_AT_ONCE: usize = 1;

/// What the handlers share.
struct App {
    database: Database,
    scans: Scans,
    trusted_proxies: Vec<IpAddr>,
    attempts: Attempts,
    hashing: Arc<Semaphore>,
    reading: Arc<Semaphore>,
    thumbnails: Arc<Semaphore>,
    converting: Arc<Semaphore>,
}

impl App {
    /// Runs work with a password away from the threads that answer requests.
    async fn hash<T: Send + 'static>(
        &self,
        work: impl FnOnce() -> T + Send + 'static,
    ) -> Result<T, Problem> {
        in_turn(&self.hashing, work).await
    }
}

/// Runs work on a thread that may wait, when it is its turn.
async fn in_turn<T: Send + 'static>(
    turns: &Arc<Semaphore>,
    work: impl FnOnce() -> T + Send + 'static,
) -> Result<T, Problem> {
    // A client that disconnects while it waits here loses its place. The thread keeps the
    // turn, because its work goes on.
    let turn = Arc::clone(turns).acquire_owned().await;
    let turn = turn.map_err(|error| Problem::internal(&error))?;
    spawn_blocking(move || {
        let _turn = turn;
        work()
    })
    .await
    .map_err(|error| Problem::internal(&error))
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
        (name = "account", description = "The account and its profiles"),
        (name = "library", description = "What a profile can read"),
        (name = "reading", description = "Progress and history of a profile"),
        (name = "administration", description = "Libraries and accounts, only for administrators"),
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
        .routes(routes!(health::version))
        .routes(routes!(tokens::sign_in, tokens::devices))
        .routes(routes!(tokens::pair))
        .routes(routes!(tokens::disconnect))
        .routes(routes!(tokens::create_pairing_code))
        .routes(routes!(accounts::own_account))
        .routes(routes!(profiles::profiles, profiles::add_profile))
        .routes(routes!(profiles::change_profile, profiles::delete_profile))
        .routes(routes!(libraries::libraries))
        .routes(routes!(catalogue::list_series))
        .routes(routes!(jumps::letters))
        .routes(routes!(catalogue::one_series))
        .routes(routes!(jumps::ranges))
        .routes(routes!(catalogue::list_works))
        .routes(routes!(catalogue::one_work))
        .routes(routes!(catalogue::continue_reading))
        .routes(routes!(pages::rendition))
        .routes(routes!(pages::page))
        .routes(routes!(pages::page_thumbnail))
        .routes(routes!(thumbnails::thumbnail))
        .routes(routes!(
            reading::progress,
            reading::save_progress,
            reading::mark_unread
        ))
        .routes(routes!(reading::readings, reading::start_reading))
        .routes(routes!(reading::save_session))
        .routes(routes!(
            page_settings::series_settings,
            page_settings::save_series_settings
        ))
        .routes(routes!(
            page_settings::work_settings,
            page_settings::save_work_settings
        ))
        .routes(routes!(
            page_settings::library_settings,
            page_settings::save_library_settings
        ))
        .routes(routes!(reading::delete_reading))
        .routes(routes!(reading::delete_history))
        .routes(routes!(catalogue::add_title))
        .routes(routes!(catalogue::delete_title))
        .routes(routes!(editions::correct_edition))
        .routes(routes!(duplicates::duplicates))
        .routes(routes!(libraries::all_libraries, libraries::add_library))
        .routes(routes!(
            libraries::change_library,
            libraries::remove_library
        ))
        .routes(routes!(jobs::scan))
        .routes(routes!(jobs::problems))
        .routes(routes!(jobs::jobs))
        .routes(routes!(jobs::server))
        .routes(routes!(accounts::accounts, accounts::add_account))
        .routes(routes!(accounts::change_account, accounts::delete_account))
}

/// All addresses of the server. It has to be served with the address of the client as
/// [`axum::extract::ConnectInfo`]. Only `trusted_proxies` can name another one in
/// `X-Forwarded-For`.
pub fn router(database: Database, scans: Scans, trusted_proxies: &[IpAddr]) -> Router {
    let app = App {
        database,
        scans,
        trusted_proxies: trusted_proxies.iter().map(IpAddr::to_canonical).collect(),
        attempts: Attempts::default(),
        hashing: Arc::new(Semaphore::new(HASHED_AT_ONCE)),
        reading: Arc::new(Semaphore::new(PAGES_READ_AT_ONCE)),
        thumbnails: Arc::new(Semaphore::new(THUMBNAILS_MADE_AT_ONCE)),
        converting: Arc::new(Semaphore::new(PAGES_CONVERTED_AT_ONCE)),
    };
    let (router, _) = routes().split_for_parts();
    router
        .fallback(async || Problem::not_found())
        .method_not_allowed_fallback(async || Problem::method_not_allowed())
        .layer(map_response(keep_private))
        .with_state(Arc::new(app))
}

/// A cache between the server and a browser knows that an answer to `Authorization` is
/// private, but not an answer to a cookie.
async fn keep_private(mut answer: Response) -> Response {
    let headers = answer.headers_mut();
    let private = HeaderValue::from_static("private");
    headers.entry(header::CACHE_CONTROL).or_insert(private);
    answer
}

#[cfg(test)]
mod tests {
    use std::{env, fs};

    use axum::{
        body::{Body, to_bytes},
        http::{Method, Request, StatusCode, header},
    };
    use bayun_scanner::Scanner;
    use serde_json::{Value, json};
    use tower::ServiceExt;

    use super::*;

    async fn answer(method: Method, uri: &str) -> (StatusCode, String, Value) {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("bayun.db");
        let database = Database::open(&path).await.unwrap();
        let scans = Scans::new(Scanner::new(database.clone()));
        let answer = send(router(database.clone(), scans, &[]), method, uri).await;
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
