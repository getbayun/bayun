// SPDX-License-Identifier: AGPL-3.0-only

//! Covers (ADR-0074), over HTTP and with real images.

use std::{fs, io::Cursor, time::Duration};

use axum::{
    body::{Body, Bytes},
    http::{HeaderMap, Request, header},
};
use image::{DynamicImage, ImageFormat, Rgb, RgbImage};
use serde_json::{Value, json};
use tokio::time::{sleep, timeout};

use crate::{
    catalogue::{COMICS, Reader, with_comics},
    pages::archive,
    server::{TestResult, kind},
};

const SENVAR: &str = "Übel Senvar (2018-2026)";

fn picture(shade: u8) -> TestResult<Vec<u8>> {
    let image = RgbImage::from_pixel(600, 900, Rgb([shade, 0, 0]));
    let mut file = Cursor::new(Vec::new());
    DynamicImage::from(image).write_to(&mut file, ImageFormat::Png)?;
    Ok(file.into_inner())
}

impl Reader {
    async fn image(&self, address: &str) -> TestResult<(u16, HeaderMap, Bytes)> {
        let request = Request::builder()
            .uri(address)
            .header(header::AUTHORIZATION, format!("Bearer {}", self.token))
            .header("X-Profile-Id", self.server.profile.0.to_string());
        self.server.raw(request.body(Body::empty())?).await
    }

    /// The cover of a series when it is ready and other than `old`.
    async fn cover(&self, series: &str, old: &Value) -> TestResult<Value> {
        let uri = format!("series?q={series}");
        let wait = async {
            loop {
                let cover = self.list(&uri, "cover").await?.remove(0);
                if cover != Value::Null && cover != *old {
                    return TestResult::Ok(cover);
                }
                sleep(Duration::from_millis(20)).await;
            }
        };
        timeout(Duration::from_secs(60), wait).await?
    }
}

fn address<'a>(cover: &'a Value, size: &str) -> TestResult<&'a str> {
    Ok(cover[size].as_str().ok_or("no address")?)
}

#[tokio::test]
async fn a_page_has_a_thumbnail_when_someone_asks() -> TestResult {
    let (reader, _) = with_comics(COMICS).await?;
    let id = reader.rendition("lantern").await?;
    let path = reader.file("Moon-Lantern/Moon-Lantern 001.cbz");
    let page = picture(200)?;
    let images = [
        ("1.png", &*page),
        ("2.avif", b"\0\0\0\x20ftypavif\0\0\0\0"),
        ("3.png", &page[..60]),
    ];
    archive(path.clone(), &images)?;
    reader.server.scans.start().await?;
    let address = |page: &str| format!("/api/v1/renditions/{id}/pages/{page}/thumbnail");

    // Until the scan ends, the file isn't the one that the server knows.
    let wait = async {
        loop {
            let (status, headers, image) = reader.image(&address("0")).await?;
            if status == 200 {
                return TestResult::Ok((headers, image));
            }
            sleep(Duration::from_millis(20)).await;
        }
    };
    let (headers, image) = timeout(Duration::from_secs(60), wait).await??;
    assert_eq!(headers[header::CONTENT_TYPE], "image/jpeg");
    assert_eq!(headers[header::X_CONTENT_TYPE_OPTIONS], "nosniff");
    assert_eq!(headers[header::CACHE_CONTROL], "private, no-cache");
    let image = image::load_from_memory_with_format(&image, ImageFormat::Jpeg)?;
    assert_eq!((image.width(), image.height()), (240, 360));

    for (page, status, problem) in [
        ("1", 404, "no-thumbnail"),
        ("2", 500, "page-unreadable"),
        ("3", 404, "not-found"),
        ("x", 404, "not-found"),
    ] {
        let address = address(page);
        let answer = reader.get(address.trim_start_matches("/api/v1/")).await?;
        assert_eq!(kind(&answer), (status, problem), "{page}");
    }

    // The client has it, so neither the disk nor any work is needed.
    reader.server.scans.stop().await;
    fs::remove_file(path)?;
    let known = Request::builder()
        .uri(address("0"))
        .header(header::AUTHORIZATION, format!("Bearer {}", reader.token))
        .header("X-Profile-Id", reader.server.profile.0.to_string())
        .header(header::IF_NONE_MATCH, &headers[header::ETAG]);
    let (status, _, body) = reader.server.raw(known.body(Body::empty())?).await?;
    assert_eq!((status, &*body), (304, &b""[..]));
    assert_eq!(reader.image(&address("0")).await?.0, 503);
    Ok(())
}

#[tokio::test]
async fn a_series_has_the_cover_of_its_first_work_that_has_one() -> TestResult {
    let (reader, libraries) = with_comics(COMICS).await?;
    // Other files hold no images. The first volume is one of them.
    let volume = format!("{SENVAR}/Übel Senvar v02 (2020).cbz");
    archive(reader.file(&volume), &[("1.png", &picture(200)?)])?;
    reader.server.scans.start().await?;

    let cover = reader.cover("senvar", &Value::Null).await?;
    for (size, width, height) in [("small", 240, 360), ("large", 480, 720)] {
        let (status, headers, image) = reader.image(address(&cover, size)?).await?;
        assert_eq!(status, 200);
        assert_eq!(headers[header::CONTENT_TYPE], "image/jpeg");
        assert_eq!(headers[header::X_CONTENT_TYPE_OPTIONS], "nosniff");
        let caching = headers[header::CACHE_CONTROL].to_str()?;
        assert_eq!(caching, "private, max-age=31536000, immutable");
        let image = image::load_from_memory_with_format(&image, ImageFormat::Jpeg)?;
        assert_eq!((image.width(), image.height()), (width, height));
    }
    let id = reader.list("series?q=senvar", "id").await?;
    let id = id[0].as_str().ok_or("no ID")?;
    let series = reader.get(&format!("series/{id}")).await?.body;
    assert_eq!(series["cover"], cover);
    let works = format!("works?series_id={id}");
    let covers = reader.list(&works, "cover").await?;
    assert_eq!(covers[..3], [Value::Null, cover.clone(), Value::Null]);
    let work = reader.list(&works, "id").await?;
    let work = format!("works/{}", work[1].as_str().ok_or("no ID")?);
    let work = reader.get(&work).await?.body;
    assert_eq!(work["editions"][0]["renditions"][0]["cover"], cover);

    // The administrator sees why the others have none, and how much space it takes.
    let problems = format!("admin/libraries/{}/problems", libraries[0]);
    let wait = async {
        while reader.list(&problems, "problem").await? != ["cover_unsupported"; 5] {
            sleep(Duration::from_millis(20)).await;
        }
        TestResult::Ok(())
    };
    timeout(Duration::from_secs(60), wait).await??;
    let server = reader.get("admin/server").await?.body;
    assert!(server["thumbnail_bytes"].as_i64() > Some(1000), "{server}");

    // Only the exact address works, and only for a profile that can read the comic.
    let small = address(&cover, "small")?;
    let (path, _) = small.split_once('?').ok_or("no parameters")?;
    for (wrong, status) in [
        (path.to_owned(), 400),
        (small.replace("small", "medium"), 400),
        (format!("{path}?size=small&version=../../bayun"), 404),
        (small.replace(path, "/api/v1/renditions/999/thumbnail"), 404),
    ] {
        assert_eq!(reader.image(&wrong).await?.0, status, "{wrong}");
    }
    let profile = format!("profiles/{}", reader.server.profile.0);
    let scope = json!({"library_ids": [libraries[1]]});
    let client = "203.0.113.1";
    let server = &reader.server;
    let changed = server.send("PATCH", &profile, &reader.token, client, &scope);
    assert_eq!(changed.await?.status, 200);
    let hidden = reader.get(small.trim_start_matches("/api/v1/")).await?;
    assert_eq!(kind(&hidden), (404, "not-found"));
    server.scans.stop().await;
    Ok(())
}

#[tokio::test]
async fn covers_follow_the_files_and_come_back_after_the_cache_is_deleted() -> TestResult {
    let (reader, _) = with_comics(COMICS).await?;
    let lantern = reader.file("Moon-Lantern/Moon-Lantern 001.cbz");
    archive(lantern.clone(), &[("1.png", &picture(50)?)])?;
    reader.server.scans.start().await?;
    let first = reader.cover("lantern", &Value::Null).await?;

    archive(lantern, &[("1.png", &picture(250)?)])?;
    let second = reader.cover("lantern", &first).await?;
    assert_eq!(reader.image(address(&first, "large")?).await?.0, 404);
    let (status, _, image) = reader.image(address(&second, "large")?).await?;
    assert_eq!(status, 200);

    fs::remove_dir_all(reader.server.folder.path().join("cache"))?;
    let wait = async {
        loop {
            let (status, headers, again) = reader.image(address(&second, "large")?).await?;
            match status {
                200 => return TestResult::Ok(again),
                503 => assert!(headers.contains_key(header::RETRY_AFTER)),
                // Until it is made again, there is none.
                status => assert_eq!(status, 404),
            }
            sleep(Duration::from_millis(20)).await;
        }
    };
    assert_eq!(timeout(Duration::from_secs(60), wait).await??, image);
    reader.server.scans.stop().await;
    Ok(())
}
