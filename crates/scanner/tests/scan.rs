// SPDX-License-Identifier: AGPL-3.0-only

//! The acceptance criteria of stage 1 (section 8 of HANDOFF.md), checked on real
//! files and a real database.

use std::{
    collections::BTreeSet,
    error::Error,
    fs::{self, File},
    io::{Cursor, Write},
    path::PathBuf,
    time::Duration,
};

use bayun_domain::{CbzManifest, Coverage, CoverageUnit, FileState, Fraction, Kind, Position};
use bayun_scanner::{Problem, ScanError, ScanReport, Scanner};
use bayun_storage::{
    AccountChange, Database, EditionChange, LibraryId, NewLibrary, PlaceReport, ProfileChange,
    ProfileId, Progress, RenditionId, SeriesFolder, UnixMillis, Work,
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

    /// The paths that need attention and why.
    async fn problems(&self) -> TestResult<Vec<String>> {
        let problems = self.database.file_problems(self.id, None, 100).await?;
        let problems = problems.into_iter();
        Ok(problems
            .map(|it| format!("{} {}", it.relative_path, it.problem))
            .collect())
    }

    async fn scan(&self) -> TestResult<ScanReport> {
        Ok(self.scanner.scan_library(self.id, NOW).await?)
    }

    /// All works, in the order they were added.
    async fn works(&self) -> TestResult<Vec<Work>> {
        let files = self.database.catalogued_files(self.id).await?;
        let ids: BTreeSet<_> = files.iter().map(|file| file.work).collect();
        let mut works = Vec::new();
        for id in ids {
            works.push(self.database.work(id).await?.ok_or("no work")?);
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

    /// Path, series and number of every comic that is shown, by path.
    async fn places(&self) -> TestResult<Vec<(String, String, String)>> {
        let folders = self.database.series_folders(self.id).await?;
        let files = self.database.catalogued_files(self.id).await?;
        let shown = files
            .into_iter()
            .filter(|file| !file.is_missing && file.replaced_by.is_none());
        Ok(shown
            .map(|file| {
                let series = file.place.series;
                let title = series.as_ref().and_then(|place| {
                    let folder = folders.iter().find(|folder| folder.series == place.series);
                    folder.map(|folder| folder.title.clone())
                });
                let number = series.and_then(|place| place.number);
                (
                    file.relative_path,
                    title.unwrap_or_default(),
                    number.map_or_default(|number| number.text),
                )
            })
            .collect())
    }

    async fn missing(&self) -> TestResult<usize> {
        let files = self.database.known_files(self.id).await?;
        Ok(files.iter().filter(|file| file.is_missing).count())
    }

    /// Someone reads the comic up to the second page.
    async fn read(&self, work: &Work) -> TestResult<(ProfileId, Progress)> {
        let (_, profile) = self.database.add_user("anna", "no hash", "Anna").await?;
        let report = PlaceReport {
            position: Position::Page { index: 1 },
            fraction: Fraction::try_from(0.5)?,
            at: NOW,
        };
        let id = rendition(work);
        self.database.save_progress(profile, id, &report).await?;
        Ok((profile, self.database.progress(profile, id).await?))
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
    library.write("Senvar/Senvar 1.CBZ", &comic(&["a", "b"], info)?)?;
    library.write("Senvar/notes.txt", b"not a comic")?;
    library.write("Senvar/Senvar 2.CBR", b"not supported")?;
    library.write("Senvar/._Senvar 1.cbz", b"macOS data")?;
    library.write("#recycle/Senvar 0.cbz", &comic(&["a"], "")?)?;

    let report = library.scan().await?;

    assert_eq!((report.added, report.problems.len()), (1, 0));
    assert_eq!(report.skipped_cbr, 1);
    let work = library.only_work().await?;
    assert_eq!(work.data.title, "Senvar 1");
    assert_eq!(file_path(&work), "Senvar/Senvar 1.CBZ");
    let edition = &work.editions[0].data;
    assert_eq!(edition.kind, Kind::Comic);
    assert_eq!(edition.language.as_deref(), Some("en"));
    assert_eq!(edition.publisher.as_deref(), Some("Example"));
    assert_eq!(edition.published.as_deref(), Some("2012"));
    let (state, manifest) = library.contents(&work).await?;
    let pages = manifest.ok_or("no manifest")?.pages;
    let names: Vec<_> = pages.iter().map(|page| &*page.name).collect();
    assert_eq!((state, &*names), (FileState::Ok, &["0.jpg", "1.jpg"][..]));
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
    library.scan().await?;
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
        progress
    );
    Ok(())
}

#[tokio::test]
async fn a_move_is_recognised_when_only_the_new_folder_is_scanned() -> TestResult {
    let library = TestLibrary::new().await?;
    library.write("Old/1.cbz", &comic(&["a"], "")?)?;
    library.scan().await?;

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
    library.scan().await?;

    library.write("copy.cbz", &bytes)?;
    let report = library.scan().await?;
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
    assert!(manifest.is_some_and(|manifest| manifest.pages.len() == 2));
    Ok(())
}

#[tokio::test]
async fn a_corrected_edition_survives_a_rescan() -> TestResult {
    let library = TestLibrary::new().await?;
    let info = "<LanguageISO>en</LanguageISO><Publisher>Wrong</Publisher>";
    library.write("1.cbz", &comic(&["a"], info)?)?;
    library.scan().await?;
    let edition = library.only_work().await?.editions[0].id;
    let corrected = EditionChange {
        publisher: Some(Some("Right".into())),
        ..EditionChange::default()
    };
    library
        .database
        .correct_edition(edition, &corrected)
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

    // The list keeps what an unchanged file can't tell again.
    let damaged = ["1 damaged.cbz damaged", "3 text.cbz damaged"];
    assert_eq!(library.problems().await?, damaged);
    fs::rename(library.path("3 text.cbz"), library.path("3 text"))?;
    library.scan().await?;
    assert_eq!(library.problems().await?, damaged[..1]);
    fs::rename(library.path("3 text"), library.path("3 text.cbz"))?;
    assert_eq!(library.scan().await?.returned, 1);
    assert_eq!(library.problems().await?, damaged);
    library.write("1 damaged.cbz", &good)?;
    library.scan().await?;
    assert_eq!(library.problems().await?, damaged[1..]);
    Ok(())
}

#[tokio::test]
async fn a_scan_of_a_folder_changes_only_its_problems() -> TestResult {
    let library = TestLibrary::new().await?;
    for folder in ["Senvar", "Senvar Deluxe"] {
        library.write(&format!("{folder}/{folder} c1.cbz"), &comic(&[folder], "")?)?;
        library.write(
            &format!("{folder}/{folder} 2.cbz"),
            &comic(&["2", folder], "")?,
        )?;
    }
    library.scan().await?;
    let both = [
        "Senvar Deluxe/Senvar Deluxe 2.cbz no_chapter_marker",
        "Senvar/Senvar 2.cbz no_chapter_marker",
    ];
    assert_eq!(library.problems().await?, both);

    for folder in ["Senvar", "Senvar Deluxe"] {
        let (old, new) = (
            format!("{folder}/{folder} 2.cbz"),
            format!("{folder}/{folder} c2.cbz"),
        );
        library.rename(&old, &new)?;
    }
    let report = library
        .scanner
        .scan_folder(library.id, "Senvar", NOW)
        .await?;
    assert_eq!((report.moved, report.gone, report.missing), (1, 1, 0));
    assert_eq!(library.problems().await?, both[..1]);
    Ok(())
}

#[tokio::test]
async fn a_file_that_became_damaged_keeps_what_is_known() -> TestResult {
    let library = TestLibrary::new().await?;
    let bytes = comic(&["a", "b"], "<Publisher>P</Publisher>")?;
    library.write("1.cbz", &bytes)?;
    library.scan().await?;
    let before = library.only_work().await?;
    let (profile, progress) = library.read(&before).await?;

    library.write("1.cbz", &vec![0; bytes.len()])?;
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
        progress
    );

    // The old fingerprint is forgotten, so the original isn't taken for this file.
    fs::remove_file(library.path("1.cbz"))?;
    library.write("2.cbz", &bytes)?;
    let report = library.scan().await?;
    assert_eq!((report.moved, report.added), (0, 1));
    Ok(())
}

#[tokio::test]
async fn an_unmounted_disk_does_not_mark_files_as_missing() -> TestResult {
    let library = TestLibrary::new().await?;
    library.write("Senvar/1.cbz", &comic(&["a"], "")?)?;
    library.scan().await?;
    let elsewhere = library.folder.path().join("elsewhere");

    // The mount point is gone, and then it is an empty folder.
    fs::rename(library.path(""), &elsewhere)?;
    let gone = library.scanner.scan_library(library.id, NOW).await;
    assert!(matches!(gone, Err(ScanError::RootUnavailable(_))));
    fs::create_dir(library.path(""))?;
    for folder in ["", "Senvar"] {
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
    library.write("Senvar/1.cbz", &bytes)?;
    library.write("Other/2.cbz", &comic(&["b", "c"], "")?)?;
    library.scan().await?;
    let modified = fs::metadata(library.path("Senvar/1.cbz"))?.modified()?;
    let works = library.works().await?;
    let work = works
        .iter()
        .find(|work| work.data.title == "1")
        .ok_or("no work")?;
    let database = &library.database;
    let (user, profile) = database.add_user("anna", "no hash", "Anna").await?;
    let libraries = Some(vec![library.id]);
    let scope = AccountChange {
        libraries: libraries.clone(),
        ..AccountChange::default()
    };
    database.change_account(user, &scope).await?;
    let scope = ProfileChange {
        libraries,
        ..ProfileChange::default()
    };
    database.change_profile(user, profile, &scope).await?;
    let visible = || database.renditions_visible_to(profile, work.id);
    assert_eq!(visible().await?, [rendition(work)]);

    fs::remove_dir_all(library.path("Senvar"))?;
    let report = library
        .scanner
        .scan_folder(library.id, "Senvar", NOW)
        .await?;
    assert_eq!((report.gone, library.missing().await?), (1, 1));
    assert_eq!(visible().await?, []);

    library.write("Senvar/1.cbz", &bytes)?;
    File::options()
        .write(true)
        .open(library.path("Senvar/1.cbz"))?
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
    library.write("1.cbz", &bytes[..1])?;
    let scanner =
        Scanner::new(library.database.clone()).with_settle_time(Duration::from_millis(500));

    // The file grows until the scan ends, so the speed of the machine doesn't matter.
    let copy = async {
        let mut partial = bytes[..1].to_vec();
        loop {
            tokio::time::sleep(Duration::from_millis(20)).await;
            partial.push(0);
            if let Err(error) = library.write("1.cbz", &partial) {
                break error;
            }
        }
    };
    let report = tokio::select! {
        report = scanner.scan_library(library.id, NOW) => report,
        error = copy => return Err(error),
    };
    library.write("1.cbz", &bytes)?;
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

fn place(path: &str, series: &str, number: &str) -> (String, String, String) {
    (path.into(), series.into(), number.into())
}

#[tokio::test]
async fn a_folder_is_a_series_and_metadata_only_describes_it() -> TestResult {
    let library = TestLibrary::new().await?;
    let info = "<Title>The Letter</Title><Series>Senvar: Deluxe</Series><Number>-1</Number>";
    library.write("Senvar (2012)/Senvar 002 (c2c).cbz", &comic(&["a"], "")?)?;
    library.write("Senvar (2012)/x.cbz", &comic(&["b"], info)?)?;
    let long = "Marooned in a Lighthouse Kitchen - My Crew";
    let folder = "Marooned in a Lighthouse Kitchen (Digital) (Scan, Group)";
    let chapter = format!("{folder}/{long} c098 (2024) (Digital).cbz");
    library.write(&chapter, &comic(&["c"], "")?)?;
    // Loose files in the root folder have only their metadata.
    library.write("one.cbz", &comic(&["d"], "<Series>Loose</Series>")?)?;
    library.write("two 2.cbz", &comic(&["e"], "")?)?;

    let report = library.scan().await?;

    assert_eq!((report.added, report.problems.len()), (5, 0));
    let expected = [
        place(&chapter, long, "98"),
        place("Senvar (2012)/Senvar 002 (c2c).cbz", "Senvar: Deluxe", "2"),
        place("Senvar (2012)/x.cbz", "Senvar: Deluxe", "-1"),
        place("one.cbz", "Loose", ""),
        place("two 2.cbz", "", ""),
    ];
    assert_eq!(library.places().await?, expected);
    assert!(
        library
            .works()
            .await?
            .iter()
            .any(|work| work.data.title == "The Letter")
    );

    // A new file can change the title of the whole folder.
    let info = "<Series>Something else</Series>";
    library.write("Senvar (2012)/Senvar 3.cbz", &comic(&["f"], info)?)?;
    library.scan().await?;
    assert_eq!(library.places().await?[1].1, "Senvar (2012)");
    Ok(())
}

#[tokio::test]
async fn a_renamed_folder_keeps_its_series() -> TestResult {
    let library = TestLibrary::new().await?;
    library.write("Senvar/1.cbz", &comic(&["a"], "")?)?;
    library.write("Senvar/2.cbz", &comic(&["b"], "")?)?;
    library.write("Senvar/Extra/1.cbz", &comic(&["c"], "")?)?;
    library.scan().await?;
    let series = library.database.series_folders(library.id).await?;

    library.rename("Senvar/1.cbz", "Senvar (2012)/1.cbz")?;
    library.rename("Senvar/2.cbz", "Senvar (2012)/2.cbz")?;
    library.scan().await?;

    let after = library.database.series_folders(library.id).await?;
    let ids = |folders: &[SeriesFolder]| -> Vec<_> {
        folders
            .iter()
            .map(|folder| (folder.folder.clone(), folder.series))
            .collect()
    };
    assert_eq!(
        ids(&after),
        [
            ("Senvar (2012)".into(), series[0].series),
            ("Senvar/Extra".into(), series[1].series)
        ]
    );
    assert_eq!(after[0].title, "Senvar (2012)");

    // One file moved out of a folder that still has others starts a new series.
    library.rename("Senvar (2012)/2.cbz", "Other/2.cbz")?;
    library.scan().await?;
    let expected = [
        place("Other/2.cbz", "Other", "2"),
        place("Senvar (2012)/1.cbz", "Senvar (2012)", "1"),
        place("Senvar/Extra/1.cbz", "Extra", "1"),
    ];
    assert_eq!(library.places().await?, expected);
    Ok(())
}

#[tokio::test]
async fn the_newest_revision_wins_and_keeps_progress() -> TestResult {
    let library = TestLibrary::new().await?;
    library.write("Senvar/Senvar 003.cbz", &comic(&["a", "b"], "")?)?;
    library.scan().await?;
    let first = library.only_work().await?;
    let (profile, progress) = library.read(&first).await?;

    library.write("Senvar/Senvar 003 r2.cbz", &comic(&["a", "c"], "")?)?;
    let report = library.scan().await?;
    assert!(matches!(
        report.problems.as_slice(),
        [(path, Problem::Replaced { by })]
            if path == "Senvar/Senvar 003.cbz" && by == "Senvar/Senvar 003 r2.cbz"
    ));
    let work = library.only_work().await?;
    assert_eq!(rendition(&work), rendition(&first));
    assert_eq!(file_path(&work), "Senvar/Senvar 003 r2.cbz");
    let kept = library.database.progress(profile, rendition(&work)).await?;
    assert_eq!(kept, progress);
    let again = library.scan().await?;
    assert_eq!((again.problems.len(), again.has_new_problems), (1, false));

    // The newest one is gone, so the older one is shown again.
    fs::remove_file(library.path("Senvar/Senvar 003 r2.cbz"))?;
    library.scan().await?;
    let work = library.only_work().await?;
    assert_eq!(file_path(&work), "Senvar/Senvar 003.cbz");

    // The older one is replaced when it is already gone too.
    fs::remove_file(library.path("Senvar/Senvar 003.cbz"))?;
    library.write("Senvar/Senvar 003 r3.cbz", &comic(&["a", "d"], "")?)?;
    assert_eq!(library.scan().await?.problems.len(), 0);
    assert_eq!(library.problems().await?, [""; 0]);
    let work = library.only_work().await?;
    assert_eq!(rendition(&work), rendition(&first));
    assert_eq!(file_path(&work), "Senvar/Senvar 003 r3.cbz");
    let kept = library.database.progress(profile, rendition(&work)).await?;
    assert_eq!(kept, progress);
    Ok(())
}

#[tokio::test]
async fn a_revision_moved_elsewhere_becomes_a_comic_of_its_own() -> TestResult {
    let library = TestLibrary::new().await?;
    library.write("Senvar/Senvar 3.cbz", &comic(&["a"], "")?)?;
    library.write("Senvar/Senvar 3 r2.cbz", &comic(&["b"], "")?)?;
    library.scan().await?;
    assert_eq!(library.places().await?.len(), 1);

    library.rename("Senvar/Senvar 3.cbz", "Old/Senvar 3.cbz")?;
    library.scan().await?;
    let expected = [
        place("Old/Senvar 3.cbz", "Old", "3"),
        place("Senvar/Senvar 3 r2.cbz", "Senvar", "3"),
    ];
    assert_eq!(library.places().await?, expected);

    // And back again.
    library.rename("Old/Senvar 3.cbz", "Senvar/Senvar 3.cbz")?;
    library.scan().await?;
    assert_eq!(library.places().await?, expected[1..]);
    Ok(())
}

#[tokio::test]
async fn revisions_split_between_folders_do_not_share_progress() -> TestResult {
    for moved in [
        &["Senvar 3", "Senvar 3 r2"][..],
        &["Senvar 3 r3"],
        &["Senvar 3 r2"],
    ] {
        let library = TestLibrary::new().await?;
        for (name, page) in [
            ("Senvar 3", "a"),
            ("Senvar 3 r2", "b"),
            ("Senvar 3 r3", "c"),
        ] {
            library.write(&format!("Senvar/{name}.cbz"), &comic(&[page], "")?)?;
        }
        library.scan().await?;
        assert_eq!(library.places().await?.len(), 1);

        for name in moved {
            library.rename(&format!("Senvar/{name}.cbz"), &format!("Old/{name}.cbz"))?;
        }
        library.scan().await?;

        let files = library.database.catalogued_files(library.id).await?;
        let shown: Vec<_> = files
            .iter()
            .filter(|file| file.replaced_by.is_none())
            .collect();
        assert_eq!(shown.len(), 2, "{moved:?}");
        assert_ne!(shown[0].rendition, shown[1].rendition, "{moved:?}");
        for file in &files {
            if let Some(newer) = file.replaced_by {
                let newer = files.iter().find(|other| other.id == newer);
                assert_eq!(newer.map(|newer| newer.rendition), Some(file.rendition));
            }
        }
        assert!(!library.scan().await?.has_new_problems);
        let after = library.database.catalogued_files(library.id).await?;
        assert_eq!(files, after, "{moved:?}");
    }
    Ok(())
}

#[tokio::test]
async fn a_missing_older_revision_joins_a_new_one() -> TestResult {
    let library = TestLibrary::new().await?;
    library.write("Senvar/Senvar 3.cbz", &comic(&["a"], "")?)?;
    library.write("Senvar/Senvar 3 r3.cbz", &comic(&["b"], "")?)?;
    library.scan().await?;

    fs::remove_file(library.path("Senvar/Senvar 3.cbz"))?;
    library.rename("Senvar/Senvar 3 r3.cbz", "Other/Senvar 3 r3.cbz")?;
    library.write("Senvar/Senvar 3 r2.cbz", &comic(&["c"], "")?)?;
    library.scan().await?;

    let expected = [
        place("Other/Senvar 3 r3.cbz", "Other", "3"),
        place("Senvar/Senvar 3 r2.cbz", "Senvar", "3"),
    ];
    assert_eq!(library.places().await?, expected);
    let files = library.database.catalogued_files(library.id).await?;
    assert_ne!(files[0].rendition, files[1].rendition);
    Ok(())
}

#[tokio::test]
async fn different_comics_with_one_number_stay_separate() -> TestResult {
    let library = TestLibrary::new().await?;
    library.write("Senvar/Senvar 3 r2.cbz", &comic(&["a"], "")?)?;
    library.write("Senvar/Senvar 3 f1.cbz", &comic(&["b"], "")?)?;

    let report = library.scan().await?;

    assert!(matches!(
        report.problems.as_slice(),
        [(path, Problem::SameNumber { other })]
            if path == "Senvar/Senvar 3 r2.cbz" && other == "Senvar/Senvar 3 f1.cbz"
    ));
    assert_eq!(library.places().await?.len(), 2);
    let again = library.scan().await?;
    assert_eq!((again.problems.len(), again.has_new_problems), (1, false));
    Ok(())
}

#[tokio::test]
async fn volumes_and_newer_chapters_share_a_folder() -> TestResult {
    // The title has a number of its own, and several volumes have the same year.
    let title = "Marooned in a Lighthouse Kitchen - My Crew Sailed Off Without Me, But Thanks \
                 to an Endless Pantry I Got LVL 9999 Soup and Am Out For Dessert";
    let volume_years = [
        2022, 2023, 2023, 2023, 2024, 2024, 2024, 2025, 2025, 2025, 2026, 2026,
    ];
    let volumes: Vec<_> = (1..)
        .zip(volume_years)
        .map(|(volume, year)| format!("{title} v{volume:02} ({year}) (Digital)"))
        .collect();
    let chapters: Vec<_> = (212..=221)
        .map(|chapter| format!("{title} c{chapter} (2026) (Digital)"))
        .collect();
    for chapters in [&chapters[..], &[]] {
        let library = TestLibrary::new().await?;
        for name in volumes.iter().chain(chapters) {
            let path = format!("Marooned in a Lighthouse Kitchen/{name}.cbz");
            library.write(&path, &comic(&[name], "")?)?;
        }

        let report = library.scan().await?;

        let all = volumes.len() + chapters.len();
        assert_eq!((report.added, report.problems.len()), (all, 0));
        let folders = library.database.series_folders(library.id).await?;
        assert_eq!((folders.len(), &*folders[0].title), (1, title));
        let files = library.database.catalogued_files(library.id).await?;
        assert!(files.iter().all(|file| file.replaced_by.is_none()));
        let numbers = |unit| -> Vec<_> {
            let places = files.iter().filter_map(|file| file.place.series.as_ref());
            places
                .filter(|place| place.unit == Some(unit))
                .filter_map(|place| place.number.as_ref()?.text.parse::<i32>().ok())
                .collect()
        };
        assert_eq!(numbers(CoverageUnit::Volume), Vec::from_iter(1..=12));
        let expected = Vec::from_iter((212..=221).take(chapters.len()));
        assert_eq!(numbers(CoverageUnit::Chapter), expected);
        let first = files
            .iter()
            .find(|file| file.relative_path.contains(" v01 "));
        let published = first.and_then(|file| file.place.publication.published.as_deref());
        assert_eq!(published, Some("2022"));
    }
    Ok(())
}

#[tokio::test]
async fn a_chapter_without_a_marker_is_reported_in_every_scan() -> TestResult {
    let library = TestLibrary::new().await?;
    library.write("Senvar/Senvar c212.cbz", &comic(&["a"], "")?)?;
    library.write("Senvar/Senvar 213.cbz", &comic(&["b"], "")?)?;
    library.write("Other/Other 1.cbz", &comic(&["c"], "")?)?;

    for _ in 0..2 {
        let report = library.scan().await?;
        assert!(matches!(
            report.problems.as_slice(),
            [(path, Problem::NoChapterMarker)] if path == "Senvar/Senvar 213.cbz"
        ));
    }
    let other = library
        .scanner
        .scan_folder(library.id, "Other", NOW)
        .await?;
    assert_eq!(other.problems.len(), 0);
    assert_eq!(library.places().await?.len(), 3);
    Ok(())
}

#[tokio::test]
async fn a_collected_volume_has_no_number_of_its_own() -> TestResult {
    let library = TestLibrary::new().await?;
    for (path, page) in [
        ("Senvar/Senvar v01.cbz", "a"),
        ("Senvar/Senvar v02.cbz", "b"),
        ("Senvar/Senvar Deluxe v01.cbz", "c"),
    ] {
        library.write(path, &comic(&[page], "")?)?;
    }
    let report = library.scan().await?;
    let same = |report: &ScanReport| {
        let problems = report.problems.iter();
        let same = problems.filter(|(_, problem)| matches!(problem, Problem::SameNumber { .. }));
        same.count()
    };
    assert_eq!(same(&report), 1);
    let works = library.works().await?;
    let edition = |title: &str| {
        let work = works.iter().find(|work| work.data.title == title);
        work.map(|work| (work.id, work.editions[0].id))
            .ok_or("no work")
    };
    let covers = |unit, from, to| -> TestResult<_> {
        Ok(EditionChange {
            coverage: Some(vec![Coverage::new(unit, from, to)?]),
            ..EditionChange::default()
        })
    };
    let (deluxe, deluxe_edition) = edition("Senvar Deluxe v01")?;
    let (regular, regular_edition) = edition("Senvar v01")?;
    let volumes = covers(CoverageUnit::Volume, 1.0, 3.0)?;
    let chapters = covers(CoverageUnit::Chapter, 1.0, 8.0)?;
    let database = &library.database;
    // A scan that began before the correction still has the number.
    let files = database.catalogued_files(library.id).await?;
    let old = files
        .iter()
        .find(|file| file.work == deluxe)
        .ok_or("no file")?;
    assert!(
        old.place
            .series
            .as_ref()
            .is_some_and(|place| place.number.is_some())
    );
    database.correct_edition(deluxe_edition, &volumes).await?;
    database.correct_edition(regular_edition, &chapters).await?;
    let has_number = async |work| -> TestResult<bool> {
        Ok(database.series_of_work(work).await?[0].1.is_some())
    };
    assert!(!has_number(deluxe).await?);
    database
        .place_comic(deluxe, deluxe_edition, &old.place)
        .await?;
    assert!(!has_number(deluxe).await?, "an old number came back");
    assert!(
        has_number(regular).await?,
        "chapters don't make it collected"
    );

    assert_eq!(same(&library.scan().await?), 0);
    assert!(!has_number(deluxe).await? && has_number(regular).await?);

    let nothing = EditionChange {
        coverage: Some(Vec::new()),
        ..EditionChange::default()
    };
    let to_scan = database.correct_edition(deluxe_edition, &nothing).await?;
    assert_eq!(to_scan, Some(vec![library.id]));
    assert_eq!(same(&library.scan().await?), 1);
    assert!(has_number(deluxe).await?);
    Ok(())
}
