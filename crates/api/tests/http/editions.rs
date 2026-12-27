// SPDX-License-Identifier: AGPL-3.0-only

//! Correcting editions (ADR-0026), over HTTP.

use std::time::Duration;

use serde_json::{Value, json};
use tokio::time::{sleep, timeout};

use crate::{
    catalogue::{Reader, with_comics},
    server::{TestResult, kind},
};

const COMICS: [(&str, &[&str]); 2] = [
    (
        "Comics",
        &[
            "Senvar/Senvar v01 (2018).cbz",
            "Senvar/Senvar v02 (2019).cbz",
            "Moon-Lantern/Moon-Lantern 001.cbz",
        ],
    ),
    ("Hidden", &["Mira/Mira v01.cbz"]),
];

/// Asks for a scan and waits until `count` of them are finished.
async fn scanned(reader: &Reader, library: &str, count: usize) -> TestResult {
    let uri = format!("admin/libraries/{library}/scans");
    let asked = reader
        .server
        .post(&uri, &reader.token, &Value::Null)
        .await?;
    assert_eq!(asked.status, 202);
    let uri = format!("admin/jobs?state=finished&library_id={library}");
    let wait = async {
        while reader.list(&uri, "id").await?.len() < count {
            sleep(Duration::from_millis(20)).await;
        }
        TestResult::Ok(())
    };
    timeout(Duration::from_secs(30), wait).await?
}

#[tokio::test]
async fn a_correction_survives_a_scan() -> TestResult {
    let (reader, [library, _]) = with_comics(COMICS).await?;
    let series = reader.list("series?q=senvar", "id").await?[0].clone();
    let works = format!("works?series_id={}", series.as_str().ok_or("no ID")?);
    let work = reader.list(&works, "id").await?[0].clone();
    let work = format!("works/{}", work.as_str().ok_or("no ID")?);
    let before = reader.get(&work).await?.body["editions"][0].clone();
    assert_eq!(before["published"], "2018");
    assert_eq!(
        (&before["line"], &before["coverage"]),
        (&Value::Null, &json!([]))
    );
    let uri = format!("admin/editions/{}", before["id"].as_str().ok_or("no ID")?);

    let line = json!({"series_id": series, "name": "Deluxe", "number": "01"});
    let correction = json!({
        "title": " Senvar Deluxe ", "statement": "2nd revised edition", "edition_number": 2,
        "line": line, "language": "ja-Latn", "published": null,
        "coverage": [{"unit": "volume", "from": 1, "to": 3}],
    });
    let corrected = reader.patch(&uri, &correction).await?;
    assert_eq!(corrected.status, 200, "{}", corrected.body);
    let expected = json!({
        "id": before["id"], "kind": "comic", "title": "Senvar Deluxe",
        "statement": "2nd revised edition", "edition_number": 2,
        "line": {"series_id": series, "name": "Deluxe", "number": "1"},
        "language": "ja-Latn", "publisher": null, "published": null,
        "coverage": [{"unit": "volume", "from": 1.0, "to": 3.0}],
    });
    assert_eq!(corrected.body, expected);
    // Nothing is left out by an empty correction.
    assert_eq!(reader.patch(&uri, &json!({})).await?.body, expected);

    scanned(&reader, &library, 2).await?;
    let after = reader.get(&work).await?.body;
    let mut edition = after["editions"][0].clone();
    let formats = edition
        .as_object_mut()
        .and_then(|edition| edition.remove("renditions"));
    assert_eq!(formats.as_ref(), Some(&before["renditions"]));
    assert_eq!(edition, expected);
    assert_eq!(
        after["series"][0]["number"],
        Value::Null,
        "a collected volume"
    );
    assert_eq!(
        json!(reader.list(&works, "number").await?),
        json!(["2", null])
    );

    // The number is back after the scan that the correction asks for.
    let nothing = json!({"line": null, "coverage": []});
    let corrected = reader.patch(&uri, &nothing).await?.body;
    assert_eq!(
        (&corrected["line"], &corrected["coverage"]),
        (&Value::Null, &json!([]))
    );
    let wait = async {
        while reader.get(&work).await?.body["series"][0]["number"] != "1" {
            sleep(Duration::from_millis(20)).await;
        }
        TestResult::Ok(())
    };
    timeout(Duration::from_secs(30), wait).await?
}

#[tokio::test]
async fn wrong_corrections_change_nothing() -> TestResult {
    let (reader, _) = with_comics(COMICS).await?;
    let series = reader.list("series", "id").await?;
    let (lantern, senvar) = (&series[0], &series[1]);
    let works = format!("works?series_id={}", senvar.as_str().ok_or("no ID")?);
    let work = reader.list(&works, "id").await?[0].clone();
    let work = format!("works/{}", work.as_str().ok_or("no ID")?);
    let before = reader.get(&work).await?.body;
    let id = before["editions"][0]["id"].as_str().ok_or("no ID")?;
    let uri = format!("admin/editions/{id}");
    let volumes = |ranges: &[(f64, f64)]| {
        let ranges = ranges.iter();
        let ranges = ranges.map(|(from, to)| json!({"unit": "volume", "from": from, "to": to}));
        json!({"publisher": "Tavi", "coverage": ranges.collect::<Vec<_>>()})
    };
    for wrong in [
        json!({"publisher": " "}),
        json!({"publisher": "Tavi", "published": "May 2026"}),
        json!({"publisher": "Tavi", "edition_number": 0}),
        json!({"publisher": "Tavi", "coverage": null}),
        json!({"publisher": "Tavi", "colour": "red"}),
        json!({"publisher": "Tavi", "line": {"series_id": lantern, "name": "Deluxe"}}),
        json!({"publisher": "Tavi", "line": {"series_id": senvar, "name": ""}}),
        volumes(&[(3.0, 1.0)]),
        volumes(&[(1.0, 3.0), (1.0, 2.0)]),
        volumes(&[(5.0, 6.0), (1.0, 5.0)]),
    ] {
        let answer = reader.patch(&uri, &wrong).await?;
        assert_eq!(kind(&answer), (400, "invalid-request"), "{wrong}");
    }
    assert_eq!(reader.get(&work).await?.body, before);

    let right = json!({"publisher": "Tavi"});
    let missing = reader.patch("admin/editions/999", &right).await?;
    assert_eq!(kind(&missing), (404, "not-found"));
    let (mira, _) = reader.server.sign_in("mira").await?;
    let answer = reader
        .server
        .send("PATCH", &uri, &mira, "203.0.113.1", &right);
    assert_eq!(kind(&answer.await?), (403, "forbidden"));
    Ok(())
}
