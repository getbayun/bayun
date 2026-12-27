// SPDX-License-Identifier: AGPL-3.0-only

//! A server without a network, for the tests.

use std::{error::Error, net::SocketAddr, time::Duration};

use axum::{
    Router,
    body::{Body, Bytes, to_bytes},
    extract::ConnectInfo,
    http::{HeaderMap, Request, header},
};
use bayun_api::{hash_password, router};
use bayun_scanner::{Scanner, Scans};
use bayun_storage::{Database, ProfileId};
use serde_json::{Value, json};
use tempfile::TempDir;
use tower::ServiceExt;

pub(crate) type TestResult<T = ()> = Result<T, Box<dyn Error>>;

pub(crate) const PASSWORD: &str = "correct horse";

pub(crate) struct Server {
    router: Router,
    pub(crate) database: Database,
    pub(crate) scans: Scans,
    pub(crate) profile: ProfileId,
    pub(crate) folder: TempDir,
}

pub(crate) struct Answer {
    pub(crate) status: u16,
    pub(crate) headers: HeaderMap,
    pub(crate) body: Value,
}

impl Server {
    /// A server with the accounts `tavi` and `mira`.
    pub(crate) async fn new() -> TestResult<Self> {
        let folder = tempfile::tempdir()?;
        let database = Database::open(&folder.path().join("bayun.db")).await?;
        let hash = hash_password(PASSWORD)?;
        let (_, profile) = database.add_admin("tavi", &hash, "Tavi").await?;
        database.add_user("mira", &hash, "Mira").await?;
        let scanner = Scanner::new(database.clone()).with_cache_dir(&folder.path().join("cache"));
        let scans = Scans::new(scanner.with_settle_time(Duration::from_millis(100)));
        Ok(Self {
            router: router(database.clone(), scans.clone(), &["10.0.0.1".parse()?]),
            database,
            scans,
            profile,
            folder,
        })
    }

    pub(crate) async fn send(
        &self,
        method: &str,
        uri: &str,
        token: &str,
        client: &str,
        body: &Value,
    ) -> TestResult<Answer> {
        let request = Request::builder()
            .method(method)
            .uri(format!("/api/v1/{uri}"))
            .header(header::CONTENT_TYPE, "application/json")
            .header("x-forwarded-for", client)
            .extension(ConnectInfo(SocketAddr::from(([10, 0, 0, 1], 5000))));
        let request = match token {
            "" => request,
            token => request.header(header::AUTHORIZATION, format!("Bearer {token}")),
        };
        self.answer(request.body(Body::from(body.to_string()))?)
            .await
    }

    pub(crate) async fn answer(&self, request: Request<Body>) -> TestResult<Answer> {
        let (status, headers, bytes) = self.raw(request).await?;
        let body = match &*bytes {
            [] => Value::Null,
            bytes => serde_json::from_slice(bytes)?,
        };
        if status >= 400 {
            assert_eq!(headers[header::CONTENT_TYPE], "application/problem+json");
        }
        Ok(Answer {
            status,
            headers,
            body,
        })
    }

    /// Sends a request and returns the body as it is.
    pub(crate) async fn raw(&self, request: Request<Body>) -> TestResult<(u16, HeaderMap, Bytes)> {
        let response = self.router.clone().oneshot(request).await?;
        let (status, headers) = (response.status().as_u16(), response.headers().clone());
        let bytes = to_bytes(response.into_body(), usize::MAX).await?;
        Ok((status, headers, bytes))
    }

    pub(crate) async fn post(&self, uri: &str, token: &str, body: &Value) -> TestResult<Answer> {
        self.send("POST", uri, token, "203.0.113.1", body).await
    }

    pub(crate) async fn get(&self, uri: &str, token: &str) -> TestResult<Answer> {
        self.send("GET", uri, token, "203.0.113.1", &Value::Null)
            .await
    }

    /// Signs in and returns the token and ID of the device.
    pub(crate) async fn sign_in(&self, login: &str) -> TestResult<(String, String)> {
        let answer = self.post("tokens", "", &sign_in(login, PASSWORD)).await?;
        assert_eq!(answer.status, 201);
        assert_eq!(answer.headers[header::CACHE_CONTROL], "no-store");
        connected(&answer)
    }
}

pub(crate) fn sign_in(login: &str, password: &str) -> Value {
    json!({"login": login, "password": password, "device_name": "Laptop"})
}

pub(crate) fn connected(answer: &Answer) -> TestResult<(String, String)> {
    let token = answer.body["token"].as_str().ok_or("no token")?;
    let id = answer.body["device"]["id"].as_str().ok_or("no ID")?;
    Ok((token.into(), id.into()))
}

pub(crate) fn kind(answer: &Answer) -> (u16, &str) {
    let kind = answer.body["type"].as_str().unwrap_or_default();
    (answer.status, kind.rsplit('/').next().unwrap_or_default())
}
