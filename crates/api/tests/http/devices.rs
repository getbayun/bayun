// SPDX-License-Identifier: AGPL-3.0-only

//! Signing in, pairing and disconnecting devices over HTTP.

use crate::server::{Answer, PASSWORD, Server, TestResult, connected, kind, sign_in};
use axum::{
    body::Body,
    extract::ConnectInfo,
    http::{Request, header},
};
use serde_json::{Value, json};
use std::net::SocketAddr;

async fn disconnect(server: &Server, id: &str, token: &str) -> TestResult<u16> {
    let uri = format!("tokens/{id}");
    let answer = server.send("DELETE", &uri, token, "203.0.113.1", &Value::Null);
    Ok(answer.await?.status)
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
    assert_eq!(disconnect(&server, &reader_id, &laptop).await?, 204);
    assert_eq!(disconnect(&server, &reader_id, &laptop).await?, 404);
    let left = json!({"code": left.body["code"]});
    let late = server.post("tokens/pair", "", &left).await?;
    assert_eq!(kind(&late), (401, "wrong-code"));
    let lost = server.get("tokens", &reader).await?;
    assert_eq!(kind(&lost), (401, "unauthorized"));
    assert_eq!(lost.headers[header::WWW_AUTHENTICATE], "Bearer");

    // Another account can't see or disconnect it.
    let (mira, _) = server.sign_in("mira").await?;
    assert_eq!(disconnect(&server, &laptop_id, &mira).await?, 404);
    let devices = server.get("tokens", &mira).await?.body;
    assert_eq!(devices["items"].as_array().map(Vec::len), Some(1));
    assert_eq!(disconnect(&server, "nonsense", &mira).await?, 404);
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
    assert_eq!(disconnect(&server, &tavi_id, &reader).await?, 403);
    assert_eq!(disconnect(&server, &reader_id, &reader).await?, 204);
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

/// Sends a request like a browser, with `headers` besides the usual ones.
async fn browse(
    server: &Server,
    method: &str,
    uri: &str,
    headers: &[(&str, &str)],
    body: &Value,
) -> TestResult<Answer> {
    let mut request = Request::builder()
        .method(method)
        .uri(format!("/api/v1/{uri}"))
        .header(header::CONTENT_TYPE, "application/json")
        .extension(ConnectInfo(SocketAddr::from(([10, 0, 0, 2], 5000))));
    for (name, value) in headers {
        request = request.header(*name, *value);
    }
    let request = request.body(Body::from(body.to_string()))?;
    server.answer(request).await
}

#[tokio::test]
async fn a_browser_keeps_the_token_in_a_cookie() -> TestResult {
    let server = Server::new().await?;
    let mut body = sign_in("tavi", PASSWORD);
    body["in_cookie"] = true.into();
    for (origin, name, end) in [
        ("http://bayun.local:7296", "bayun-token", "Strict"),
        ("https://bayun.example", "__Secure-bayun-token", "; Secure"),
    ] {
        let signed_in = browse(&server, "POST", "tokens", &[("origin", origin)], &body).await?;
        assert_eq!(signed_in.status, 201);
        assert_eq!(signed_in.body["token"], Value::Null);
        assert_eq!(signed_in.headers[header::CACHE_CONTROL], "no-store");
        let saved = signed_in.headers[header::SET_COOKIE].to_str()?;
        assert!(saved.contains("; Path=/api; Max-Age=34560000; HttpOnly; SameSite=Strict"));
        assert!(saved.ends_with(end), "{saved}");
        let (pair, _) = saved.split_once(';').ok_or("no attributes")?;
        assert!(pair.starts_with(&format!("{name}=")), "{pair}");
        let cookie = format!("theme=dark; {pair}");
        let cookie = ("cookie", &*cookie);

        // The start of the app makes the cookie last longer.
        let account = browse(&server, "GET", "account", &[cookie], &Value::Null).await?;
        assert_eq!(account.body["login"], "tavi");
        assert_eq!(account.headers[header::SET_COOKIE], saved);
        assert_eq!(account.headers[header::CACHE_CONTROL], "private");

        // A page on another port can send the cookie, but not our header.
        let id = signed_in.body["device"]["id"].as_str().ok_or("no ID")?;
        let own = format!("tokens/{id}");
        let foreign = browse(&server, "DELETE", &own, &[cookie], &Value::Null).await?;
        assert_eq!(kind(&foreign), (400, "invalid-request"));

        // A wrong token isn't replaced with the cookie.
        let wrong = ("authorization", "Bearer wrong");
        let refused = browse(&server, "GET", "account", &[cookie, wrong], &Value::Null).await?;
        assert_eq!(refused.status, 401);

        let ours = ("x-bayun-app", "1");
        let other = browse(
            &server,
            "DELETE",
            "tokens/999",
            &[cookie, ours],
            &Value::Null,
        )
        .await?;
        assert_eq!(other.status, 404);
        let left = browse(&server, "DELETE", &own, &[cookie, ours], &Value::Null).await?;
        assert_eq!(left.status, 204);
        let deleted = left.headers[header::SET_COOKIE].to_str()?;
        assert!(deleted.starts_with(&format!("{name}=; Path=/api; Max-Age=0;")));
        let lost = browse(&server, "GET", "account", &[cookie], &Value::Null).await?;
        assert_eq!(lost.status, 401);
    }
    Ok(())
}

#[tokio::test]
async fn a_browser_can_be_paired() -> TestResult {
    let server = Server::new().await?;
    let (laptop, _) = server.sign_in("tavi").await?;
    let new = json!({"device_name": "Browser"});
    let code = server.post("pairing-codes", &laptop, &new).await?;
    let code = json!({"code": code.body["code"], "in_cookie": true});
    let paired = server.post("tokens/pair", "", &code).await?;
    assert_eq!(paired.body["token"], Value::Null);
    assert!(paired.headers.contains_key(header::SET_COOKIE));
    Ok(())
}
