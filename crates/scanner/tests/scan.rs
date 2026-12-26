// SPDX-License-Identifier: AGPL-3.0-only

//! The acceptance criteria of stage 1 (section 8 of HANDOFF.md), checked on real
//! files and a real database.

use std::{
    error::Error,
    fs::{self, File},
    io::{Cursor, Write},
    path::PathBuf,
    time::Duration,
};

use bayun_domain::{CbzManifest, FileState, Fraction, Kind, Position};
use bayun_scanner::{Problem, ScanError, ScanReport, Scanner};
use bayun_storage::{
    Database, LibraryId, NewLibrary, ProfileId, Progress, Publication, RenditionId, UnixMillis,
    Work, WorkId,
};
use tempfile::TempDir;
use zip::{ZipWriter, write::SimpleFileOptions};

type TestResult<T = ()> = Result<T, Box<dyn Error>>;

const NOW: UnixMillis = UnixMillis(1_000);

/// A library in a temporary folder.
struct TestLibrary {
    scanner: Scanner,
    database: Database,
    id: LibraryId,
    folder: TempDir,
}

impl TestLibrary {
    async fn new() -> TestResult<Self> {
        let folder = tempfile::tempdir()?;
        let root = folder.path().join("comics");
        fs::create_dir(&root)?;
        let database = Database::open(&folder.path().join("bayun.db")).await?;
        let library = NewLibrary {
            name: "Comics".into(),
            root_path: root.to_str().ok_or("not Unicode")?.into(),
            default_kind: Kind::Comic,
        };
        let id = database.add_library(&library).await?;
        let scanner = Scanner::new(database.clone()).with_settle_time(Duration::ZERO);
        Ok(Self {
            scanner,
            database,
            id,
            folder,
        })
    }

    fn path(&self, relative_path: &str) -> PathBuf {
        self.folder.path().join("comics").join(relative_path)
    }

    fn write(&self, relative_path: &str, bytes: &[u8]) -> TestResult {
        let path = self.path(relative_path);
        fs::create_dir_all(path.parent().ok_or("no folder")?)?;
        Ok(fs::write(path, bytes)?)
    }

    fn rename(&self, from: &str, to: &str) -> TestResult {
        let to = self.path(to);
        fs::create_dir_all(to.parent().ok_or("no folder")?)?;
        Ok(fs::rename(self.path(from), to)?)
    }

    async fn scan(&self) -> TestResult<ScanReport> {
        Ok(self.scanner.scan_library(self.id, NOW).await?)
    }

    async fn scan_and_hash(&self) -> TestResult<ScanReport> {
        let report = self.scan().await?;
        self.scanner.hash_new_files(self.id).await?;
        Ok(report)
    }

    /// All works, in the order they were added.
    async fn works(&self) -> TestResult<Vec<Work>> {
        let mut works = Vec::new();
        while let Some(work) = self
            .database
            .work(WorkId(i64::try_from(works.len())? + 1))
            .await?
        {
            works.push(work);
        }
        Ok(works)
    }

    async fn only_work(&self) -> TestResult<Work> {
        let mut works = self.works().await?;
        assert_eq!(works.len(), 1);
        Ok(works.remove(0))
    }

    async fn contents(&self, work: &Work) -> TestResult<(FileState, Option<CbzManifest>)> {
        let contents = self.database.cbz_contents(rendition(work)).await?;
        Ok(contents.ok_or("no file")?)
    }

    async fn missing(&self) -> TestResult<usize> {
        let files = self.database.known_files(self.id).await?;
        Ok(files.iter().filter(|file| file.is_missing).count())
    }

    /// Someone reads the comic up to the second page.
    async fn read(&self, work: &Work) -> TestResult<(ProfileId, Progress)> {
        let (_, profile) = self.database.add_user("anna", "no hash", "Anna").await?;
        let progress = Progress {
            position: Position::Page { index: 1 },
            fraction: Fraction::try_from(0.5)?,
            completed: false,
            device_name: None,
            updated_at: NOW,
        };
        self.database
            .save_progress(profile, rendition(work), &progress)
            .await?;
        Ok((profile, progress))
    }
}

fn rendition(work: &Work) -> RenditionId {
    work.editions[0].renditions[0].id
}

fn file_path(work: &Work) -> &str {
    &work.editions[0].renditions[0].files[0].relative_path
}

/// A comic whose pages hold the given text.
fn comic(pages: &[&str], comic_info: &str) -> TestResult<Vec<u8>> {
    let mut writer = ZipWriter::new(Cursor::new(Vec::new()));
    let options = SimpleFileOptions::default();
    for (index, page) in pages.iter().enumerate() {
        writer.start_file(format!("{index}.jpg"), options)?;
        writer.write_all(page.as_bytes())?;
    }
    if !comic_info.is_empty() {
        writer.start_file("ComicInfo.xml", options)?;
        write!(writer, "<ComicInfo>{comic_info}</ComicInfo>")?;
    }
    Ok(writer.finish()?.into_inner())
}

#[tokio::test]
async fn a_new_comic_is_added_with_its_pages_and_metadata() -> TestResult {
    let library = TestLibrary::new().await?;
    let info = "<LanguageISO>en</LanguageISO><Publisher>Example</Publisher><Year>2012</Year>";
    library.write("Saga/Saga 1.CBZ", &comic(&["a", "b"], info)?)?;
    library.write("Saga/notes.txt", b"not a comic")?;
    library.write("Saga/._Saga 1.cbz", b"macOS data")?;
    library.write("#recycle/Saga 0.cbz", &comic(&["a"], "")?)?;

    let report = library.scan().await?;

    assert_eq!((report.added, report.problems.len()), (1, 0));
    let work = library.only_work().await?;
    assert_eq!(work.data.title, "Saga 1");
    assert_eq!(file_path(&work), "Saga/Saga 1.CBZ");
    let edition = &work.editions[0].data;
    assert_eq!(edition.kind, Kind::Comic);
    assert_eq!(edition.language.as_deref(), Some("en"));
    assert_eq!(edition.publisher.as_deref(), Some("Example"));
    assert_eq!(edition.published.as_deref(), Some("2012"));
    let (state, manifest) = library.contents(&work).await?;
    let Some(CbzManifest::V1 { pages }) = manifest else {
        return Err("no manifest".into());
    };
    assert_eq!((state, pages.len()), (FileState::Ok, 2));
    Ok(())
}

#[tokio::test]
async fn a_scan_without_changes_does_not_open_archives() -> TestResult {
    let library = TestLibrary::new().await?;
    let bytes = comic(&["a"], "")?;
    library.write("1.cbz", &bytes)?;
    library.scan().await?;

    // Opening the file now would show that it is damaged.
    let path = library.path("1.cbz");
    let modified = fs::metadata(&path)?.modified()?;
    fs::write(&path, vec![0; bytes.len()])?;
    File::options()
        .write(true)
        .open(&path)?
        .set_modified(modified)?;
    let report = library.scan().await?;

    assert_eq!((report.unchanged, report.problems.len()), (1, 0));
    let work = library.only_work().await?;
    assert_eq!(library.contents(&work).await?.0, FileState::Ok);
    Ok(())
}

#[tokio::test]
async fn a_moved_file_keeps_its_rendition_and_progress() -> TestResult {
    let library = TestLibrary::new().await?;
    library.write("Old/1.cbz", &comic(&["a", "b"], "")?)?;
    library.write("Old/2.cbz", &comic(&["c", "d"], "")?)?;
    library.scan_and_hash().await?;
    let works = library.works().await?;
    let work = works
        .iter()
        .find(|work| work.data.title == "1")
        .ok_or("no work")?;
    let (profile, progress) = library.read(work).await?;

    library.rename("Old/1.cbz", "New/one.cbz")?;
    let report = library.scan().await?;

    assert_eq!((report.moved, report.added), (1, 0));
    assert_eq!(library.missing().await?, 0);
    let moved = library.database.work(work.id).await?.ok_or("no work")?;
    assert_eq!(file_path(&moved), "New/one.cbz");
    assert_eq!(moved.data.title, "one");
    assert_eq!(rendition(&moved), rendition(work));
    assert_eq!(
        library.database.progress(profile, rendition(work)).await?,
        Some(progress)
    );
    Ok(())
}

#[tokio::test]
async fn a_move_is_recognised_when_only_the_new_folder_is_scanned() -> TestResult {
    let library = TestLibrary::new().await?;
    library.write("Old/1.cbz", &comic(&["a"], "")?)?;
    library.scan_and_hash().await?;

    library.rename("Old/1.cbz", "New/1.cbz")?;
    let report = library.scanner.scan_folder(library.id, "New", NOW).await?;

    assert_eq!((report.moved, report.added), (1, 0));
    assert_eq!(file_path(&library.only_work().await?), "New/1.cbz");
    Ok(())
}

#[tokio::test]
async fn a_copy_becomes_a_separate_comic() -> TestResult {
    let library = TestLibrary::new().await?;
    let bytes = comic(&["a"], "")?;
    library.write("1.cbz", &bytes)?;
    library.scan_and_hash().await?;

    library.write("copy.cbz", &bytes)?;
    let report = library.scan_and_hash().await?;
    assert_eq!((report.added, report.moved), (1, 0));

    // One place is left for two missing files, so only one of them moves.
    fs::remove_file(library.path("1.cbz"))?;
    library.rename("copy.cbz", "New/copy.cbz")?;
    let report = library.scan().await?;
    assert_eq!((report.gone, report.moved, report.added), (2, 1, 0));
    assert_eq!(file_path(&library.works().await?[1]), "New/copy.cbz");
    Ok(())
}

#[tokio::test]
async fn the_catalogue_is_read_without_the_library_folder() -> TestResult {
    let library = TestLibrary::new().await?;
    library.write("1.cbz", &comic(&["a", "b"], "")?)?;
    library.scan().await?;

    fs::remove_dir_all(library.path(""))?;

    let work = library.only_work().await?;
    let (_, manifest) = library.contents(&work).await?;
    assert_eq!(work.data.title, "1");
    assert!(matches!(manifest, Some(CbzManifest::V1 { pages }) if pages.len() == 2));
    Ok(())
}

#[tokio::test]
async fn a_corrected_edition_survives_a_rescan() -> TestResult {
    let library = TestLibrary::new().await?;
    let info = "<LanguageISO>en</LanguageISO><Publisher>Wrong</Publisher>";
    library.write("1.cbz", &comic(&["a"], info)?)?;
    library.scan().await?;
    let edition = library.only_work().await?.editions[0].id;
    let corrected = Publication {
        language: Some("en".into()),
        publisher: Some("Right".into()),
        published: None,
    };
    library
        .database
        .correct_publication(edition, &corrected)
        .await?;

    let info = "<LanguageISO>pl</LanguageISO><Publisher>Wrong again</Publisher><Year>2012</Year>";
    library.write("1.cbz", &comic(&["a", "b"], info)?)?;
    let report = library.scan().await?;

    assert_eq!(report.changed, 1);
    let edition = &library.only_work().await?.editions[0].data;
    assert_eq!(edition.publisher.as_deref(), Some("Right"), "corrected");
    assert_eq!(edition.language.as_deref(), Some("pl"), "not corrected");
    assert_eq!(edition.published.as_deref(), Some("2012"), "not corrected");
    Ok(())
}

#[tokio::test]
async fn a_damaged_file_does_not_stop_the_scan() -> TestResult {
    let library = TestLibrary::new().await?;
    let good = comic(&["a"], "")?;
    library.write("1 damaged.cbz", &good[..good.len() / 2])?;
    library.write("2 good.cbz", &good)?;
    library.write("3 text.cbz", b"not an archive")?;

    let report = library.scan().await?;

    assert_eq!(report.added, 3);
    let mut problems: Vec<_> = report.problems.iter().map(|(path, _)| &**path).collect();
    problems.sort_unstable();
    assert_eq!(problems, ["1 damaged.cbz", "3 text.cbz"]);
    for work in library.works().await? {
        let expected = if work.data.title == "2 good" {
            FileState::Ok
        } else {
            FileState::Corrupt
        };
        assert_eq!(library.contents(&work).await?.0, expected);
    }
    let report = library.scan().await?;
    assert_eq!((report.unchanged, report.problems.len()), (3, 0));
    Ok(())
}

#[tokio::test]
async fn a_file_that_became_damaged_keeps_what_is_known() -> TestResult {
    let library = TestLibrary::new().await?;
    library.write("1.cbz", &comic(&["a", "b"], "<Publisher>P</Publisher>")?)?;
    library.scan_and_hash().await?;
    let before = library.only_work().await?;
    let (profile, progress) = library.read(&before).await?;

    library.write("1.cbz", b"damaged")?;
    library.scan().await?;

    let after = library.only_work().await?;
    assert_eq!(after.editions[0].data, before.editions[0].data);
    let (state, manifest) = library.contents(&after).await?;
    assert_eq!(state, FileState::Corrupt);
    assert!(manifest.is_some());
    assert_eq!(
        library
            .database
            .progress(profile, rendition(&after))
            .await?,
        Some(progress)
    );
    assert_eq!(
        library.database.unhashed_files(library.id).await?.len(),
        1,
        "the old hash is forgotten"
    );
    Ok(())
}

#[tokio::test]
async fn an_unmounted_disk_does_not_mark_files_as_missing() -> TestResult {
    let library = TestLibrary::new().await?;
    library.write("Saga/1.cbz", &comic(&["a"], "")?)?;
    library.scan().await?;
    let elsewhere = library.folder.path().join("elsewhere");

    // The mount point is gone, and then it is an empty folder.
    fs::rename(library.path(""), &elsewhere)?;
    let gone = library.scanner.scan_library(library.id, NOW).await;
    assert!(matches!(gone, Err(ScanError::RootUnavailable(_))));
    fs::create_dir(library.path(""))?;
    for folder in ["", "Saga"] {
        let empty = library.scanner.scan_folder(library.id, folder, NOW).await;
        assert!(matches!(empty, Err(ScanError::UnexpectedlyEmpty)));
    }
    assert_eq!(library.missing().await?, 0);

    fs::remove_dir(library.path(""))?;
    fs::rename(&elsewhere, library.path(""))?;
    assert_eq!(library.scan().await?.unchanged, 1);
    Ok(())
}

#[tokio::test]
async fn a_deleted_file_is_missing_until_it_returns() -> TestResult {
    let library = TestLibrary::new().await?;
    let bytes = comic(&["a"], "")?;
    library.write("Saga/1.cbz", &bytes)?;
    library.write("Other/2.cbz", &comic(&["b", "c"], "")?)?;
    library.scan().await?;
    let modified = fs::metadata(library.path("Saga/1.cbz"))?.modified()?;
    let works = library.works().await?;
    let work = works
        .iter()
        .find(|work| work.data.title == "1")
        .ok_or("no work")?;
    let database = &library.database;
    let (user, profile) = database.add_user("anna", "no hash", "Anna").await?;
    database.grant_library_to_user(user, library.id).await?;
    database
        .grant_library_to_profile(profile, library.id)
        .await?;
    let visible = || database.renditions_visible_to(profile, work.id);
    assert_eq!(visible().await?, [rendition(work)]);

    fs::remove_dir_all(library.path("Saga"))?;
    let report = library.scanner.scan_folder(library.id, "Saga", NOW).await?;
    assert_eq!((report.gone, library.missing().await?), (1, 1));
    assert_eq!(visible().await?, []);

    library.write("Saga/1.cbz", &bytes)?;
    File::options()
        .write(true)
        .open(library.path("Saga/1.cbz"))?
        .set_modified(modified)?;
    let report = library.scan().await?;
    assert_eq!((report.returned, report.added), (1, 0));
    assert_eq!(library.missing().await?, 0);
    assert_eq!(visible().await?, [rendition(work)]);
    Ok(())
}

#[tokio::test]
async fn a_file_that_is_still_being_copied_waits_for_the_next_scan() -> TestResult {
    let library = TestLibrary::new().await?;
    let bytes = comic(&["a"], "")?;
    let half = bytes.len() / 2;
    library.write("1.cbz", &bytes[..half])?;
    let scanner =
        Scanner::new(library.database.clone()).with_settle_time(Duration::from_millis(500));

    let copy = async {
        tokio::time::sleep(Duration::from_millis(200)).await;
        library.write("1.cbz", &bytes)
    };
    let (report, copied) = tokio::join!(scanner.scan_library(library.id, NOW), copy);
    copied?;
    let report = report?;

    assert_eq!(report.added, 0);
    assert!(matches!(
        report.problems.as_slice(),
        [(path, Problem::StillChanging)] if path == "1.cbz"
    ));
    assert_eq!(library.scan().await?.added, 1);
    let work = library.only_work().await?;
    assert_eq!(library.contents(&work).await?.0, FileState::Ok);
    Ok(())
}
