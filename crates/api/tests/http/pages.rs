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
        let request = Request::builder()
            .uri(format!("/api/v1/renditions/{rendition}/pages/{number}"))
            .header(header::AUTHORIZATION, format!("Bearer {}", self.token))
            .header("X-Profile-Id", self.server.profile.0.to_string())
            .header(header::IF_NONE_MATCH, known);
        self.server.raw(request.body(Body::empty())?).await
    }

    /// The rendition of the only work found by this text.
    async fn rendition(&self, text: &str) -> TestResult<String> {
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
