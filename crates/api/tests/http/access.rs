// SPDX-License-Identifier: AGPL-3.0-only

//! Who can read and manage what (ADR-0032, ADR-0033), over HTTP.

use std::fs;

use crate::server::{Answer, PASSWORD, Server, TestResult, connected, kind, sign_in};
use axum::{
    body::Body,
    http::{Request, header},
};
use serde_json::{Value, json};

const CLIENT: &str = "203.0.113.1";

async fn patch(server: &Server, uri: &str, token: &str, body: &Value) -> TestResult<Answer> {
    server.send("PATCH", uri, token, CLIENT, body).await
}

async fn delete(server: &Server, uri: &str, token: &str) -> TestResult<Answer> {
    server
        .send("DELETE", uri, token, CLIENT, &Value::Null)
        .await
}

/// Asks for the libraries of the profiles named in the headers.
async fn libraries(server: &Server, token: &str, profiles: &[&str]) -> TestResult<Answer> {
    let mut request = Request::builder()
        .uri("/api/v1/libraries")
        .header(header::AUTHORIZATION, format!("Bearer {token}"));
    for profile in profiles {
        request = request.header("X-Profile-Id", *profile);
    }
    server.answer(request.body(Body::empty())?).await
}

fn id(answer: &Answer) -> TestResult<String> {
    Ok(answer.body["id"].as_str().ok_or("no ID")?.into())
}

fn names(answer: &Answer) -> Vec<&str> {
    let items = answer.body["items"].as_array();
    let names = items.into_iter().flatten().map(|item| &item["name"]);
    names.filter_map(Value::as_str).collect()
}

/// A server, the token of its administrator and the IDs of two libraries.
async fn with_libraries() -> TestResult<(Server, String, [String; 2])> {
    let server = Server::new().await?;
    let (admin, _) = server.sign_in("tavi").await?;
    let mut ids = Vec::new();
    for name in ["Comics", "Children"] {
        let folder = server.folder.path().join(name);
        fs::create_dir(&folder)?;
        let library = json!({"name": name, "root_path": folder, "default_kind": "comic"});
        let added = server.post("admin/libraries", &admin, &library).await?;
        assert_eq!(added.status, 201, "{}", added.body);
        ids.push(id(&added)?);
    }
    let ids = ids.try_into().map_err(|_| "expected two libraries")?;
    Ok((server, admin, ids))
}

#[tokio::test]
async fn a_profile_sees_only_its_libraries() -> TestResult {
    let (server, admin, [comics, children]) = with_libraries().await?;
    let parent = server.profile.0.to_string();

    // An administrator manages every library, but their profile has its own scope.
    let nothing = libraries(&server, &admin, &[&parent]).await?;
    assert_eq!(nothing.body, json!({"items": [], "next_cursor": null}));
    let own = server.get("account", &admin).await?.body;
    assert_eq!(own["is_admin"], true);
    let account = format!("admin/accounts/{}", own["id"].as_str().ok_or("no ID")?);
    let both = json!({"library_ids": [comics, children]});
    let changed = patch(&server, &account, &admin, &both).await?;
    assert_eq!(changed.body["library_ids"], both["library_ids"]);
    let own = server.get("account", &admin).await?.body;
    assert_eq!(own["libraries"][0], json!({"id": comics, "name": "Comics"}));

    let parent_uri = format!("profiles/{parent}");
    let changed = patch(&server, &parent_uri, &admin, &both).await?;
    assert_eq!(changed.body["name"], "Tavi");
    let child = json!({"name": "Child", "library_ids": [children]});
    let child = id(&server.post("profiles", &admin, &child).await?)?;
    let listed = server.get("profiles", &admin).await?;
    assert_eq!(names(&listed), ["Tavi", "Child"]);
    let seen = libraries(&server, &admin, &[&parent]).await?;
    assert_eq!(names(&seen), ["Comics", "Children"]);
    let seen = libraries(&server, &admin, &[&child]).await?;
    assert_eq!(names(&seen), ["Children"]);
    assert_eq!(
        seen.body["items"][0],
        json!({"id": children, "name": "Children"})
    );

    // A library taken from the account and given back stays hidden.
    for scope in [json!({"library_ids": [comics]}), both] {
        patch(&server, &account, &admin, &scope).await?;
        assert_eq!(
            names(&libraries(&server, &admin, &[&child]).await?),
            [""; 0]
        );
    }

    let gone = delete(&server, &format!("profiles/{child}"), &admin).await?;
    assert_eq!(gone.status, 204);
    let last = delete(&server, &parent_uri, &admin).await?;
    assert_eq!(kind(&last), (409, "last-profile"));
    Ok(())
}

#[tokio::test]
async fn a_request_names_a_profile_of_its_account() -> TestResult {
    let (server, admin, _) = with_libraries().await?;
    let own = server.profile.0.to_string();
    let (mira, _) = server.sign_in("mira").await?;

    let missing = libraries(&server, &mira, &[]).await?;
    assert_eq!(kind(&missing), (400, "invalid-request"));
    let foreign = libraries(&server, &mira, &[&own]).await?;
    assert_eq!(kind(&foreign), (400, "invalid-request"));
    for wrong in [&["999"][..], &["nonsense"], &[&own, &own]] {
        let answer = libraries(&server, &mira, wrong).await?;
        assert_eq!(answer.body, foreign.body, "{wrong:?}");
    }

    // A device limited to a profile can't choose another or manage anything, even when
    // its account is an administrator.
    let new = json!({"device_name": "Reader", "profile_id": own});
    let code = server.post("pairing-codes", &admin, &new).await?;
    let code = json!({"code": code.body["code"]});
    let (reader, _) = connected(&server.post("tokens/pair", "", &code).await?)?;
    let second = json!({"name": "Second"});
    let second = id(&server.post("profiles", &admin, &second).await?)?;
    assert_eq!(libraries(&server, &reader, &[]).await?.status, 200);
    assert_eq!(libraries(&server, &reader, &[&own]).await?.status, 200);
    let version = json!({"version": env!("CARGO_PKG_VERSION")});
    assert_eq!(server.get("server", &reader).await?.body, version);
    for other in [&second, "999"] {
        let answer = libraries(&server, &reader, &[other]).await?;
        assert_eq!(kind(&answer), (403, "forbidden"));
    }
    for uri in [
        "account",
        "profiles",
        "admin/libraries",
        "admin/accounts",
        "admin/jobs",
        "admin/server",
    ] {
        let answer = server.get(uri, &reader).await?;
        assert_eq!(kind(&answer), (403, "forbidden"), "{uri}");
    }

    // It is disconnected with its profile.
    let gone = delete(&server, &format!("profiles/{own}"), &admin).await?;
    assert_eq!(gone.status, 204);
    assert_eq!(libraries(&server, &reader, &[]).await?.status, 401);
    Ok(())
}

#[tokio::test]
async fn a_reader_shares_only_what_the_account_has() -> TestResult {
    let (server, admin, [comics, children]) = with_libraries().await?;
    let new = json!({"login": "senvar", "password": PASSWORD, "library_ids": [children]});
    let added = server.post("admin/accounts", &admin, &new).await?;
    assert_eq!(
        (added.status, &added.body["is_admin"]),
        (201, &json!(false))
    );
    assert!(!added.body.to_string().contains("argon2"));
    let (reader, _) = server.sign_in("senvar").await?;

    for (method, uri) in [
        ("GET", "admin/libraries"),
        ("POST", "admin/libraries"),
        ("PATCH", "admin/libraries/1"),
        ("DELETE", "admin/libraries/1"),
        ("GET", "admin/accounts"),
        ("POST", "admin/accounts"),
        ("PATCH", "admin/accounts/1"),
        ("DELETE", "admin/accounts/1"),
        ("POST", "admin/libraries/1/scans"),
        ("GET", "admin/libraries/1/problems"),
        ("GET", "admin/jobs"),
        ("GET", "admin/server"),
    ] {
        let answer = server
            .send(method, uri, &reader, CLIENT, &json!({}))
            .await?;
        assert_eq!(kind(&answer), (403, "forbidden"), "{method} {uri}");
        let answer = server.send(method, uri, "", CLIENT, &json!({})).await?;
        assert_eq!(kind(&answer), (401, "unauthorized"), "{method} {uri}");
    }

    let first = server.get("profiles", &reader).await?.body;
    assert_eq!(first["items"][0]["name"], "senvar");
    let first = first["items"][0]["id"].as_str().ok_or("no ID")?;
    let uri = format!("profiles/{first}");
    let allowed = patch(&server, &uri, &reader, &json!({"library_ids": [children]})).await?;
    assert_eq!(allowed.status, 200);
    let foreign = patch(&server, &uri, &reader, &json!({"library_ids": [comics]})).await?;
    let missing = patch(&server, &uri, &reader, &json!({"library_ids": ["999"]})).await?;
    assert_eq!(kind(&foreign), (400, "invalid-request"));
    assert_eq!(foreign.body, missing.body);

    let version = server.get("server", "").await?;
    assert_eq!(kind(&version), (401, "unauthorized"));

    // Nobody reaches a profile of another account.
    let profile = format!("profiles/{}", server.profile.0);
    for uri in [&*profile, "profiles/999", "profiles/nonsense"] {
        let change = patch(&server, uri, &reader, &json!({"name": "Mine"})).await?;
        assert_eq!(kind(&change), (404, "not-found"), "{uri}");
        assert_eq!(delete(&server, uri, &reader).await?.status, 404, "{uri}");
    }
    Ok(())
}

#[tokio::test]
async fn an_administrator_manages_accounts() -> TestResult {
    let server = Server::new().await?;
    let (admin, _) = server.sign_in("tavi").await?;
    let (mira, _) = server.sign_in("mira").await?;
    let accounts = server.get("admin/accounts?limit=1", &admin).await?.body;
    let tavi = accounts["items"][0]["id"].as_str().ok_or("no ID")?;
    let next = accounts["next_cursor"].as_str().ok_or("no cursor")?;
    let uri = format!("admin/accounts?cursor={next}");
    let accounts = server.get(&uri, &admin).await?.body;
    let mira_id = accounts["items"][0]["id"].as_str().ok_or("no ID")?;
    let (tavi, mira_uri) = (
        format!("admin/accounts/{tavi}"),
        format!("admin/accounts/{mira_id}"),
    );

    let demoted = patch(&server, &tavi, &admin, &json!({"is_admin": false})).await?;
    assert_eq!(kind(&demoted), (409, "last-administrator"));
    let deleted = delete(&server, &tavi, &admin).await?;
    assert_eq!(kind(&deleted), (409, "last-administrator"));
    let taken = patch(&server, &mira_uri, &admin, &json!({"login": "tavi"})).await?;
    assert_eq!(kind(&taken), (409, "login-taken"));

    let mut account = json!({"login": "senvar", "password": "short"});
    let short = server.post("admin/accounts", &admin, &account).await?;
    assert_eq!(kind(&short), (400, "invalid-request"));
    let detail = short.body["detail"].as_str().ok_or("no detail")?;
    assert!(detail.starts_with("password: "), "{detail}");
    account["password"] = json!(PASSWORD);
    account["login"] = json!(" senvar");
    assert_eq!(
        server
            .post("admin/accounts", &admin, &account)
            .await?
            .status,
        400
    );
    for wrong in [
        json!({"login": null}),
        json!({"colour": 1}),
        json!({"is_admin": "yes"}),
    ] {
        let answer = patch(&server, &mira_uri, &admin, &wrong).await?;
        assert_eq!(kind(&answer), (400, "invalid-request"), "{wrong}");
    }
    let nobody = patch(&server, "admin/accounts/999", &admin, &json!({})).await?;
    assert_eq!(nobody.status, 404);

    // A new role works at once, and a deleted account is signed out.
    assert_eq!(server.get("admin/accounts", &mira).await?.status, 403);
    let promoted = patch(&server, &mira_uri, &admin, &json!({"is_admin": true})).await?;
    assert_eq!(promoted.body["is_admin"], true);
    assert_eq!(delete(&server, &tavi, &mira).await?.status, 204);
    assert_eq!(server.get("admin/accounts", &admin).await?.status, 401);
    let gone = server
        .post("tokens", "", &sign_in("tavi", PASSWORD))
        .await?;
    assert_eq!(kind(&gone), (401, "wrong-password"));
    Ok(())
}

#[tokio::test]
async fn a_library_needs_its_own_folder() -> TestResult {
    let (server, admin, [comics, _]) = with_libraries().await?;
    let folder = server.folder.path();
    fs::create_dir(folder.join("Comics/New"))?;
    fs::write(folder.join("file"), "")?;
    let library =
        |root_path: Value| json!({"name": "New", "root_path": root_path, "default_kind": "comic"});
    for taken in ["Comics", "Comics/New", "Children/../Comics", ""] {
        let body = library(json!(folder.join(taken)));
        let answer = server.post("admin/libraries", &admin, &body).await?;
        assert_eq!(kind(&answer), (409, "folder-taken"), "{taken}");
    }
    for wrong in [
        json!(folder.join("missing")),
        json!(folder.join("file")),
        json!("Comics"),
        json!(""),
    ] {
        let answer = server
            .post("admin/libraries", &admin, &library(wrong))
            .await?;
        assert_eq!(kind(&answer), (400, "invalid-request"));
    }

    let uri = format!("admin/libraries/{comics}");
    let change = json!({"name": "Manga", "root_path": folder.join("Comics/New")});
    let changed = patch(&server, &uri, &admin, &change).await?;
    assert_eq!(
        (changed.status, &changed.body["name"]),
        (200, &json!("Manga"))
    );
    let path = changed.body["root_path"].as_str().ok_or("no path")?;
    assert_eq!(
        path,
        fs::canonicalize(folder.join("Comics/New"))?
            .to_str()
            .ok_or("path")?
    );
    let kind_is_wrong = patch(&server, &uri, &admin, &json!({"default_kind": "film"})).await?;
    assert_eq!(kind(&kind_is_wrong), (400, "invalid-request"));

    assert_eq!(delete(&server, &uri, &admin).await?.status, 204);
    assert_eq!(delete(&server, &uri, &admin).await?.status, 404);
    assert_eq!(patch(&server, &uri, &admin, &json!({})).await?.status, 404);
    assert!(
        folder.join("Comics/New").is_dir(),
        "files are never touched"
    );
    Ok(())
}
