// SPDX-License-Identifier: AGPL-3.0-only

//! Series, works and search (ADR-0033, ADR-0067, ADR-0076), over HTTP.

use std::{
    fs::{self, File},
    io::Write,
    path::Path,
    time::Duration,
};

use axum::{
    body::Body,
    http::{Request, header},
};
use serde_json::{Value, json};
use tokio::time::{sleep, timeout};
use zip::{ZipWriter, write::SimpleFileOptions};

use crate::server::{Answer, Server, TestResult, kind};

/// A signed-in administrator with one profile.
pub(crate) struct Reader {
    pub(crate) server: Server,
    pub(crate) token: String,
}

impl Reader {
    /// Reads as the profile. Every request of the catalogue names one.
    pub(crate) async fn get(&self, uri: &str) -> TestResult<Answer> {
        let request = Request::builder()
            .uri(format!("/api/v1/{uri}"))
            .header(header::AUTHORIZATION, format!("Bearer {}", self.token))
            .header("X-Profile-Id", self.server.profile.0.to_string());
        self.server.answer(request.body(Body::empty())?).await
    }

    /// The field of every item in a list.
    pub(crate) async fn list(&self, uri: &str, field: &str) -> TestResult<Vec<Value>> {
        let answer = self.get(uri).await?;
        assert_eq!(answer.status, 200, "{uri}: {}", answer.body);
        let items = answer.body["items"].as_array().ok_or("no items")?;
        Ok(items.iter().map(|item| item[field].clone()).collect())
    }

    async fn find(&self, text: &str) -> TestResult<Vec<Value>> {
        let uri = format!("series?q={}", encoded(text));
        self.list(&uri, "title").await
    }

    /// The same list read one item at a time.
    pub(crate) async fn one_by_one(&self, uri: &str, field: &str) -> TestResult<Vec<Value>> {
        let mut read = Vec::new();
        let mut next = format!("{uri}limit=1");
        loop {
            let part = self.get(&next).await?.body;
            read.push(part["items"][0][field].clone());
            let Some(cursor) = part["next_cursor"].as_str() else {
                return Ok(read);
            };
            next = format!("{uri}limit=1&cursor={}", encoded(cursor));
        }
    }

    pub(crate) async fn patch(&self, uri: &str, body: &Value) -> TestResult<Answer> {
        let client = "203.0.113.1";
        self.server
            .send("PATCH", uri, &self.token, client, body)
            .await
    }

    async fn delete(&self, uri: &str) -> TestResult<Answer> {
        let client = "203.0.113.1";
        self.server
            .send("DELETE", uri, &self.token, client, &Value::Null)
            .await
    }
}

pub(crate) fn encoded(text: &str) -> String {
    let bytes: Vec<_> = text.bytes().map(|byte| format!("%{byte:02X}")).collect();
    bytes.concat()
}

fn comic(path: &Path, pages: usize) -> TestResult {
    fs::create_dir_all(path.parent().ok_or("no folder")?)?;
    let mut archive = ZipWriter::new(File::create(path)?);
    for page in 0..pages {
        archive.start_file(format!("{page}.jpg"), SimpleFileOptions::default())?;
        // Different in every file, because the same contents mean a moved file.
        write!(archive, "{} {page}", path.display())?;
    }
    archive.finish()?;
    Ok(())
}

/// Adds libraries with comics and waits for their scans. The profile can read only the
/// first one.
pub(crate) async fn with_comics(
    libraries: [(&str, &[&str]); 2],
) -> TestResult<(Reader, [String; 2])> {
    let server = Server::new().await?;
    let (token, _) = server.sign_in("tavi").await?;
    let mut ids = Vec::new();
    for (name, comics) in libraries {
        let folder = server.folder.path().join(name);
        for (index, path) in comics.iter().enumerate() {
            comic(&folder.join(path), index + 1)?;
        }
        let library = json!({"name": name, "root_path": folder, "default_kind": "comic"});
        let added = server.post("admin/libraries", &token, &library).await?;
        ids.push(added.body["id"].as_str().ok_or("no ID")?.to_owned());
    }
    let wait = async {
        for id in &ids {
            let uri = format!("admin/jobs?state=finished&library_id={id}");
            while server.get(&uri, &token).await?.body["items"] == json!([]) {
                sleep(Duration::from_millis(20)).await;
            }
        }
        TestResult::Ok(())
    };
    timeout(Duration::from_secs(30), wait).await??;

    let account = server.get("account", &token).await?.body;
    let account = account["id"].as_str().ok_or("no ID")?;
    let profile = server.profile.0;
    for (uri, scope) in [
        (format!("admin/accounts/{account}"), &ids[..]),
        (format!("profiles/{profile}"), &ids[..1]),
    ] {
        let scope = json!({"library_ids": scope});
        let client = "203.0.113.1";
        let changed = server.send("PATCH", &uri, &token, client, &scope).await?;
        assert_eq!(changed.status, 200, "{}", changed.body);
    }
    let ids = ids.try_into().map_err(|_| "expected two libraries")?;
    Ok((Reader { server, token }, ids))
}

pub(crate) const COMICS: [(&str, &[&str]); 2] = [
    (
        "Comics",
        &[
            "Übel Senvar (2018-2026)/Übel Senvar c10.cbz",
            "Übel Senvar (2018-2026)/Übel Senvar c9.cbz",
            "Übel Senvar (2018-2026)/Übel Senvar v02 (2020).cbz",
            "Übel Senvar (2018-2026)/Übel Senvar v01 (2018).cbz",
            "Übel Senvar (2018-2026)/Extra.cbz",
            "Moon-Lantern/Moon-Lantern 001.cbz",
        ],
    ),
    ("Hidden", &["Mira/Mira v01.cbz"]),
];

#[tokio::test]
async fn works_of_a_series_are_in_the_order_of_reading() -> TestResult {
    let (reader, [comics, hidden]) = with_comics(COMICS).await?;
    let series = reader.get("series").await?.body;
    let senvar = &series["items"][1];
    let id = senvar["id"].as_str().ok_or("no ID")?;
    let expected = json!({
        "id": id, "title": "Übel Senvar (2018)", "work_count": 5, "volume_count": 2,
        "chapter_count": 2, "read_count": 0, "first_year": 2018, "last_year": 2020, "cover": null,
    });
    assert_eq!(*senvar, expected);

    let uri = format!("works?series_id={id}");
    let numbers = json!(["1", "2", "9", "10", null]);
    assert_eq!(json!(reader.list(&uri, "number").await?), numbers);
    let units = json!(["volume", "volume", "chapter", "chapter", null]);
    assert_eq!(json!(reader.list(&uri, "number_unit").await?), units);
    let paged = reader.one_by_one(&format!("{uri}&"), "number").await?;
    assert_eq!(json!(paged), numbers);

    let first = reader.get(&uri).await?.body["items"][0].clone();
    assert_eq!(first["kind"], "comic");
    assert_eq!(first["published"], "2018");
    assert_eq!(first["page_count"], 4);
    let work = first["id"].as_str().ok_or("no ID")?;
    let work = reader.get(&format!("works/{work}")).await?.body;
    let next = &work["series"][0]["next"];
    assert_eq!(next["number"], "2");
    let place = json!({
        "series_id": id, "title": "Übel Senvar (2018)", "number": "1", "number_unit": "volume",
        "next": next,
    });
    assert_eq!(work["series"], json!([place]));
    assert_eq!(work["editions"][0]["published"], "2018");
    let rendition = &work["editions"][0]["renditions"][0];
    assert_eq!(rendition["format"], "cbz");
    assert_eq!(rendition["page_count"], 4);

    // Without a series, works are sorted by title.
    let titles = reader.list("works", "title").await?;
    assert_eq!(titles.len(), 6);
    assert_eq!(titles[..2], ["Extra", "Moon-Lantern 001"]);
    assert_eq!(reader.one_by_one("works?", "title").await?, titles);
    for (query, count) in [
        ("q=ubel".to_owned(), 4),
        ("kind=comic".into(), 6),
        ("kind=ebook".into(), 0),
        (format!("library_id={comics}"), 6),
        (format!("library_id={hidden}"), 0),
    ] {
        let found = reader.list(&format!("works?{query}"), "id").await?;
        assert_eq!(found.len(), count, "{query}");
    }
    Ok(())
}

#[tokio::test]
async fn works_without_a_series_have_their_own_list() -> TestResult {
    let comics = &["Senvar/Senvar v01.cbz", "Solo.cbz"];
    let (reader, _) = with_comics([("Comics", comics), ("Hidden", &["Alone.cbz"])]).await?;
    assert_eq!(reader.list("works", "title").await?.len(), 2);
    let alone = "works?without_series=true";
    assert_eq!(reader.list(alone, "title").await?, ["Solo"]);
    let found = reader.get(&format!("{alone}&q=senvar")).await?.body;
    assert_eq!(found["items"], json!([]));
    Ok(())
}

#[tokio::test]
async fn a_series_is_found_by_any_of_its_titles() -> TestResult {
    let (reader, _) = with_comics(COMICS).await?;
    let senvar = "Übel Senvar (2018)";
    for (text, expected) in [
        ("ubel", &[senvar][..]),
        ("ÜBEL", &[senvar]),
        ("moonlantern", &["Moon-Lantern"]),
        ("moon LANTERN", &["Moon-Lantern"]),
        ("n", &["Moon-Lantern", senvar]),
        (" ", &["Moon-Lantern", senvar]),
        ("灯", &[]),
    ] {
        assert_eq!(reader.find(text).await?, expected, "{text}");
    }
    assert_eq!(
        reader.one_by_one("series?", "title").await?,
        ["Moon-Lantern", senvar]
    );

    let found = reader.list("series?q=ubel", "id").await?;
    let id = found[0].as_str().ok_or("no ID")?;
    let titles = format!("admin/series/{id}/titles");
    let kanji = json!({"title": " 灯港 ", "language": "ja"});
    let added = reader.server.post(&titles, &reader.token, &kanji).await?;
    assert_eq!(added.status, 201);
    let title = added.body["id"].as_str().ok_or("no ID")?;
    let expected = json!({"id": title, "title": "灯港", "language": "ja", "source": "manual"});
    assert_eq!(added.body, expected);
    let latin = json!({"title": "Tōkō Senvar"});
    let latin = reader.server.post(&titles, &reader.token, &latin).await?;
    assert_eq!(latin.body["language"], Value::Null);
    let details = reader.get(&format!("series/{id}")).await?.body;
    assert_eq!(details["title"], senvar);
    assert_eq!(details["other_titles"], json!([expected, latin.body]));
    for text in ["灯", "toko", "senvar"] {
        assert_eq!(reader.find(text).await?, [senvar], "{text}");
    }

    for taken in [&kanji, &json!({"title": senvar})] {
        let again = reader.server.post(&titles, &reader.token, taken).await?;
        assert_eq!(kind(&again), (409, "title-taken"));
    }
    for wrong in [
        json!({"title": " "}),
        json!({"title": "Tavi", "language": "in Polish"}),
        json!({"title": "Tavi", "source": "manual"}),
    ] {
        let answer = reader.server.post(&titles, &reader.token, &wrong).await?;
        assert_eq!(kind(&answer), (400, "invalid-request"), "{wrong}");
    }
    let title = format!("admin/titles/{title}");
    assert_eq!(reader.delete(&title).await?.status, 204);
    assert_eq!(reader.delete(&title).await?.status, 404);
    assert_eq!(reader.find("灯").await?, [""; 0]);
    Ok(())
}

#[tokio::test]
async fn a_series_from_another_library_stays_hidden() -> TestResult {
    let (reader, [_, hidden]) = with_comics(COMICS).await?;
    let (mira, _) = reader.server.sign_in("mira").await?;
    // The scan found it, but the profile can't read its library.
    let mut other = None;
    for id in 1..=3 {
        let uri = format!("admin/series/{id}/titles");
        let title = json!({"title": "Secret"});
        let added = reader.server.post(&uri, &reader.token, &title).await?;
        assert_eq!(added.status, 201);
        let refused = reader.server.post(&uri, &mira, &title).await?;
        assert_eq!(kind(&refused), (403, "forbidden"));
        if reader.get(&format!("series/{id}")).await?.status == 404 {
            other = Some(id);
        }
    }
    let other = other.ok_or("every series is visible")?;
    assert_eq!(reader.find("secret").await?.len(), 2);
    assert_eq!(reader.find("mira").await?, [""; 0]);
    for uri in [
        format!("series?library_id={hidden}"),
        format!("works?series_id={other}"),
    ] {
        assert_eq!(reader.list(&uri, "id").await?, [""; 0], "{uri}");
    }
    let mut answers = Vec::new();
    for id in 1..=8 {
        answers.push(reader.get(&format!("works/{id}")).await?.status);
    }
    assert_eq!(answers.iter().filter(|status| **status == 200).count(), 6);
    assert_eq!(answers.iter().filter(|status| **status == 404).count(), 2);

    for uri in [
        "series?cursor=1",
        "works?cursor=[1]",
        "works?kind=film",
        "series?kind=comic",
    ] {
        let answer = reader.get(uri).await?;
        assert_eq!(kind(&answer), (400, "invalid-request"), "{uri}");
    }
    Ok(())
}

#[tokio::test]
async fn another_scan_keeps_added_titles_and_hides_deleted_files() -> TestResult {
    let (reader, [comics, _]) = with_comics(COMICS).await?;
    let id = reader.list("series?q=moon", "id").await?[0].clone();
    let id = id.as_str().ok_or("no ID")?;
    let uri = format!("admin/series/{id}/titles");
    let title = json!({"title": "灯港", "language": "ja"});
    let added = reader.server.post(&uri, &reader.token, &title).await?;
    assert_eq!(added.status, 201);

    let folder = reader.server.folder.path().join("Comics");
    fs::rename(folder.join("Moon-Lantern"), folder.join("Sun-Lantern"))?;
    fs::remove_file(folder.join("Übel Senvar (2018-2026)/Übel Senvar v02 (2020).cbz"))?;
    let scans = format!("admin/libraries/{comics}/scans");
    let scan = reader.server.post(&scans, &reader.token, &Value::Null);
    assert_eq!(scan.await?.status, 202);
    let wait = async {
        while reader.find("sunlantern").await?.is_empty()
            || reader.list("works", "id").await?.len() > 5
        {
            sleep(Duration::from_millis(20)).await;
        }
        TestResult::Ok(())
    };
    timeout(Duration::from_secs(30), wait).await??;

    assert_eq!(reader.find("moon").await?, [""; 0]);
    assert_eq!(reader.find("灯").await?, ["Sun-Lantern"]);
    let details = reader.get(&format!("series/{id}")).await?.body;
    assert_eq!(details["other_titles"], json!([added.body]));
    // The deleted volume was the only one from 2020.
    let senvar = &reader.get("series?q=ubel").await?.body["items"][0];
    assert_eq!(senvar["volume_count"], 1);
    assert_eq!(senvar["last_year"], 2018);
    Ok(())
}
