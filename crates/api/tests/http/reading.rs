// SPDX-License-Identifier: AGPL-3.0-only

//! Progress and history (ADR-0041, ADR-0077), and the whole way of stage 2 from signing in
//! to the saved place, over HTTP.

use axum::{
    body::Body,
    http::{Request, header},
};
use serde_json::{Value, json};

use crate::{
    catalogue::{COMICS, Reader, with_comics},
    server::{Answer, TestResult, kind},
};

/// A moment on this day, in the past.
fn on(day: u32) -> String {
    format!("2026-01-{day:02}T12:00:00.000Z")
}

fn page(index: u32) -> Value {
    json!({"type": "page", "index": index})
}

impl Reader {
    async fn send_as(
        &self,
        profile: &str,
        method: &str,
        uri: &str,
        body: &Value,
    ) -> TestResult<Answer> {
        let request = Request::builder()
            .method(method)
            .uri(format!("/api/v1/{uri}"))
            .header(header::AUTHORIZATION, format!("Bearer {}", self.token))
            .header(header::CONTENT_TYPE, "application/json")
            .header("X-Profile-Id", profile);
        let request = request.body(Body::from(body.to_string()))?;
        self.server.answer(request).await
    }

    async fn send(&self, method: &str, uri: &str, body: &Value) -> TestResult<Answer> {
        let profile = self.server.profile.0.to_string();
        self.send_as(&profile, method, uri, body).await
    }

    /// Reports a page and returns the answer.
    async fn read(&self, rendition: &str, index: u32, at: &str) -> TestResult<Value> {
        let body = json!({"position": page(index), "read_at": at});
        let uri = format!("renditions/{rendition}/progress");
        let answer = self.send("PUT", &uri, &body).await?;
        assert_eq!(answer.status, 200, "{}", answer.body);
        assert_eq!(answer.body, self.get(&uri).await?.body);
        Ok(answer.body)
    }
}

#[tokio::test]
async fn the_whole_way_from_a_token_to_the_saved_place() -> TestResult {
    let (reader, [comics, _]) = with_comics(COMICS).await?;
    let series = reader.get("series?q=lantern").await?.body;
    let series = series["items"][0]["id"].as_str().ok_or("no series")?;
    let works = reader.get(&format!("works?series_id={series}")).await?.body;
    let work = works["items"][0]["id"].as_str().ok_or("no work")?;
    let work = format!("works/{work}");
    let found = reader.get(&work).await?.body;
    let rendition = &found["editions"][0]["renditions"][0];
    let nothing = json!({
        "position": null, "fraction": null, "is_read": false, "times_read": 0,
        "last_finished_at": null, "updated_at": null,
    });
    assert_eq!(rendition["progress"], nothing);
    let id = rendition["id"].as_str().ok_or("no rendition")?;
    let rendition = format!("renditions/{id}");
    assert_eq!(reader.get(&rendition).await?.body["progress"], nothing);
    let request = Request::builder()
        .uri(format!("/api/v1/{rendition}/pages/2"))
        .header(header::AUTHORIZATION, format!("Bearer {}", reader.token))
        .header("X-Profile-Id", reader.server.profile.0.to_string());
    let sent = reader.server.raw(request.body(Body::empty())?).await?;
    assert_eq!(sent.0, 200);

    let saved = reader.read(id, 2, &on(5)).await?;
    let expected = json!({
        "position": page(2), "fraction": 0.5, "is_read": false, "times_read": 0,
        "last_finished_at": null, "updated_at": on(5),
    });
    assert_eq!(saved, expected);
    // A phone that was offline sends an older place.
    assert_eq!(reader.read(id, 4, &on(4)).await?, expected);
    let found = reader.get(&work).await?.body;
    assert_eq!(found["editions"][0]["renditions"][0]["progress"], expected);
    assert_eq!(reader.get(&rendition).await?.body["progress"], expected);

    // The other profile of the account has its own place.
    let child = json!({"name": "Child", "library_ids": [comics]});
    let child = reader
        .server
        .post("profiles", &reader.token, &child)
        .await?;
    let child = child.body["id"].as_str().ok_or("no profile")?.to_owned();
    let progress = format!("{rendition}/progress");
    let own = reader
        .send_as(&child, "GET", &progress, &Value::Null)
        .await?;
    assert_eq!((own.status, own.body), (200, nothing));

    // Nobody uses the profile of someone else.
    let (mira, _) = reader.server.sign_in("mira").await?;
    let mira = Reader {
        server: reader.server,
        token: mira,
    };
    let foreign = mira.send("GET", &progress, &Value::Null).await?;
    assert_eq!(kind(&foreign), (400, "invalid-request"));
    // A profile without the library doesn't learn that the comic exists.
    let profiles = mira.server.get("profiles", &mira.token).await?.body;
    let own = profiles["items"][0]["id"].as_str().ok_or("no profile")?;
    let report = json!({"position": page(0), "read_at": on(1)});
    let session = json!({
        "client_id": "1", "started_at": on(1), "ended_at": on(1),
        "start_position": page(0), "end_position": page(0),
    });
    for (method, uri, body) in [
        ("GET", work, Value::Null),
        ("GET", rendition.clone(), Value::Null),
        ("GET", format!("{rendition}/pages/0"), Value::Null),
        ("GET", progress.clone(), Value::Null),
        ("PUT", progress.clone(), report),
        (
            "DELETE",
            format!("{progress}?marked_at={}", on(1)),
            Value::Null,
        ),
        ("GET", format!("{rendition}/readings"), Value::Null),
        (
            "POST",
            format!("{rendition}/readings"),
            json!({"started_at": on(1)}),
        ),
        ("POST", format!("{rendition}/sessions"), session),
    ] {
        let hidden = mira.send_as(own, method, &uri, &body).await?;
        assert_eq!(kind(&hidden), (404, "not-found"), "{method} {uri}");
    }
    Ok(())
}

#[tokio::test]
async fn reading_again_keeps_the_history() -> TestResult {
    let (reader, _) = with_comics(COMICS).await?;
    let id = reader.rendition("lantern").await?;
    let readings = format!("renditions/{id}/readings");
    let sessions = format!("renditions/{id}/sessions");

    // Six pages, so the first one is the start and the second is past a quarter.
    reader.read(&id, 0, &on(1)).await?;
    reader.read(&id, 5, &on(2)).await?;
    reader.read(&id, 0, &on(8)).await?;
    let session = json!({
        "client_id": "phone 1", "started_at": on(8), "ended_at": on(9),
        "start_position": page(0), "end_position": page(1),
    });
    for _ in 0..2 {
        let saved = reader.send("POST", &sessions, &session).await?;
        assert_eq!(saved.status, 204, "{}", saved.body);
    }
    let again = reader.read(&id, 1, &on(9)).await?;
    assert_eq!(
        (&again["is_read"], &again["times_read"]),
        (&json!(true), &json!(1))
    );
    let twice = reader.read(&id, 5, &on(10)).await?;
    assert_eq!(twice["times_read"], 2);
    assert_eq!(twice["last_finished_at"], on(10));
    let started = json!({"started_at": on(20)});
    for _ in 0..2 {
        let answer = reader.send("POST", &readings, &started).await?;
        assert_eq!(answer.body["position"], page(0), "{}", answer.body);
    }

    let list = reader.get(&readings).await?.body;
    let times: Vec<_> = list["items"].as_array().ok_or("no items")?.iter().collect();
    let times = times
        .iter()
        .map(|item| json!([item["started_at"], item["finished_at"], item["is_open"]]));
    assert_eq!(
        times.collect::<Vec<_>>(),
        [
            json!([on(1), on(2), false]),
            json!([on(8), on(10), false]),
            json!([on(20), null, true]),
        ]
    );

    // Marking as not read keeps the history, and deleting it keeps the place.
    let progress = format!("renditions/{id}/progress");
    let mark = format!("{progress}?marked_at={}", on(21));
    let marked = reader.send("DELETE", &mark, &Value::Null).await?.body;
    assert_eq!(
        (&marked["position"], &marked["is_read"]),
        (&Value::Null, &json!(false))
    );
    assert_eq!(marked["times_read"], 2);
    let latest = reader.read(&id, 5, &on(22)).await?;
    assert_eq!(latest["times_read"], 3);

    let first = list["items"][0]["id"].as_str().ok_or("no reading")?;
    let first = format!("readings/{first}");
    let child = json!({"name": "Child"});
    let child = reader
        .server
        .post("profiles", &reader.token, &child)
        .await?;
    let child = child.body["id"].as_str().ok_or("no profile")?;
    let foreign = reader
        .send_as(child, "DELETE", &first, &Value::Null)
        .await?;
    assert_eq!(kind(&foreign), (404, "not-found"));
    assert_eq!(
        reader.send("DELETE", &first, &Value::Null).await?.status,
        204
    );
    let gone = reader.send("DELETE", &first, &Value::Null).await?;
    assert_eq!(kind(&gone), (404, "not-found"));
    assert_eq!(reader.get(&progress).await?.body["times_read"], 2);

    let all = reader.send("DELETE", "readings", &Value::Null).await?;
    assert_eq!(all.status, 204);
    assert_eq!(reader.get(&readings).await?.body["items"], json!([]));
    let kept = reader.get(&progress).await?.body;
    assert_eq!(
        (&kept["is_read"], &kept["times_read"]),
        (&json!(true), &json!(0))
    );
    assert_eq!(kept["position"], page(5));

    Ok(())
}

#[tokio::test]
async fn history_is_optional_and_can_be_corrected() -> TestResult {
    let (reader, _) = with_comics(COMICS).await?;
    let id = reader.rendition("lantern").await?;
    let readings = format!("renditions/{id}/readings");
    let progress = format!("renditions/{id}/progress");

    // Without history only the place is saved.
    let uri = format!("profiles/{}", reader.server.profile.0);
    let off = reader
        .send("PATCH", &uri, &json!({"saves_history": false}))
        .await?;
    assert_eq!(off.body["saves_history"], false, "{}", off.body);
    reader.read(&id, 0, &on(23)).await?;
    reader.read(&id, 5, &on(24)).await?;
    assert_eq!(reader.get(&readings).await?.body["items"], json!([]));

    // Deleting the only finished reading corrects a mistake.
    reader
        .send("PATCH", &uri, &json!({"saves_history": true}))
        .await?;
    let mark = format!("{progress}?marked_at={}", on(25));
    reader.send("DELETE", &mark, &Value::Null).await?;
    assert_eq!(reader.read(&id, 5, &on(26)).await?["is_read"], true);
    let only = reader.list(&readings, "id").await?;
    let only = format!("readings/{}", only[0].as_str().ok_or("no reading")?);
    assert_eq!(
        reader.send("DELETE", &only, &Value::Null).await?.status,
        204
    );
    let corrected = reader.get(&progress).await?.body;
    assert_eq!(
        (&corrected["is_read"], &corrected["position"]),
        (&json!(false), &Value::Null)
    );
    Ok(())
}

#[tokio::test]
async fn wrong_places_and_times_are_rejected() -> TestResult {
    let (reader, _) = with_comics(COMICS).await?;
    let id = reader.rendition("lantern").await?;
    let progress = format!("renditions/{id}/progress");
    let minutes = |minutes: i64| -> TestResult<String> {
        let moment = jiff::Timestamp::now() + jiff::SignedDuration::from_mins(minutes);
        Ok(moment.to_string())
    };
    let report = |position: Value, at: &str| json!({"position": position, "read_at": at});

    // A clock that is a little fast is fine, and its time becomes the current one.
    let before = minutes(0)?;
    let saved = reader
        .send("PUT", &progress, &report(page(1), &minutes(3)?))
        .await?;
    let updated: jiff::Timestamp = saved.body["updated_at"]
        .as_str()
        .ok_or("no time")?
        .parse()?;
    assert!(
        updated.to_string() < minutes(1)?,
        "{updated}, asked at {before}"
    );

    let ahead = minutes(10)?;
    let mut answers = Vec::new();
    for body in [
        report(page(6), &on(1)),
        report(json!({"type": "page", "index": -1}), &on(1)),
        report(json!({"type": "page", "index": 1, "share": 1}), &on(1)),
        report(json!({"type": "time", "ms": 1}), &on(1)),
        report(page(1), "yesterday"),
        report(page(1), &ahead),
        json!({"position": page(1)}),
        json!({"position": page(1), "read_at": on(1), "fraction": 0.5}),
    ] {
        answers.push((body.clone(), reader.send("PUT", &progress, &body).await?));
    }
    let start = json!({"started_at": ahead});
    let uri = format!("renditions/{id}/readings");
    answers.push((start.clone(), reader.send("POST", &uri, &start).await?));
    let session = |client: &str, from: &str, to: &str, last: u32| {
        json!({
            "client_id": client, "started_at": from, "ended_at": to,
            "start_position": page(0), "end_position": page(last),
        })
    };
    let uri = format!("renditions/{id}/sessions");
    for body in [
        session("", &on(1), &on(2), 1),
        session("1", &on(2), &on(1), 1),
        session("1", &on(1), &ahead, 1),
        session("1", &on(1), &on(2), 6),
    ] {
        answers.push((body.clone(), reader.send("POST", &uri, &body).await?));
    }
    for query in ["", "?marked_at=1", &format!("?marked_at={ahead}")] {
        let uri = format!("{progress}{query}");
        let answer = reader.send("DELETE", &uri, &Value::Null).await?;
        answers.push((json!(uri), answer));
    }
    for (body, answer) in answers {
        assert_eq!(kind(&answer), (400, "invalid-request"), "{body}");
    }
    assert_eq!(reader.get(&progress).await?.body, saved.body);
    Ok(())
}
