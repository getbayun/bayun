// SPDX-License-Identifier: AGPL-3.0-only

//! The pages of comics (ADR-0017), over HTTP.

use std::{
    fs::{self, File},
    io::Write,
    path::PathBuf,
    time::Duration,
};

use axum::{
    body::{Body, Bytes},
    http::{HeaderMap, Request, header},
};
use serde_json::{Value, json};
use tokio::time::{sleep, timeout};
use zip::{CompressionMethod, ZipWriter, write::SimpleFileOptions};

use crate::{
    catalogue::{COMICS, Reader, with_comics},
    server::TestResult,
};

const LANTERN: &str = "Moon-Lantern/Moon-Lantern 001.cbz";

impl Reader {
    async fn page(
        &self,
        rendition: &str,
        number: &str,
        known: &str,
    ) -> TestResult<(u16, HeaderMap, Bytes)> {
        self.page_as(rendition, number, known, None).await
    }

    /// The page for a client that shows only these formats.
    async fn page_as(
        &self,
        rendition: &str,
        number: &str,
        known: &str,
        formats: Option<&str>,
    ) -> TestResult<(u16, HeaderMap, Bytes)> {
        let request = Request::builder()
            .uri(format!("/api/v1/renditions/{rendition}/pages/{number}"))
            .header(header::AUTHORIZATION, format!("Bearer {}", self.token))
            .header("X-Profile-Id", self.server.profile.0.to_string())
            .header(header::IF_NONE_MATCH, known);
        let request = match formats {
            Some(formats) => request.header("X-Bayun-Formats", formats),
            None => request,
        };
        self.server.raw(request.body(Body::empty())?).await
    }

    /// The rendition of the only work found by this text.
    pub(crate) async fn rendition(&self, text: &str) -> TestResult<String> {
        let id = self.list(&format!("works?q={text}"), "id").await?;
        let id = id[0].as_str().ok_or("no ID")?;
        let work = self.get(&format!("works/{id}")).await?.body;
        let id = work["editions"][0]["renditions"][0]["id"].as_str();
        Ok(id.ok_or("no ID")?.to_owned())
    }

    pub(crate) fn file(&self, path: &str) -> PathBuf {
        self.server.folder.path().join("Comics").join(path)
    }
}

pub(crate) fn archive(path: PathBuf, images: &[(&str, &[u8])]) -> TestResult {
    let mut archive = ZipWriter::new(File::create(path)?);
    let stored = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
    for (name, image) in images {
        archive.start_file(*name, stored)?;
        archive.write_all(image)?;
    }
    archive.finish()?;
    Ok(())
}

fn kind(body: &[u8]) -> TestResult<String> {
    let problem: serde_json::Value = serde_json::from_slice(body)?;
    let kind = problem["type"].as_str().ok_or("no type")?;
    Ok(kind.rsplit('/').next().unwrap_or_default().to_owned())
}

#[tokio::test]
async fn a_page_is_the_original_image() -> TestResult {
    let (reader, _) = with_comics(COMICS).await?;
    let id = reader.rendition("lantern").await?;
    let path = reader.file(LANTERN);
    let mut tags = Vec::new();
    for number in 0..6 {
        let (status, headers, image) = reader.page(&id, &number.to_string(), "").await?;
        assert_eq!(status, 200);
        assert_eq!(image, format!("{} {number}", path.display()));
        assert_eq!(headers[header::CONTENT_TYPE], "image/jpeg");
        assert_eq!(headers[header::X_CONTENT_TYPE_OPTIONS], "nosniff");
        assert_eq!(headers[header::CACHE_CONTROL], "private, no-cache");
        tags.push(headers[header::ETAG].to_str()?.to_owned());
    }
    for wrong in ["6", "-1", "x", "99999999999"] {
        let (status, _, body) = reader.page(&id, wrong, "").await?;
        assert_eq!((status, &*kind(&body)?), (404, "not-found"), "{wrong}");
    }

    // Seven comics, and the profile can't read the library with one of them.
    let mut answers = Vec::new();
    for id in 1..=8 {
        answers.push(reader.page(&id.to_string(), "0", "").await?.0);
    }
    answers.sort_unstable();
    assert_eq!(answers, [200, 200, 200, 200, 200, 200, 404, 404]);

    // The disk isn't needed to say that the page is the same.
    reader.server.scans.stop().await;
    fs::remove_file(path)?;
    let both = format!("{}, W/{}", tags[1], tags[0]);
    for known in [&*tags[0], &both, "*"] {
        let (status, headers, image) = reader.page(&id, "0", known).await?;
        assert_eq!((status, &*image), (304, &b""[..]), "{known}");
        assert_eq!(headers[header::ETAG], tags[0]);
        assert_eq!(headers[header::CACHE_CONTROL], "private, no-cache");
    }
    let (status, headers, body) = reader.page(&id, "0", &tags[1]).await?;
    assert_eq!((status, &*kind(&body)?), (503, "file-unavailable"));
    assert!(headers.contains_key(header::RETRY_AFTER));
    assert!(!headers.contains_key(header::ETAG));
    Ok(())
}

/// 40 × 60 pixels.
const JXL: &[u8] = &[
    0xff, 0x0a, 0xd8, 0x01, 0x4e, 0x80, 0x48, 0x08, 0x04, 0x01, 0x00, 0x74, 0x00, 0x4b, 0x18, 0x8b,
    0x15, 0x00, 0xd4, 0x19, 0x3f, 0xc6, 0xa0, 0xbc, 0x40, 0x08, 0x00, 0x85, 0x04, 0x29, 0x0d, 0x90,
    0x85, 0x34, 0x8f, 0x6f, 0x5e, 0x64, 0x90, 0x0e, 0x68, 0x00,
];

#[tokio::test]
async fn a_page_that_the_client_cannot_show_comes_as_jpeg() -> TestResult {
    let (reader, _) = with_comics(COMICS).await?;
    let id = reader.rendition("lantern").await?;
    let images = [("1.jxl", JXL), ("2.avif", b"second"), ("3.jxl", b"broken")];
    archive(reader.file(LANTERN), &images)?;
    let wait = async {
        while reader.page(&id, "0", "").await?.0 != 200 {
            sleep(Duration::from_millis(20)).await;
        }
        TestResult::Ok(())
    };
    timeout(Duration::from_secs(30), wait).await??;

    // The original, when nobody asks for anything else or there is nothing better.
    for (page, formats, kind, expected) in [
        ("0", None, "image/jxl", JXL),
        ("0", Some("jpeg, png, jxl"), "image/jxl", JXL),
        ("0", Some("png, webp"), "image/jxl", JXL),
        ("0", Some("*/*"), "image/jxl", JXL),
        ("1", Some("jpeg, png"), "image/avif", b"second"),
        ("2", Some("jpeg, png"), "image/jxl", b"broken"),
    ] {
        let (status, headers, image) = reader.page_as(&id, page, "", formats).await?;
        assert_eq!((status, &*image), (200, expected), "{page} {formats:?}");
        assert_eq!(headers[header::CONTENT_TYPE], kind);
        assert_eq!(headers[header::VARY], "X-Bayun-Formats");
        let tag = headers[header::ETAG].to_str()?;
        let again = reader.page_as(&id, page, tag, formats).await?;
        assert_eq!(again.0, 304, "{page} {formats:?}");
    }

    let (_, original, _) = reader.page(&id, "0", "").await?;
    let tag = original[header::ETAG].to_str()?;
    let formats = Some("PNG,jpeg, something-new");
    let (status, headers, image) = reader.page_as(&id, "0", tag, formats).await?;
    assert_eq!(status, 200);
    assert_eq!(headers[header::CONTENT_TYPE], "image/jpeg");
    assert_eq!(headers[header::X_CONTENT_TYPE_OPTIONS], "nosniff");
    assert_eq!(headers[header::CACHE_CONTROL], "private, no-cache");
    assert_eq!(headers[header::VARY], "X-Bayun-Formats");
    assert!(image.starts_with(b"\xff\xd8\xff"));
    let tag = headers[header::ETAG].to_str()?;
    let again = reader.page_as(&id, "0", tag, formats).await?;
    assert_eq!(
        (again.0, &again.1[header::VARY]),
        (304, &headers[header::VARY])
    );
    assert_eq!(reader.page(&id, "0", tag).await?.0, 200);
    Ok(())
}

#[tokio::test]
async fn a_replaced_file_never_gives_a_wrong_page() -> TestResult {
    let (reader, _) = with_comics(COMICS).await?;
    let id = reader.rendition("lantern").await?;
    let (_, before, _) = reader.page(&id, "0", "").await?;

    // The old first page was the first file in the archive, and now it is the second.
    let images = [("2.png", &b"second"[..]), ("1.png", b"first")];
    archive(reader.file(LANTERN), &images)?;
    let wait = async {
        loop {
            let (status, headers, body) = reader.page(&id, "0", "").await?;
            if status == 200 {
                return TestResult::Ok((headers, body));
            }
            assert_eq!((status, &*kind(&body)?), (503, "file-unavailable"));
            sleep(Duration::from_millis(20)).await;
        }
    };
    let (after, image) = timeout(Duration::from_secs(30), wait).await??;
    assert_eq!(image, "first");
    assert_eq!(after[header::CONTENT_TYPE], "image/png");
    assert_ne!(after[header::ETAG], before[header::ETAG]);

    // The list of the archive stays the same, but one image doesn't match it.
    reader.server.scans.stop().await;
    let mut bytes = fs::read(reader.file(LANTERN))?;
    let place = bytes.windows(5).position(|part| part == b"first");
    bytes[place.ok_or("no image")?] = b'X';
    fs::write(reader.file(LANTERN), bytes)?;
    let (status, _, body) = reader.page(&id, "0", "").await?;
    assert_eq!((status, &*kind(&body)?), (500, "page-unreadable"));
    assert_eq!(reader.page(&id, "1", "").await?.2, "second");
    Ok(())
}

/// A GIF without its pixels.
fn gif(width: u16, height: u16) -> Vec<u8> {
    let mut image = b"GIF89a".to_vec();
    image.extend(width.to_le_bytes());
    image.extend(height.to_le_bytes());
    image.extend([0; 3]);
    image
}

#[tokio::test]
async fn opening_a_comic_measures_its_pages() -> TestResult {
    let (reader, _) = with_comics(COMICS).await?;
    let id = reader.rendition("lantern").await?;
    let uri = format!("renditions/{id}");
    let measured = async |count: usize| {
        let wait = async {
            loop {
                let rendition = reader.get(&uri).await?.body;
                let pages = rendition["pages"].as_array().ok_or("no pages")?;
                let last = pages.last().ok_or("no pages")?;
                if pages.len() == count && last["width"] != Value::Null {
                    return TestResult::Ok(rendition);
                }
                sleep(Duration::from_millis(20)).await;
            }
        };
        timeout(Duration::from_secs(60), wait).await?
    };

    // The images of this file are damaged, so nothing is known about them.
    let mut first = reader.get(&uri).await?.body;
    for tested_elsewhere in ["progress", "page_settings"] {
        let field = first
            .as_object_mut()
            .and_then(|all| all.remove(tested_elsewhere));
        assert!(field.is_some(), "{tested_elsewhere}");
    }
    let unknown = json!({"width": null, "height": null});
    let expected = json!({
        "id": id, "kind": "comic", "format": "cbz", "capabilities": ["pages"],
        "right_to_left": false, "cover": null, "pages": vec![&unknown; 6],
    });
    assert_eq!(first, expected);

    // Only the first four are measured before someone opens the comic.
    let (page, spread) = (gif(300, 400), gif(600, 400));
    let images = [
        ("1.gif", &*page),
        ("2.gif", b"damaged"),
        ("3.gif", &page),
        ("4.gif", &page),
        ("5.gif", &page),
        ("6.gif", b"damaged"),
        ("7.gif", &spread),
    ];
    archive(reader.file(LANTERN), &images)?;
    reader.server.scans.start().await?;
    let rendition = measured(7).await?;
    let page = json!({"width": 300, "height": 400});
    let spread = json!({"width": 600, "height": 400});
    let pages = json!([page, unknown, page, page, page, unknown, spread]);
    assert_eq!(rendition["pages"], pages);

    // Another file in the same place has pages of its own.
    archive(
        reader.file(LANTERN),
        &[("1.gif", &gif(50, 60)), ("2.gif", &gif(70, 80))],
    )?;
    let rendition = measured(2).await?;
    let pages = json!([{"width": 50, "height": 60}, {"width": 70, "height": 80}]);
    assert_eq!(rendition["pages"], pages);

    // The seventh comic is in a library that the profile can't read.
    let mut answers = Vec::new();
    for id in 1..=8 {
        answers.push(reader.get(&format!("renditions/{id}")).await?.status);
    }
    answers.sort_unstable();
    assert_eq!(answers, [200, 200, 200, 200, 200, 200, 404, 404]);
    reader.server.scans.stop().await;
    Ok(())
}
