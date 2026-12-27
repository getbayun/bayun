// SPDX-License-Identifier: AGPL-3.0-only

//! Identical files (ADR-0069), over HTTP.

use bayun_domain::{FileState, Kind};
use bayun_storage::{FileContents, NewLibrary, UnixMillis};
use serde_json::{Value, json};

use crate::{
    catalogue::encoded,
    server::{Server, TestResult, kind},
};

#[tokio::test]
async fn identical_files_are_listed_together() -> TestResult {
    let server = Server::new().await?;
    let (admin, _) = server.sign_in("tavi").await?;
    let mut libraries = Vec::new();
    for name in ["One", "Two"] {
        let library = NewLibrary {
            name: name.into(),
            root_path: format!("/media/{name}"),
            default_kind: Kind::Comic,
        };
        libraries.push(server.database.add_library(&library).await?);
    }
    let mut last = None;
    for (library, path, size, fingerprint) in [
        (1, "b.cbz", 5, Some("zip1:small")),
        (0, "a.cbz", 5, Some("zip1:small")),
        (0, "c.cbz", 5, Some("zip1:small")),
        (0, "d.cbz", 9, Some("zip1:large")),
        (0, "e.cbz", 9, Some("zip1:large")),
        (0, "other size.cbz", 6, Some("zip1:small")),
        (0, "alone.cbz", 9, Some("zip1:alone")),
        (1, "damaged 1.cbz", 9, None),
        (1, "damaged 2.cbz", 9, None),
        (1, "gone.cbz", 9, Some("zip1:alone")),
    ] {
        let contents = FileContents {
            problem: None,
            size,
            mtime_ns: 1,
            fingerprint: fingerprint.map(Into::into),
            state: FileState::Ok,
            manifest: None,
            metadata: None,
        };
        let library = libraries[library];
        let added = server
            .database
            .add_comic(library, path, Kind::Comic, path, &contents);
        last = Some(added.await?);
    }
    let gone = last.ok_or("no file")?;
    server.database.mark_missing(&[gone], UnixMillis(1)).await?;

    let paths = |answer: &Value| -> Value {
        let groups = answer["items"].as_array().into_iter().flatten();
        let files = groups.map(|group| group["files"].as_array().into_iter().flatten());
        files
            .map(|files| files.map(|file| file["path"].clone()).collect::<Value>())
            .collect()
    };
    let large = json!(["d.cbz", "e.cbz"]);
    let small = json!(["a.cbz", "c.cbz", "b.cbz"]);
    let all = server.get("admin/duplicates", &admin).await?.body;
    assert_eq!(paths(&all), json!([large, small]));
    assert_eq!(all["items"][0]["file_bytes"], 9);
    let file = &all["items"][1]["files"][2];
    assert_eq!(file["library_id"], libraries[1].0.to_string());
    let work = file["work_id"].as_str().ok_or("no ID")?;
    assert_eq!(work, "1", "the work of the first file");

    let first = server.get("admin/duplicates?limit=1", &admin).await?.body;
    assert_eq!(paths(&first), json!([large]));
    let cursor = encoded(first["next_cursor"].as_str().ok_or("no cursor")?);
    let uri = format!("admin/duplicates?limit=1&cursor={cursor}");
    let next = server.get(&uri, &admin).await?.body;
    assert_eq!(
        (paths(&next), &next["next_cursor"]),
        (json!([small]), &Value::Null)
    );
    // Files from the other library are there too.
    let uri = format!("admin/duplicates?library_id={}", libraries[1].0);
    assert_eq!(paths(&server.get(&uri, &admin).await?.body), json!([small]));

    let (mira, _) = server.sign_in("mira").await?;
    let answer = server.get("admin/duplicates", &mira).await?;
    assert_eq!(kind(&answer), (403, "forbidden"));
    Ok(())
}
