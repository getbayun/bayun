// SPDX-License-Identifier: AGPL-3.0-only

//! Scans and the list of jobs (ADR-0073), over HTTP.

use std::{fs, time::Duration};

use bayun_storage::{BackupOutcome, UnixMillis};
use serde_json::{Value, json};
use tokio::time::{sleep, timeout};

use crate::server::{Server, TestResult, kind};

const CLIENT: &str = "203.0.113.1";

/// Adds a library with a damaged comic and returns its address.
async fn library(server: &Server, admin: &str, name: &str) -> TestResult<String> {
    let folder = server.folder.path().join(name);
    fs::create_dir(&folder)?;
    fs::write(folder.join("b 1.cbz"), "not an archive")?;
    fs::write(folder.join("a 1.cbz"), "")?;
    let library = json!({"name": name, "root_path": folder, "default_kind": "comic"});
    let added = server.post("admin/libraries", admin, &library).await?;
    assert_eq!(added.body["scan_interval_minutes"], 1440);
    assert_eq!(added.body["quiet_hours"], Value::Null);
    let id = added.body["id"].as_str().ok_or("no ID")?;
    Ok(format!("admin/libraries/{id}"))
}

/// Waits until so many jobs are finished, nothing runs and the next scan is planned.
/// The plan appears a moment after the finished job.
async fn finished(server: &Server, admin: &str, count: usize) -> TestResult<Vec<Value>> {
    let wait = async {
        loop {
            let jobs = server.get("admin/jobs", admin).await?.body;
            let jobs = jobs["items"].as_array().ok_or("no items")?.clone();
            let has = |state: &str| jobs.iter().filter(|job| job["state"] == state).count();
            let is_idle = has("running") + has("waiting") == 0 && has("planned") > 0;
            if has("finished") >= count && is_idle {
                return Ok(jobs);
            }
            sleep(Duration::from_millis(20)).await;
        }
    };
    timeout(Duration::from_secs(30), wait).await?
}

#[tokio::test]
async fn a_scan_is_on_the_list_of_jobs() -> TestResult {
    let server = Server::new().await?;
    let (admin, _) = server.sign_in("tavi").await?;
    let uri = library(&server, &admin, "Comics").await?;
    let jobs = finished(&server, &admin, 1).await?;
    assert_eq!(jobs.len(), 2);
    assert_eq!(
        (&jobs[0]["state"], &jobs[0]["id"]),
        (&json!("planned"), &Value::Null)
    );
    assert!(jobs[0]["starts_at"].is_string());
    assert_eq!(jobs[1]["state"], "finished");
    assert_eq!(jobs[1]["folder"], "");
    assert_eq!(jobs[1]["result"]["error"], Value::Null);
    assert_eq!(jobs[1]["result"]["files_added"], 2);
    assert_eq!(jobs[1]["result"]["needs_attention"], 2);

    let asked = server
        .post(&format!("{uri}/scans"), &admin, &Value::Null)
        .await?;
    assert_eq!(asked.status, 202);
    // The files didn't change, but they still need attention.
    let jobs = finished(&server, &admin, 2).await?;
    assert_eq!(jobs[1]["result"]["files_added"], 0);
    assert_eq!(jobs[1]["result"]["needs_attention"], 2);

    // The cursor leads from planned jobs to finished ones and to the end.
    let mut states = Vec::new();
    let mut query = "admin/jobs?limit=1".to_owned();
    loop {
        let part = server.get(&query, &admin).await?.body;
        assert_eq!(part["items"].as_array().map(Vec::len), Some(1));
        states.push(part["items"][0]["state"].clone());
        let Some(cursor) = part["next_cursor"].as_str() else {
            break;
        };
        query = format!("admin/jobs?limit=1&cursor={cursor}");
    }
    assert_eq!(states, ["planned", "finished", "finished"]);

    for (query, count) in [
        ("state=planned", 1),
        ("state=finished", 2),
        ("state=running", 0),
        ("needs_attention=true", 2),
        ("library_id=999", 0),
    ] {
        let part = server
            .get(&format!("admin/jobs?{query}"), &admin)
            .await?
            .body;
        assert_eq!(
            part["items"].as_array().map(Vec::len),
            Some(count),
            "{query}"
        );
    }
    for query in [
        "state=lost",
        "cursor=active",
        "needs_attention=2",
        "colour=1",
    ] {
        let wrong = server.get(&format!("admin/jobs?{query}"), &admin).await?;
        assert_eq!(kind(&wrong), (400, "invalid-request"), "{query}");
    }
    Ok(())
}

#[tokio::test]
async fn files_that_need_attention_are_listed() -> TestResult {
    let server = Server::new().await?;
    let (admin, _) = server.sign_in("tavi").await?;
    let uri = library(&server, &admin, "Comics").await?;
    finished(&server, &admin, 1).await?;

    let first = server
        .get(&format!("{uri}/problems?limit=1"), &admin)
        .await?
        .body;
    assert_eq!(first["items"][0]["path"], "a 1.cbz");
    assert_eq!(first["items"][0]["problem"], "damaged");
    assert!(first["items"][0]["detail"].is_string());
    let cursor = first["next_cursor"]
        .as_str()
        .ok_or("no cursor")?
        .replace(' ', "%20");
    let rest = server
        .get(&format!("{uri}/problems?cursor={cursor}"), &admin)
        .await?
        .body;
    assert_eq!(rest["items"][0]["path"], "b 1.cbz");
    assert_eq!(rest["next_cursor"], Value::Null);

    let wrong = server
        .get(&format!("{uri}/problems?cursor=x"), &admin)
        .await?;
    assert_eq!(kind(&wrong), (400, "invalid-request"));
    for (method, end) in [("GET", "problems"), ("POST", "scans")] {
        let uri = format!("admin/libraries/999/{end}");
        let missing = server
            .send(method, &uri, &admin, CLIENT, &Value::Null)
            .await?;
        assert_eq!(kind(&missing), (404, "not-found"));
    }
    Ok(())
}

#[tokio::test]
async fn the_schedule_can_be_changed() -> TestResult {
    let server = Server::new().await?;
    let (admin, _) = server.sign_in("tavi").await?;
    let uri = library(&server, &admin, "Comics").await?;
    let hours = json!({"from": "22:00", "to": "06:30"});
    for (change, interval, expected) in [
        (
            json!({"scan_interval_minutes": 60, "quiet_hours": hours}),
            60,
            &hours,
        ),
        (json!({"name": "Manga"}), 60, &hours),
        (json!({"quiet_hours": null}), 60, &Value::Null),
    ] {
        let changed = server.send("PATCH", &uri, &admin, CLIENT, &change).await?;
        assert_eq!(changed.status, 200, "{}", changed.body);
        assert_eq!(changed.body["scan_interval_minutes"], interval);
        assert_eq!(changed.body["quiet_hours"], *expected);
    }
    for wrong in [
        json!({"scan_interval_minutes": 0}),
        json!({"scan_interval_minutes": 525_601}),
        json!({"scan_interval_minutes": null}),
        json!({"quiet_hours": {"from": "22:00"}}),
        json!({"quiet_hours": {"from": "22:00", "to": "22:00"}}),
        json!({"quiet_hours": {"from": "22:00", "to": "25:00"}}),
    ] {
        let answer = server.send("PATCH", &uri, &admin, CLIENT, &wrong).await?;
        assert_eq!(kind(&answer), (400, "invalid-request"), "{wrong}");
    }

    let settings = server.get("admin/server", &admin).await?.body;
    let offset = settings["utc_offset"].as_str().ok_or("no offset")?;
    assert_eq!(offset.len(), 6, "{offset}");
    Ok(())
}

#[tokio::test]
async fn a_backup_is_on_the_list_of_jobs() -> TestResult {
    let server = Server::new().await?;
    let (admin, _) = server.sign_in("tavi").await?;
    let backup = BackupOutcome {
        started_at: UnixMillis(0),
        ended_at: UnixMillis(1_000),
        error: Some("disk_full".into()),
    };
    server.database.add_backup_job(&backup).await?;
    let jobs = server
        .get("admin/jobs?needs_attention=true", &admin)
        .await?
        .body;
    let job = &jobs["items"][0];
    assert_eq!(
        (&job["kind"], &job["state"]),
        (&json!("backup"), &json!("finished"))
    );
    assert_eq!(
        (&job["library_id"], &job["folder"]),
        (&Value::Null, &Value::Null)
    );
    assert_eq!(job["ended_at"], "1970-01-01T00:00:01.000Z");
    assert_eq!(job["result"]["error"], "disk_full");
    Ok(())
}
