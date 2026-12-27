// SPDX-License-Identifier: AGPL-3.0-only

//! Signing in, pairing and disconnecting devices over HTTP.

use std::{error::Error, net::SocketAddr};

use axum::{
    Router,
    body::{Body, to_bytes},
    extract::ConnectInfo,
    http::{HeaderMap, Request, header},
};
use bayun_api::{hash_password, router};
use bayun_storage::{Database, ProfileId};
use serde_json::{Value, json};
use tempfile::TempDir;
use tower::ServiceExt;

type TestResult<T = ()> = Result<T, Box<dyn Error>>;

const PASSWORD: &str = "correct horse";

struct Server {
    router: Router,
    database: Database,
    profile: ProfileId,
    _folder: TempDir,
}

struct Answer {
    status: u16,
    headers: HeaderMap,
    body: Value,
}

impl Server {
    /// A server with the accounts `tavi` and `mira`.
    async fn new() -> TestResult<Self> {
        let folder = tempfile::tempdir()?;
        let database = Database::open(&folder.path().join("bayun.db")).await?;
        let hash = hash_password(PASSWORD)?;
        let (_, profile) = database.add_admin("tavi", &hash, "Tavi").await?;
        database.add_user("mira", &hash, "Mira").await?;
        Ok(Self {
            router: router(database.clone(), &["10.0.0.1".parse()?]),
            database,
            profile,
            _folder: folder,
        })
    }

    async fn send(
        &self,
        method: &str,
        uri: &str,
        token: &str,
        client: &str,
        body: &Value,
    ) -> TestResult<Answer> {
        let mut request = Request::builder()
            .method(method)
            .uri(format!("/api/v1/{uri}"))
            .header(header::CONTENT_TYPE, "application/json")
            .header("x-forwarded-for", client)
            .extension(ConnectInfo(SocketAddr::from(([10, 0, 0, 1], 5000))));
        if !token.is_empty() {
            request = request.header(header::AUTHORIZATION, format!("Bearer {token}"));
        }
        let request = request.body(Body::from(body.to_string()))?;
        let response = self.router.clone().oneshot(request).await?;
        let (status, headers) = (response.status().as_u16(), response.headers().clone());
        let bytes = to_bytes(response.into_body(), usize::MAX).await?;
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

    async fn post(&self, uri: &str, token: &str, body: &Value) -> TestResult<Answer> {
        self.send("POST", uri, token, "203.0.113.1", body).await
    }

    async fn get(&self, uri: &str, token: &str) -> TestResult<Answer> {
        self.send("GET", uri, token, "203.0.113.1", &Value::Null)
            .await
    }

    async fn disconnect(&self, id: &str, token: &str) -> TestResult<u16> {
        let uri = format!("tokens/{id}");
        let answer = self.send("DELETE", &uri, token, "203.0.113.1", &Value::Null);
        Ok(answer.await?.status)
    }

    /// Signs in and returns the token and ID of the device.
    async fn sign_in(&self, login: &str) -> TestResult<(String, String)> {
        let answer = self.post("tokens", "", &sign_in(login, PASSWORD)).await?;
        assert_eq!(answer.status, 201);
        assert_eq!(answer.headers[header::CACHE_CONTROL], "no-store");
        connected(&answer)
    }
}

fn sign_in(login: &str, password: &str) -> Value {
    json!({"login": login, "password": password, "device_name": "Laptop"})
}

fn connected(answer: &Answer) -> TestResult<(String, String)> {
    let token = answer.body["token"].as_str().ok_or("no token")?;
    let id = answer.body["device"]["id"].as_str().ok_or("no ID")?;
    Ok((token.into(), id.into()))
}

fn kind(answer: &Answer) -> (u16, &str) {
    let kind = answer.body["type"].as_str().unwrap_or_default();
    (answer.status, kind.rsplit('/').next().unwrap_or_default())
}

#[tokio::test]
async fn a_device_is_paired_and_disconnected() -> TestResult {
    let server = Server::new().await?;
    let (laptop, laptop_id) = server.sign_in("tavi").await?;

    let new = json!({"device_name": "Reader"});
    let code = server.post("pairing-codes", &laptop, &new).await?;
    assert_eq!(code.status, 201);
    let code = json!({"code": code.body["code"].as_str().ok_or("no code")?.to_lowercase()});
    let (reader, reader_id) = connected(&server.post("tokens/pair", "", &code).await?)?;
    let again = server.post("tokens/pair", "", &code).await?;
    assert_eq!(kind(&again), (401, "wrong-code"));

    let first = server.get("tokens?limit=1", &reader).await?.body;
    assert_eq!(first["items"][0]["device_name"], "Laptop");
    assert_eq!(first["items"][0]["profile_id"], Value::Null);
    let cursor = first["next_cursor"].as_str().ok_or("no cursor")?;
    let second = server
        .get(&format!("tokens?cursor={cursor}"), &reader)
        .await?
        .body;
    assert_eq!(second["items"][0]["device_name"], "Reader");
    assert_eq!(second["items"].as_array().map(Vec::len), Some(1));
    assert_eq!(second["next_cursor"], Value::Null);

    // A lost device can't leave a code behind.
    let left = server.post("pairing-codes", &reader, &new).await?;
    assert_eq!(server.disconnect(&reader_id, &laptop).await?, 204);
    assert_eq!(server.disconnect(&reader_id, &laptop).await?, 404);
    let left = json!({"code": left.body["code"]});
    let late = server.post("tokens/pair", "", &left).await?;
    assert_eq!(kind(&late), (401, "wrong-code"));
    let lost = server.get("tokens", &reader).await?;
    assert_eq!(kind(&lost), (401, "unauthorized"));
    assert_eq!(lost.headers[header::WWW_AUTHENTICATE], "Bearer");

    // Another account can't see or disconnect it.
    let (mira, _) = server.sign_in("mira").await?;
    assert_eq!(server.disconnect(&laptop_id, &mira).await?, 404);
    let devices = server.get("tokens", &mira).await?.body;
    assert_eq!(devices["items"].as_array().map(Vec::len), Some(1));
    assert_eq!(server.disconnect("nonsense", &mira).await?, 404);
    Ok(())
}

#[tokio::test]
async fn a_device_with_one_profile_manages_only_itself() -> TestResult {
    let server = Server::new().await?;
    let profile = server.profile.0.to_string();
    let new = json!({"device_name": "Reader", "profile_id": profile});
    let (mira, _) = server.sign_in("mira").await?;
    let foreign = server.post("pairing-codes", &mira, &new).await?;
    assert_eq!(kind(&foreign), (400, "invalid-request"));

    let (tavi, tavi_id) = server.sign_in("tavi").await?;
    let code = server.post("pairing-codes", &tavi, &new).await?;
    let code = json!({"code": code.body["code"]});
    let paired = server.post("tokens/pair", "", &code).await?;
    assert_eq!(paired.body["device"]["profile_id"], profile);
    let (reader, reader_id) = connected(&paired)?;

    let created = server.post("pairing-codes", &reader, &new).await?;
    assert_eq!(kind(&created), (403, "forbidden"));
    assert_eq!(server.get("tokens", &reader).await?.status, 403);
    assert_eq!(server.disconnect(&tavi_id, &reader).await?, 403);
    assert_eq!(server.disconnect(&reader_id, &reader).await?, 204);
    Ok(())
}

#[tokio::test]
async fn wrong_requests_are_refused() -> TestResult {
    let server = Server::new().await?;
    let mut extra = sign_in("tavi", PASSWORD);
    extra["remember"] = json!(true);
    let mut unnamed = sign_in("tavi", PASSWORD);
    unnamed["device_name"] = json!(" ");
    for body in [extra, unnamed, json!({}), Value::Null] {
        let answer = server.post("tokens", "", &body).await?;
        assert_eq!(kind(&answer), (400, "invalid-request"), "{body}");
    }
    for token in ["", "nonsense"] {
        assert_eq!(server.get("tokens", token).await?.status, 401);
    }
    let (token, _) = server.sign_in("tavi").await?;
    for uri in ["tokens?limit=0", "tokens?colour=red", "tokens?cursor=a"] {
        assert_eq!(server.get(uri, &token).await?.status, 400, "{uri}");
    }
    server.database.clone().close().await;
    assert_eq!(
        kind(&server.get("tokens", &token).await?),
        (500, "internal")
    );
    Ok(())
}

#[tokio::test]
async fn guessing_stops_after_ten_attempts() -> TestResult {
    let server = Server::new().await?;
    // Passwords and codes count together, and a missing account looks the same.
    for attempt in 0..10 {
        let answer = match attempt % 3 {
            0 => {
                server
                    .post("tokens", "", &sign_in("tavi", "wrong password"))
                    .await?
            }
            1 => {
                server
                    .post("tokens", "", &sign_in("nobody", PASSWORD))
                    .await?
            }
            _ => {
                server
                    .post("tokens/pair", "", &json!({"code": "K7QP-2M9X"}))
                    .await?
            }
        };
        let expected = if attempt % 3 == 2 {
            "wrong-code"
        } else {
            "wrong-password"
        };
        assert_eq!(kind(&answer), (401, expected));
    }
    let answer = server
        .post("tokens", "", &sign_in("tavi", PASSWORD))
        .await?;
    assert_eq!(kind(&answer), (429, "too-many-attempts"));
    let wait: u64 = answer.headers[header::RETRY_AFTER].to_str()?.parse()?;
    assert!((800..=901).contains(&wait), "{wait}");

    // The same proxy, another client.
    let body = sign_in("tavi", PASSWORD);
    let answer = server
        .send("POST", "tokens", "", "203.0.113.2", &body)
        .await?;
    assert_eq!(answer.status, 201);
    Ok(())
}
