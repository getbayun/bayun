// SPDX-License-Identifier: AGPL-3.0-only

//! Folder watching on real files. The waiting times are long, because a busy
//! computer can be slow, but a passing test doesn't use them up.

use std::{
    error::Error,
    fs,
    io::{Cursor, Write},
    path::PathBuf,
    time::Duration,
};

use bayun_domain::Kind;
use bayun_scanner::{Notice, ScanError, ScanReport, Scanner};
use bayun_storage::{Database, LibraryId, NewLibrary};
use tempfile::TempDir;
use tokio::{
    sync::mpsc::{UnboundedReceiver, unbounded_channel},
    task::JoinHandle,
    time::{sleep, timeout},
};
use zip::{ZipWriter, write::SimpleFileOptions};

type TestResult<T = ()> = Result<T, Box<dyn Error>>;

const SETTLE_TIME: Duration = Duration::from_millis(100);

/// A library that is kept up to date in the background.
struct Watched {
    database: Database,
    library: LibraryId,
    notices: UnboundedReceiver<Notice>,
    task: JoinHandle<()>,
    folder: TempDir,
}

impl Watched {
    async fn new() -> TestResult<Self> {
        let mut watched = Self::start(true).await?;
        let first = watched.wait_for(|_| true).await?;
        assert_eq!(first.added, 1);
        Ok(watched)
    }

    async fn start(with_folder: bool) -> TestResult<Self> {
        let folder = tempfile::tempdir()?;
        let root = folder.path().join("comics");
        if with_folder {
            fs::create_dir(&root)?;
            fs::write(root.join("first.cbz"), comic("first")?)?;
        }
        let database = Database::open(&folder.path().join("bayun.db")).await?;
        let library = NewLibrary {
            name: "Comics".into(),
            root_path: root.to_str().ok_or("not Unicode")?.into(),
            default_kind: Kind::Comic,
        };
        let library = database.add_library(&library).await?;
        let scanner = Scanner::new(database.clone()).with_settle_time(SETTLE_TIME);
        let (sender, notices) = unbounded_channel();
        let task = tokio::spawn(async move {
            let report = |notice| {
                let _ = sender.send(notice);
            };
            let Err(error) = scanner.keep_up_to_date(library, report).await;
            assert!(matches!(error, ScanError::NoLibrary));
        });
        Ok(Self {
            database,
            library,
            notices,
            task,
            folder,
        })
    }

    fn path(&self, relative_path: &str) -> PathBuf {
        self.folder.path().join("comics").join(relative_path)
    }

    /// Waits for a scan that found something.
    async fn wait_for(&mut self, wanted: impl Fn(&ScanReport) -> bool) -> TestResult<ScanReport> {
        let wait = async {
            loop {
                match self.notices.recv().await.ok_or("it stopped")? {
                    Notice::Scanned { report, .. } if wanted(&report) => return Ok(report),
                    // A folder that doesn't exist yet can't be watched either.
                    Notice::Scanned { .. } | Notice::Failed(_) | Notice::NotWatched(_) => {}
                    other => return Err(format!("{other:?}").into()),
                }
            }
        };
        timeout(Duration::from_secs(20), wait).await?
    }

    async fn wait_until_unavailable(&mut self) -> TestResult {
        let wait = async {
            loop {
                let notice = self.notices.recv().await.ok_or("it stopped")?;
                if matches!(notice, Notice::Failed(ScanError::RootUnavailable(_))) {
                    return Ok(());
                }
            }
        };
        timeout(Duration::from_secs(20), wait).await?
    }

    async fn wait_for_hashes(&self) -> TestResult {
        let wait = async {
            while !self.database.unhashed_files(self.library).await?.is_empty() {
                sleep(Duration::from_millis(20)).await;
            }
            Ok(())
        };
        timeout(Duration::from_secs(20), wait).await?
    }
}

impl Drop for Watched {
    fn drop(&mut self) {
        self.task.abort();
    }
}

fn comic(page: &str) -> TestResult<Vec<u8>> {
    let mut writer = ZipWriter::new(Cursor::new(Vec::new()));
    writer.start_file("1.jpg", SimpleFileOptions::default())?;
    writer.write_all(page.as_bytes())?;
    Ok(writer.finish()?.into_inner())
}

#[tokio::test]
async fn changes_are_noticed_and_scans_do_not_cause_more_scans() -> TestResult {
    let mut library = Watched::new().await?;

    fs::create_dir_all(library.path("Senvar/Extra"))?;
    fs::write(library.path("Senvar/Extra/1.cbz"), comic("a")?)?;
    library.wait_for(|report| report.added == 1).await?;
    library.wait_for_hashes().await?;

    // Reading the files for the scan and the hashes isn't a change.
    sleep(SETTLE_TIME * 10).await;
    while library.notices.try_recv().is_ok() {}
    sleep(SETTLE_TIME * 10).await;
    assert!(library.notices.try_recv().is_err());

    fs::rename(library.path("Senvar"), library.path("Senvar (2012)"))?;
    library.wait_for(|report| report.moved == 1).await?;
    let folders = library.database.series_folders(library.library).await?;
    assert_eq!(folders.len(), 1, "the series moved too");
    assert_eq!(folders[0].folder, "Senvar (2012)/Extra");

    fs::remove_file(library.path("Senvar (2012)/Extra/1.cbz"))?;
    library.wait_for(|report| report.gone == 1).await?;
    Ok(())
}

#[tokio::test]
async fn a_disk_connected_later_is_found_and_watched() -> TestResult {
    let mut library = Watched::start(false).await?;
    library.wait_until_unavailable().await?;

    fs::create_dir(library.path(""))?;
    fs::write(library.path("1.cbz"), comic("a")?)?;
    library.wait_for(|report| report.added == 1).await?;
    fs::write(library.path("2.cbz"), comic("b")?)?;
    library.wait_for(|report| report.added == 1).await?;
    Ok(())
}

/// Windows doesn't let anyone move a folder that is watched.
#[cfg(unix)]
#[tokio::test]
async fn a_disk_that_comes_back_is_watched_again() -> TestResult {
    let mut library = Watched::new().await?;
    let elsewhere = library.folder.path().join("elsewhere");

    fs::rename(library.path(""), &elsewhere)?;
    library.wait_until_unavailable().await?;
    fs::rename(&elsewhere, library.path(""))?;
    let back = library.wait_for(|_| true).await?;
    assert_eq!((back.unchanged, back.gone), (1, 0));

    fs::write(library.path("second.cbz"), comic("b")?)?;
    library.wait_for(|report| report.added == 1).await?;
    Ok(())
}
