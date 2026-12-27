// SPDX-License-Identifier: AGPL-3.0-only

//! The queue of scans (ADR-0073) on real files. A new file makes a scan last at least
//! the settle time, which is enough to look at it while it runs.

use std::{
    error::Error,
    fs,
    io::{Cursor, Write},
    path::PathBuf,
    time::Duration,
};

use bayun_domain::{Kind, QuietHours};
use bayun_scanner::{ActiveJob, ActiveState, Scanner, Scans};
use bayun_storage::{Database, FinishedWork, JobFilter, LibraryChange, LibraryId, NewLibrary};
use tempfile::TempDir;
use tokio::time::{sleep, timeout};
use zip::{ZipWriter, write::SimpleFileOptions};

type TestResult<T = ()> = Result<T, Box<dyn Error>>;

const SETTLE_TIME: Duration = Duration::from_secs(1);

struct Server {
    database: Database,
    scans: Scans,
    folder: TempDir,
}

impl Server {
    async fn new() -> TestResult<Self> {
        let folder = tempfile::tempdir()?;
        let database = Database::open(&folder.path().join("bayun.db")).await?;
        let scanner = Scanner::new(database.clone()).with_settle_time(SETTLE_TIME);
        Ok(Self {
            database,
            scans: Scans::new(scanner),
            folder,
        })
    }

    fn path(&self, path: &str) -> PathBuf {
        self.folder.path().join(path)
    }

    /// Adds a library with one comic.
    async fn library(&self, name: &str) -> TestResult<LibraryId> {
        fs::create_dir_all(self.path(name).join("Senvar"))?;
        self.write(&format!("{name}/Senvar/1.cbz"))?;
        let library = NewLibrary {
            name: name.into(),
            root_path: self.path(name).to_str().ok_or("not Unicode")?.into(),
            default_kind: Kind::Comic,
        };
        Ok(self.database.add_library(&library).await?)
    }

    fn write(&self, path: &str) -> TestResult {
        let mut writer = ZipWriter::new(Cursor::new(Vec::new()));
        writer.start_file("1.jpg", SimpleFileOptions::default())?;
        writer.write_all(path.as_bytes())?;
        fs::write(self.path(path), writer.finish()?.into_inner())?;
        Ok(())
    }

    async fn wait_until(&self, wanted: impl Fn(&[ActiveJob]) -> bool) -> TestResult {
        let wait = async {
            while !wanted(&self.scans.active_jobs()) {
                sleep(Duration::from_millis(20)).await;
            }
        };
        Ok(timeout(Duration::from_secs(30), wait).await?)
    }

    async fn wait_until_idle(&self, libraries: usize) -> TestResult {
        self.wait_until(|jobs| {
            jobs.len() == libraries && jobs.iter().all(|job| is_planned(job.state))
        })
        .await
    }

    async fn full_scans(&self, library: LibraryId) -> TestResult<usize> {
        let filter = JobFilter {
            library: Some(library),
            ..JobFilter::default()
        };
        let jobs = self.database.finished_jobs(filter, 100).await?;
        let full = jobs
            .iter()
            .filter(|job| matches!(&job.work, FinishedWork::Scan(scan) if scan.folder.is_empty()));
        Ok(full.count())
    }
}

const fn is_running(state: ActiveState) -> bool {
    matches!(state, ActiveState::Running { .. })
}

const fn is_waiting(state: ActiveState) -> bool {
    matches!(state, ActiveState::Waiting { .. })
}

const fn is_planned(state: ActiveState) -> bool {
    matches!(state, ActiveState::Planned { .. })
}

#[tokio::test]
async fn many_requests_start_one_scan() -> TestResult {
    let server = Server::new().await?;
    let first = server.library("First").await?;
    let second = server.library("Second").await?;
    server.scans.start().await?;
    server
        .wait_until(|jobs| {
            jobs.len() == 2 && is_running(jobs[0].state) && is_waiting(jobs[1].state)
        })
        .await?;

    // They join the scan that waits.
    let waiting = server.scans.active_jobs()[1].library;
    for _ in 0..5 {
        server.scans.request(waiting);
    }
    assert_eq!(server.scans.active_jobs().len(), 2);
    server.wait_until_idle(2).await?;
    assert_eq!(server.full_scans(first).await?, 1);
    assert_eq!(server.full_scans(second).await?, 1);

    // The scan that runs could already have passed a new file, so they need one more.
    server.write("Second/Senvar/2.cbz")?;
    server.scans.request(second);
    let runs = |job: &ActiveJob| job.folder.is_empty() && is_running(job.state);
    server.wait_until(|jobs| jobs.iter().any(runs)).await?;
    for _ in 0..5 {
        server.scans.request(second);
    }
    let jobs = server.scans.active_jobs();
    let waiting = jobs.iter().filter(|job| is_waiting(job.state));
    assert_eq!(waiting.count(), 1, "{jobs:?}");
    server.wait_until_idle(2).await?;
    assert_eq!(server.full_scans(second).await?, 3);
    assert_eq!(server.full_scans(first).await?, 1);
    server.scans.stop().await;
    Ok(())
}

#[tokio::test]
async fn new_settings_work_without_a_scan_and_a_new_folder_with_one() -> TestResult {
    let server = Server::new().await?;
    let library = server.library("First").await?;
    server.scans.start().await?;
    server.wait_until_idle(1).await?;
    let planned = server.scans.active_jobs();

    let change = LibraryChange {
        scan_interval_minutes: Some(5),
        ..LibraryChange::default()
    };
    server.database.change_library(library, &change).await?;
    server.scans.refresh(library);
    server.wait_until(|jobs| jobs != planned).await?;
    assert!(is_planned(server.scans.active_jobs()[0].state));
    assert_eq!(server.full_scans(library).await?, 1);

    fs::rename(server.path("First/Senvar"), server.path("Moved"))?;
    fs::create_dir(server.path("New"))?;
    fs::rename(server.path("Moved"), server.path("New/Senvar"))?;
    let change = LibraryChange {
        root_path: server.path("New").to_str().map(Into::into),
        ..LibraryChange::default()
    };
    server.database.change_library(library, &change).await?;
    server.scans.refresh(library);
    let wait = async {
        while server.full_scans(library).await? < 2 {
            sleep(Duration::from_millis(20)).await;
        }
        TestResult::Ok(())
    };
    timeout(Duration::from_secs(30), wait).await??;
    server.wait_until_idle(1).await?;

    server.database.remove_library(library).await?;
    server.scans.remove(library);
    assert_eq!(server.scans.active_jobs(), []);
    // A request that comes too late leaves nothing on the list.
    server.scans.request(library);
    server.wait_until(<[_]>::is_empty).await?;
    server.scans.stop().await;
    Ok(())
}

#[tokio::test]
async fn a_stopped_scan_keeps_what_it_read() -> TestResult {
    let server = Server::new().await?;
    let library = server.library("First").await?;
    fs::write(server.path("First/0 damaged.cbz"), "not an archive")?;
    for number in 0..200 {
        server.write(&format!("First/Senvar/{number}.cbz"))?;
    }
    server.scans.start().await?;
    let problems = || server.database.file_problems(library, None, 10);
    let wait = async {
        while problems().await?.is_empty() {
            sleep(Duration::from_millis(5)).await;
        }
        Ok::<_, bayun_storage::Error>(())
    };
    timeout(Duration::from_secs(30), wait).await??;

    server.scans.stop().await;
    assert_eq!(server.scans.active_jobs(), []);
    server.scans.request(library);
    assert_eq!(server.scans.active_jobs(), [], "nothing starts any more");
    assert_eq!(problems().await?[0].problem, "damaged");
    Ok(())
}

#[tokio::test]
async fn quiet_hours_leave_the_first_scan_alone() -> TestResult {
    let server = Server::new().await?;
    let library = server.library("First").await?;
    let change = LibraryChange {
        scan_interval_minutes: Some(1),
        // One minute a day, so that the test practically never runs in it.
        quiet_hours: Some(QuietHours::new(3 * 60 + 7, 3 * 60 + 8)),
        ..LibraryChange::default()
    };
    server.database.change_library(library, &change).await?;
    server.scans.start().await?;
    server.wait_until_idle(1).await?;
    assert_eq!(server.full_scans(library).await?, 1);
    let ActiveState::Planned { starts_at } = server.scans.active_jobs()[0].state else {
        return Err("nothing is planned".into());
    };
    let local = jiff::Timestamp::from_millisecond(starts_at.0)?;
    let local = local.to_zoned_datetime(jiff::tz::TimeZone::system());
    assert_eq!((local.hour(), local.minute()), (3, 7));
    server.scans.stop().await;
    Ok(())
}

#[tokio::test]
async fn a_failed_scan_is_planned_again_soon() -> TestResult {
    let server = Server::new().await?;
    let library = server.library("First").await?;
    fs::remove_dir_all(server.path("First"))?;
    server.scans.start().await?;
    let failed = JobFilter {
        needs_attention: true,
        library: Some(library),
        ..JobFilter::default()
    };
    let wait = async {
        loop {
            let jobs = server.database.finished_jobs(failed, 1).await?;
            if let Some(FinishedWork::Scan(scan)) = jobs.into_iter().next().map(|job| job.work) {
                return TestResult::Ok(scan);
            }
            sleep(Duration::from_millis(5)).await;
        }
    };
    let job = timeout(Duration::from_secs(30), wait).await??;
    assert_eq!(job.error.as_deref(), Some("folder_unavailable"));
    server
        .wait_until(|jobs| !jobs.is_empty() && is_planned(jobs[0].state))
        .await?;
    let ActiveState::Planned { starts_at } = server.scans.active_jobs()[0].state else {
        return Err("nothing is planned".into());
    };
    let wait = starts_at.0 - job.ended_at.0;
    assert!(wait < 60_000, "{wait} ms, not a day");
    server.scans.stop().await;
    Ok(())
}
