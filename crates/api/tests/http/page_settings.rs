// SPDX-License-Identifier: AGPL-3.0-only

//! How a profile reads its comics (ADR-0044), over HTTP.

use serde_json::{Value, json};

use crate::{
    catalogue::{COMICS, Reader, with_comics},
    server::{TestResult, kind},
};

impl Reader {
    /// Saves the settings and checks that they can be read back.
    async fn set(&self, owner: &str, mode: Value, alone: Value) -> TestResult {
        let settings = json!({"mode": mode, "first_page_alone": alone});
        let uri = format!("{owner}/page-settings");
        let saved = self.send("PUT", &uri, &settings).await?;
        assert_eq!((saved.status, &saved.body), (200, &settings), "{owner}");
        assert_eq!(self.get(&uri).await?.body, settings, "{owner}");
        Ok(())
    }

    /// The mode, whether the first page stands alone, and where both come from.
    async fn applied(&self, rendition: &str) -> TestResult<Value> {
        let uri = format!("renditions/{rendition}");
        let found = self.get(&uri).await?.body["page_settings"].take();
        Ok(json!([
            found["mode"],
            found["mode_source"],
            found["first_page_alone"],
            found["first_page_alone_source"],
        ]))
    }
}

#[tokio::test]
async fn a_series_comes_before_its_library() -> TestResult {
    let (reader, [comics, hidden]) = with_comics(COMICS).await?;
    let id = reader.rendition("lantern").await?;
    let uri = format!("renditions/{id}");
    let owner = reader.get(&uri).await?.body["page_settings"].take();
    assert_eq!(owner["library_id"], json!(comics));
    assert_eq!(owner["work_id"], Value::Null);
    let series = owner["series_id"].as_str().ok_or("no series")?;
    let (series, library) = (format!("series/{series}"), format!("libraries/{comics}"));
    let applied = json!(["left_to_right", "default", true, "default"]);
    assert_eq!(reader.applied(&id).await?, applied);

    reader
        .set(&library, json!("right_to_left"), json!(false))
        .await?;
    let from_library = json!(["right_to_left", "library", false, "library"]);
    assert_eq!(reader.applied(&id).await?, from_library);
    // Each field has its own source.
    reader
        .set(&series, json!("vertical_strip"), Value::Null)
        .await?;
    let applied = json!(["vertical_strip", "series", false, "library"]);
    assert_eq!(reader.applied(&id).await?, applied);
    reader.set(&series, Value::Null, Value::Null).await?;
    assert_eq!(reader.applied(&id).await?, from_library);

    // Another profile has its own settings.
    let child = json!({"name": "Child", "library_ids": [comics]});
    let child = reader
        .server
        .post("profiles", &reader.token, &child)
        .await?;
    let child = child.body["id"].as_str().ok_or("no profile")?.to_owned();
    let own = format!("{library}/page-settings");
    let own = reader.send_as(&child, "GET", &own, &Value::Null).await?;
    let nothing = json!({"mode": null, "first_page_alone": null});
    assert_eq!((own.status, own.body), (200, nothing.clone()));

    // What the profile can't read doesn't exist for it.
    for owner in [&*format!("libraries/{hidden}"), "series/999", "works/999"] {
        let uri = format!("{owner}/page-settings");
        for (method, body) in [("GET", &Value::Null), ("PUT", &nothing)] {
            let answer = reader.send(method, &uri, body).await?;
            assert_eq!(kind(&answer), (404, "not-found"), "{method} {uri}");
        }
    }
    for wrong in [
        json!({"mode": "right_to_left"}),
        json!({"mode": "sideways", "first_page_alone": null}),
    ] {
        let answer = reader
            .send("PUT", &format!("{series}/page-settings"), &wrong)
            .await?;
        assert_eq!(kind(&answer), (400, "invalid-request"), "{wrong}");
    }
    Ok(())
}
