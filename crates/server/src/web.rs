// SPDX-License-Identifier: AGPL-3.0-only

//! The web app, served next to the API (ADR-0084).

use std::path::Path;

use axum::{
    Router,
    extract::Request,
    http::{HeaderValue, StatusCode, Uri, header},
    middleware::{Next, from_fn},
    response::Response,
};
use tower::{ServiceExt, service_fn};
use tower_http::services::{ServeDir, ServeFile};

/// The page that every screen of the app starts from.
pub(crate) const START_PAGE: &str = "index.html";

/// Everything comes from this address, so an injected script can't load another one or
/// send anything away. Flutter needs `wasm-unsafe-eval` for its drawing engine and styles
/// inside the page.
const SECURITY_POLICY: &str = "default-src 'self'; \
    script-src 'self' 'wasm-unsafe-eval'; \
    style-src 'self' 'unsafe-inline'; \
    img-src 'self' blob: data:; \
    base-uri 'self'; \
    form-action 'self'; \
    frame-ancestors 'none'; \
    object-src 'none'";

/// Adds the web app from `folder` to the API. The files can have a smaller copy with
/// `.gz` at the end of the name.
pub(crate) fn with_web_app(api: Router, folder: &Path) -> Router {
    let start_page = ServeFile::new(folder.join(START_PAGE)).precompressed_gzip();
    // The app itself knows its screens. A missing file has to stay missing, or the
    // browser would read the page as a script.
    let screens = service_fn(move |request: Request| {
        let start_page = start_page.clone();
        async move {
            if is_file(request.uri()) {
                let mut answer = Response::default();
                *answer.status_mut() = StatusCode::NOT_FOUND;
                return Ok(answer);
            }
            let answer = start_page.oneshot(request).await?;
            Ok::<_, std::convert::Infallible>(answer.map(axum::body::Body::new))
        }
    });
    let files = ServeDir::new(folder).precompressed_gzip().fallback(screens);
    let web = Router::new()
        .fallback_service(files)
        .layer(from_fn(with_headers));
    // Not two routes, because `{*path}` would become one more parameter for the API.
    let choose = service_fn(move |request: Request| {
        let path = request.uri().path();
        let is_api = path.starts_with("/api/") || path == "/health";
        let router = if is_api { &api } else { &web };
        router.clone().oneshot(request)
    });
    Router::new().fallback_service(choose)
}

/// Screens have no dot in the last part of their address.
fn is_file(address: &Uri) -> bool {
    let name = address.path().rsplit('/').next();
    name.is_some_and(|name| name.contains('.'))
}

async fn with_headers(request: Request, next: Next) -> Response {
    // Only the fonts have their version in the address: `/fonts/name/v1/file` (ADR-0087).
    let font = request.uri().path().strip_prefix("/fonts/");
    let is_versioned = font.is_some_and(|font| font.contains('/'));
    let mut answer = next.run(request).await;
    let status = answer.status();
    let caching = if is_versioned && (status.is_success() || status == StatusCode::NOT_MODIFIED) {
        "public, max-age=31536000, immutable"
    } else {
        "no-cache"
    };
    let headers = answer.headers_mut();
    for (name, value) in [
        (header::CONTENT_SECURITY_POLICY, SECURITY_POLICY),
        (header::X_CONTENT_TYPE_OPTIONS, "nosniff"),
        (header::REFERRER_POLICY, "no-referrer"),
        (header::CACHE_CONTROL, caching),
    ] {
        headers.insert(name, HeaderValue::from_static(value));
    }
    answer
}

#[cfg(test)]
mod tests {
    use std::{error::Error, fs};

    use axum::{
        body::{Body, to_bytes},
        extract::Path,
        http::HeaderMap,
        routing::get,
    };

    use super::*;

    async fn ask(router: &Router, uri: &str) -> Result<(u16, HeaderMap, String), Box<dyn Error>> {
        let request = Request::builder().uri(uri).body(Body::empty())?;
        let answer = router.clone().oneshot(request).await?;
        let (status, headers) = (answer.status().as_u16(), answer.headers().clone());
        let body = to_bytes(answer.into_body(), usize::MAX).await?;
        Ok((status, headers, String::from_utf8(body.to_vec())?))
    }

    #[tokio::test]
    async fn files_and_screens_come_next_to_the_api() -> Result<(), Box<dyn Error>> {
        let folder = tempfile::tempdir()?;
        fs::write(folder.path().join(START_PAGE), "start")?;
        fs::write(folder.path().join("app.wasm"), "program")?;
        fs::create_dir_all(folder.path().join("fonts/noto/v1"))?;
        fs::write(folder.path().join("fonts/noto/v1/a.woff2"), "letters")?;
        fs::write(folder.path().join("fonts/OFL.txt"), "license")?;
        let api = Router::new()
            .route("/health", get(async || "health"))
            .route(
                "/api/v1/series/{id}",
                get(async |Path(id): Path<String>| id),
            )
            .fallback(async || (StatusCode::NOT_FOUND, "problem"));
        let router = with_web_app(api, folder.path());

        for (uri, status, body) in [
            ("/", 200, "start"),
            ("/app.wasm", 200, "program"),
            ("/settings/licenses", 200, "start"),
            ("/connect?from=/settings", 200, "start"),
            ("/missing.js", 404, ""),
            ("/../secret.txt", 404, ""),
            ("/health", 200, "health"),
            ("/api/v1/series/7", 200, "7"),
            ("/api/v1/nothing", 404, "problem"),
        ] {
            let answer = ask(&router, uri).await?;
            assert_eq!((answer.0, &*answer.2), (status, body), "{uri}");
        }

        let (_, headers, _) = ask(&router, "/settings").await?;
        assert_eq!(headers[header::CONTENT_TYPE], "text/html");
        assert_eq!(headers[header::CACHE_CONTROL], "no-cache");
        assert_eq!(headers[header::CONTENT_SECURITY_POLICY], SECURITY_POLICY);
        let (_, headers, _) = ask(&router, "/app.wasm").await?;
        assert_eq!(headers[header::CONTENT_TYPE], "application/wasm");
        for (uri, caching) in [
            (
                "/fonts/noto/v1/a.woff2",
                "public, max-age=31536000, immutable",
            ),
            ("/fonts/noto/v1/missing.woff2", "no-cache"),
            ("/fonts/OFL.txt", "no-cache"),
            ("/app.wasm", "no-cache"),
        ] {
            let (_, headers, _) = ask(&router, uri).await?;
            assert_eq!(headers[header::CACHE_CONTROL], caching, "{uri}");
        }
        let (_, headers, _) = ask(&router, "/health").await?;
        assert!(!headers.contains_key(header::CONTENT_SECURITY_POLICY));
        Ok(())
    }
}
