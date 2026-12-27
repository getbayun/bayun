// SPDX-License-Identifier: AGPL-3.0-only

//! The model test of stage 0: the cases from section 8 of HANDOFF.md are saved
//! to a real database file and read back.

use std::error::Error;

use bayun_domain::{
    Coverage, CoverageUnit, Format, Fraction, Kind, Position, SequenceNumber, TextContext,
};
use bayun_storage::{
    AccountChange, Database, EditionData, EditionId, File, LibraryId, LinePlace, NewLibrary,
    PlaceReport, ProfileChange, ProfileId, Progress, ReadingRun, ReadingSession, RenditionId,
    SeriesId, UnixMillis, UserId, WorkData, WorkId,
};
use tempfile::TempDir;

type TestResult<T = ()> = Result<T, Box<dyn Error>>;

/// A database in a temporary folder, which is deleted at the end of the test.
struct TestDatabase {
    database: Database,
    folder: TempDir,
}

impl TestDatabase {
    async fn new() -> TestResult<Self> {
        let folder = tempfile::tempdir()?;
        let database = Database::open(&folder.path().join("bayun.db")).await?;
        Ok(Self { database, folder })
    }

    /// Closes the file and opens it again, so that nothing is read from memory.
    async fn reopen(self) -> TestResult<Self> {
        self.database.close().await;
        let database = Database::open(&self.folder.path().join("bayun.db")).await?;
        Ok(Self { database, ..self })
    }

    async fn library(&self, name: &str, default_kind: Kind) -> TestResult<LibraryId> {
        let library = NewLibrary {
            name: name.into(),
            root_path: format!("/media/{name}"),
            default_kind,
        };
        Ok(self.database.add_library(&library).await?)
    }

    async fn series(&self, title: &str) -> TestResult<SeriesId> {
        Ok(self.database.add_series(title, title).await?)
    }

    async fn work(&self, title: &str) -> TestResult<WorkId> {
        Ok(self.database.add_work(&work_data(title)).await?)
    }

    /// Adds a work with one edition in one format and one file.
    async fn simple_work(
        &self,
        title: &str,
        kind: Kind,
        format: Format,
        library: LibraryId,
    ) -> TestResult<(WorkId, RenditionId)> {
        let work = self.work(title).await?;
        let edition = self
            .database
            .add_edition(work, &EditionData::new(kind))
            .await?;
        let rendition = self
            .rendition(edition, format, &[file(library, title, 0)])
            .await?;
        Ok((work, rendition))
    }

    async fn rendition(
        &self,
        edition: EditionId,
        format: Format,
        files: &[File],
    ) -> TestResult<RenditionId> {
        let rendition = self.database.add_rendition(edition, format).await?;
        for file in files {
            self.database.add_file(rendition, file).await?;
        }
        Ok(rendition)
    }

    async fn user_with_profile(&self) -> TestResult<(UserId, ProfileId)> {
        Ok(self
            .database
            .add_user("anna", "not a real hash", "Anna")
            .await?)
    }
}

fn work_data(title: &str) -> WorkData {
    WorkData {
        title: title.into(),
        sort_title: title.to_lowercase(),
        first_published: Some("1897".into()),
    }
}

fn file(library: LibraryId, name: &str, part_index: u32) -> File {
    File {
        library,
        relative_path: format!("{name}/{part_index}"),
        part_index,
        size: 5_000_000_000,
        mtime_ns: 1_798_300_800_123_456_789,
    }
}

fn number(text: &str, sort: f64) -> SequenceNumber {
    SequenceNumber {
        text: text.into(),
        sort: Some(sort),
    }
}

fn report(position: Position, fraction: f64, at: i64) -> TestResult<PlaceReport> {
    Ok(PlaceReport {
        position,
        fraction: Fraction::try_from(fraction)?,
        at: UnixMillis(at),
    })
}

/// What is saved after this report.
fn place(report: &PlaceReport) -> (Position, Fraction) {
    (report.position.clone(), report.fraction)
}

#[tokio::test]
async fn a_work_keeps_its_editions_formats_and_files() -> TestResult {
    let test = TestDatabase::new().await?;
    let books = test.library("books", Kind::Ebook).await?;
    let recordings = test.library("recordings", Kind::Audiobook).await?;
    let work = test.work("Dracula").await?;

    let first = EditionData {
        statement: Some("1st edition".into()),
        number: Some(1),
        language: Some("en".into()),
        publisher: Some("Example Press".into()),
        published: Some("1897-05-26".into()),
        ..EditionData::new(Kind::Ebook)
    };
    let second = EditionData {
        title: Some("Dracula, revised".into()),
        statement: Some("2nd revised edition".into()),
        number: Some(2),
        ..EditionData::new(Kind::Ebook)
    };
    let audiobook = EditionData::new(Kind::Audiobook);
    let parts = [0, 1, 2].map(|part| file(recordings, "dracula", part));

    let first_id = test.database.add_edition(work, &first).await?;
    let second_id = test.database.add_edition(work, &second).await?;
    let audiobook_id = test.database.add_edition(work, &audiobook).await?;
    let epub_files = [file(books, "dracula.epub", 0)];
    let epub = test.rendition(first_id, Format::Epub, &epub_files).await?;
    let pdf_files = [file(books, "dracula.pdf", 0)];
    let pdf = test.rendition(first_id, Format::Pdf, &pdf_files).await?;
    // Added out of order: the part number decides, not the order of adding.
    let shuffled = [2, 0, 1].map(|part: usize| parts[part].clone());
    let audio = test
        .rendition(audiobook_id, Format::Audio, &shuffled)
        .await?;

    let test = test.reopen().await?;
    let saved = test.database.work(work).await?.ok_or("no work")?;

    assert_eq!(saved.data, work_data("Dracula"));
    let [saved_first, saved_second, saved_audiobook] = saved.editions.as_slice() else {
        return Err("expected three editions".into());
    };
    assert_eq!((saved_first.id, &saved_first.data), (first_id, &first));
    assert_eq!((saved_second.id, &saved_second.data), (second_id, &second));
    assert_eq!(saved_audiobook.data, audiobook);

    let [saved_epub, saved_pdf] = saved_first.renditions.as_slice() else {
        return Err("expected two renditions".into());
    };
    assert_eq!((saved_epub.id, saved_epub.format), (epub, Format::Epub));
    assert_eq!(saved_epub.files, epub_files);
    assert_eq!((saved_pdf.id, saved_pdf.format), (pdf, Format::Pdf));
    assert_eq!(saved_pdf.files, pdf_files);
    assert_eq!(saved_second.renditions, []);

    let [saved_audio] = saved_audiobook.renditions.as_slice() else {
        return Err("expected one recording".into());
    };
    assert_eq!((saved_audio.id, saved_audio.format), (audio, Format::Audio));
    assert_eq!(saved_audio.files, parts);
    Ok(())
}

#[tokio::test]
async fn a_comic_belongs_to_two_series() -> TestResult {
    let test = TestDatabase::new().await?;
    let work = test.work("Crossover").await?;
    let main = test.series("Main").await?;
    let event = test.series("Event").await?;
    let half = number("10.5", 10.5);
    let special = SequenceNumber {
        text: "Special".into(),
        sort: None,
    };
    test.database
        .add_work_to_series(work, main, Some(&half))
        .await?;
    test.database
        .add_work_to_series(work, event, Some(&special))
        .await?;

    let test = test.reopen().await?;
    let series = test.database.series_of_work(work).await?;

    assert_eq!(series, [(main, Some(half)), (event, Some(special))]);
    Ok(())
}

#[tokio::test]
async fn a_deluxe_volume_covers_three_regular_volumes() -> TestResult {
    let test = TestDatabase::new().await?;
    let series = test.series("Senvar").await?;
    for (title, volume) in [("Senvar 1", 1.0), ("Senvar 2", 2.0), ("Senvar 3", 3.0)] {
        let work = test.work(title).await?;
        let volume = number(&volume.to_string(), volume);
        test.database
            .add_work_to_series(work, series, Some(&volume))
            .await?;
    }
    let deluxe_line = test.database.add_series_line(series, "Deluxe").await?;
    let deluxe = test.work("Senvar Deluxe 1").await?;
    test.database
        .add_work_to_series(deluxe, series, None)
        .await?;
    let edition = EditionData {
        line: Some(LinePlace {
            line: deluxe_line,
            number: Some(number("1", 1.0)),
        }),
        coverage: vec![Coverage::new(CoverageUnit::Volume, 1.0, 3.0)?],
        ..EditionData::new(Kind::Comic)
    };
    test.database.add_edition(deluxe, &edition).await?;

    let test = test.reopen().await?;
    let saved = test.database.work(deluxe).await?.ok_or("no work")?;

    assert_eq!(saved.editions[0].data, edition);
    assert_eq!(
        test.database.series_of_work(deluxe).await?,
        [(series, None)]
    );
    Ok(())
}

#[tokio::test]
async fn magazines_and_podcasts_fit_the_model() -> TestResult {
    let test = TestDatabase::new().await?;
    let library = test.library("magazines", Kind::Magazine).await?;

    let magazine = test.series("Monthly").await?;
    let issue = test.work("Monthly, May 2026").await?;
    test.database
        .add_work_to_series(issue, magazine, Some(&number("5/2026", 5.0)))
        .await?;
    let issue_data = EditionData {
        published: Some("2026-05-01".into()),
        ..EditionData::new(Kind::Magazine)
    };
    let issue_edition = test.database.add_edition(issue, &issue_data).await?;
    test.rendition(issue_edition, Format::Pdf, &[file(library, "may", 0)])
        .await?;

    let podcast = test.series("Talks").await?;
    let episode = test.work("Episode 1").await?;
    test.database
        .add_work_to_series(episode, podcast, Some(&number("1", 1.0)))
        .await?;
    let episode_data = EditionData::new(Kind::Podcast);
    test.database.add_edition(episode, &episode_data).await?;

    let test = test.reopen().await?;
    let issue = test.database.work(issue).await?.ok_or("no issue")?;
    let episode = test.database.work(episode).await?.ok_or("no episode")?;

    assert_eq!(issue.editions[0].data, issue_data);
    assert_eq!(issue.editions[0].renditions[0].format, Format::Pdf);
    assert_eq!(episode.editions[0].data, episode_data);
    assert_eq!(episode.editions[0].renditions, [], "not downloaded yet");
    Ok(())
}

#[tokio::test]
async fn every_format_keeps_its_own_kind_of_position() -> TestResult {
    let test = TestDatabase::new().await?;
    let library = test.library("all", Kind::Ebook).await?;
    let (_, profile) = test.user_with_profile().await?;
    let locator = Position::Locator {
        href: "text/ch3.xhtml".into(),
        progression: Fraction::try_from(0.42)?,
        text: Some(TextContext {
            before: "zażółć ".into(),
            after: "gęślą jaźń".into(),
        }),
        cfi: None,
    };
    let page = Position::Page { index: 12 };
    let time = Position::Time { ms: 734_000 };

    for (kind, format, fitting, wrong) in [
        (Kind::Comic, Format::Cbz, &page, &time),
        (Kind::Comic, Format::Pdf, &page, &locator),
        (Kind::Ebook, Format::Epub, &locator, &page),
        (Kind::Audiobook, Format::Audio, &time, &page),
    ] {
        let (_, rendition) = test
            .simple_work(format.as_str(), kind, format, library)
            .await?;
        let progress = test.database.progress(profile, rendition).await?;
        assert_eq!(progress, Progress::default());

        let saved = report(fitting.clone(), 0.3, 1_000)?;
        test.database
            .save_progress(profile, rendition, &saved)
            .await?;
        let rejected = report(wrong.clone(), 0.9, 2_000)?;
        let error = test
            .database
            .save_progress(profile, rendition, &rejected)
            .await;

        assert!(
            matches!(error, Err(bayun_storage::Error::PositionDoesNotFit(f)) if f == format),
            "{format:?}"
        );
        assert_eq!(
            test.database.progress(profile, rendition).await?.place,
            Some(place(&saved))
        );
    }
    Ok(())
}

#[tokio::test]
async fn later_progress_wins() -> TestResult {
    let test = TestDatabase::new().await?;
    let library = test.library("comics", Kind::Comic).await?;
    let (_, profile) = test.user_with_profile().await?;
    let (_, comic) = test
        .simple_work("Comic", Kind::Comic, Format::Cbz, library)
        .await?;
    let at = |index, time| report(Position::Page { index }, 0.5, time);

    test.database
        .save_progress(profile, comic, &at(5, 2_000)?)
        .await?;
    // A phone that was offline sends what it saved earlier.
    test.database
        .save_progress(profile, comic, &at(9, 1_000)?)
        .await?;
    assert_eq!(
        test.database.progress(profile, comic).await?.place,
        Some(place(&at(5, 2_000)?))
    );

    test.database
        .save_progress(profile, comic, &at(2, 3_000)?)
        .await?;
    assert_eq!(
        test.database.progress(profile, comic).await?.place,
        Some(place(&at(2, 3_000)?))
    );
    Ok(())
}

#[tokio::test]
async fn reading_again_keeps_the_first_reading() -> TestResult {
    let test = TestDatabase::new().await?;
    let library = test.library("comics", Kind::Comic).await?;
    let (_, profile) = test.user_with_profile().await?;
    let (_, comic) = test
        .simple_work("Comic", Kind::Comic, Format::Cbz, library)
        .await?;
    let read = async |pages: &[(u32, i64)]| -> TestResult {
        for (number, at) in pages {
            let position = Position::Page { index: number - 1 };
            let report = report(position, f64::from(*number) / 20.0, *at)?;
            test.database.save_progress(profile, comic, &report).await?;
        }
        Ok(())
    };
    let sitting = |id: &str, from: i64, to: i64| -> TestResult<ReadingSession> {
        Ok(ReadingSession {
            client_id: id.into(),
            started_at: UnixMillis(from),
            ended_at: UnixMillis(to),
            start_fraction: Fraction::try_from(0.05)?,
            end_fraction: Fraction::try_from(1.0)?,
        })
    };

    // The second sitting is sent before anything says that it is a new reading.
    read(&[(1, 1_000), (20, 2_000), (1, 5_000), (3, 6_000)]).await?;
    let (first, second) = (sitting("1", 900, 2_100)?, sitting("2", 4_900, 6_000)?);
    let between = sitting("3", 3_000, 3_500)?;
    for session in [&first, &second, &between, &first] {
        test.database.add_session(profile, comic, session).await?;
    }
    read(&[(12, 8_000), (20, 9_000), (1, 9_500), (6, 9_600)]).await?;

    let runs = test.database.runs(profile, comic).await?;
    let times = |run: &ReadingRun| (run.started_at.0, run.finished_at.map(|at| at.0));
    assert_eq!(
        runs.iter().map(times).collect::<Vec<_>>(),
        [(1_000, Some(2_000)), (5_000, Some(9_000)), (9_500, None)]
    );
    let progress = test.database.progress(profile, comic).await?;
    assert_eq!((progress.is_read, progress.times_read), (true, 2));
    assert_eq!(progress.last_finished_at, Some(UnixMillis(9_000)));

    let (_, stranger) = test.database.add_user("jan", "no hash", "Jan").await?;
    assert!(!test.database.delete_run(stranger, runs[1].id).await?);
    assert!(test.database.delete_run(profile, runs[1].id).await?);
    let kept = test.database.sessions(profile, comic).await?;
    assert_eq!(
        kept,
        [first.clone(), between.clone()],
        "only its own sitting is deleted"
    );
    assert!(test.database.progress(profile, comic).await?.is_read);

    // Another person can have the same identifier of a sitting.
    test.database.add_session(stranger, comic, &first).await?;
    assert!(test.database.delete_run(profile, runs[0].id).await?);
    assert_eq!(test.database.sessions(profile, comic).await?, [between]);
    let progress = test.database.progress(profile, comic).await?;
    assert_eq!((progress.is_read, progress.times_read), (false, 0));
    assert!(progress.place.is_some());

    test.database.delete_history(profile).await?;
    assert_eq!(test.database.runs(profile, comic).await?, []);
    assert_eq!(test.database.sessions(profile, comic).await?, []);
    assert_eq!(test.database.sessions(stranger, comic).await?, [first]);
    Ok(())
}

#[tokio::test]
async fn history_can_be_turned_off() -> TestResult {
    let test = TestDatabase::new().await?;
    let library = test.library("comics", Kind::Comic).await?;
    let (user, profile) = test.user_with_profile().await?;
    let (_, comic) = test
        .simple_work("Comic", Kind::Comic, Format::Cbz, library)
        .await?;
    let read = async |number: u32, at: i64| -> TestResult {
        let position = Position::Page { index: number - 1 };
        let report = report(position, f64::from(number) / 20.0, at)?;
        Ok(test.database.save_progress(profile, comic, &report).await?)
    };
    let turn = async |saves_history: bool| -> TestResult {
        let change = ProfileChange {
            saves_history: Some(saves_history),
            ..ProfileChange::default()
        };
        assert!(test.database.change_profile(user, profile, &change).await?);
        Ok(())
    };

    read(2, 1_000).await?;
    read(4, 2_000).await?;
    turn(false).await?;
    read(20, 3_000).await?;
    let sitting = ReadingSession {
        client_id: "1".into(),
        started_at: UnixMillis(2_500),
        ended_at: UnixMillis(3_000),
        start_fraction: Fraction::try_from(0.2)?,
        end_fraction: Fraction::try_from(1.0)?,
    };
    test.database.add_session(profile, comic, &sitting).await?;
    turn(true).await?;

    let runs = test.database.runs(profile, comic).await?;
    let ends: Vec<_> = runs
        .iter()
        .map(|run| (run.finished_at, run.abandoned_at))
        .collect();
    assert_eq!(ends, [(None, Some(UnixMillis(2_000)))]);
    assert_eq!(test.database.sessions(profile, comic).await?, []);
    let progress = test.database.progress(profile, comic).await?;
    assert_eq!((progress.is_read, progress.times_read), (true, 0));

    test.database
        .mark_unread(profile, comic, UnixMillis(4_000))
        .await?;
    read(20, 3_500).await?;
    let progress = test.database.progress(profile, comic).await?;
    let expected = Progress {
        updated_at: Some(UnixMillis(4_000)),
        ..Progress::default()
    };
    assert_eq!(progress, expected);
    Ok(())
}

#[tokio::test]
async fn profiles_of_one_account_are_separate() -> TestResult {
    let test = TestDatabase::new().await?;
    let books = test.library("books", Kind::Ebook).await?;
    let recordings = test.library("recordings", Kind::Audiobook).await?;
    let work = test.work("Dracula").await?;
    let ebook = test
        .database
        .add_edition(work, &EditionData::new(Kind::Ebook))
        .await?;
    let epub = test
        .rendition(ebook, Format::Epub, &[file(books, "epub", 0)])
        .await?;
    let audiobook = test
        .database
        .add_edition(work, &EditionData::new(Kind::Audiobook))
        .await?;
    let parts = [file(recordings, "audio", 0), file(recordings, "audio", 1)];
    let audio = test.rendition(audiobook, Format::Audio, &parts).await?;

    let (user, parent) = test.user_with_profile().await?;
    let visible = |profile| test.database.renditions_visible_to(profile, work);
    let account_scope = |libraries: &[LibraryId]| AccountChange {
        libraries: Some(libraries.to_vec()),
        ..AccountChange::default()
    };
    let profile_scope = ProfileChange {
        libraries: Some(vec![books, recordings]),
        ..ProfileChange::default()
    };

    let both = account_scope(&[books, recordings]);
    assert!(test.database.change_account(user, &both).await?);
    assert_eq!(visible(parent).await?, [], "no entry means no access");

    let child = test
        .database
        .add_profile(user, "Child", &[recordings])
        .await?;
    let changed = test.database.change_profile(user, parent, &profile_scope);
    assert!(changed.await?);
    assert_eq!(visible(parent).await?, [epub, audio]);
    assert_eq!(visible(child).await?, [audio]);

    let from_parent = report(Position::Time { ms: 60_000 }, 0.6, 1_000)?;
    let from_child = report(Position::Time { ms: 10_000 }, 0.1, 1_000)?;
    test.database
        .save_progress(parent, audio, &from_parent)
        .await?;
    test.database
        .save_progress(child, audio, &from_child)
        .await?;
    assert_eq!(
        test.database.progress(parent, audio).await?.place,
        Some(place(&from_parent))
    );
    assert_eq!(
        test.database.progress(child, audio).await?.place,
        Some(place(&from_child))
    );

    let only_books = account_scope(&[books]);
    test.database.change_account(user, &only_books).await?;
    assert_eq!(
        visible(parent).await?,
        [epub],
        "the account's scope is the limit"
    );
    assert_eq!(visible(child).await?, []);

    test.database.change_account(user, &both).await?;
    assert_eq!(
        visible(child).await?,
        [],
        "a library given back stays hidden"
    );
    Ok(())
}

#[tokio::test]
async fn progress_and_history_protect_a_rendition() -> TestResult {
    let test = TestDatabase::new().await?;
    let library = test.library("comics", Kind::Comic).await?;
    let (_, profile) = test.user_with_profile().await?;
    let mut works = Vec::new();
    for title in ["unread", "with progress", "with history"] {
        works.push(
            test.simple_work(title, Kind::Comic, Format::Cbz, library)
                .await?,
        );
    }
    let [(_, unread), (work, with_progress), (_, with_history)] = works[..] else {
        return Err("expected three works".into());
    };
    let saved = report(Position::Page { index: 3 }, 0.2, 1_000)?;
    let sitting = ReadingSession {
        client_id: "1".into(),
        started_at: UnixMillis(1_000),
        ended_at: UnixMillis(2_000),
        start_fraction: Fraction::try_from(0.0)?,
        end_fraction: Fraction::try_from(0.2)?,
    };
    test.database
        .save_progress(profile, with_progress, &saved)
        .await?;
    test.database
        .add_session(profile, with_history, &sitting)
        .await?;

    test.database.remove_library(library).await?;
    test.database.delete_rendition(unread).await?;
    assert!(test.database.delete_rendition(with_progress).await.is_err());
    assert!(test.database.delete_rendition(with_history).await.is_err());

    let saved_work = test.database.work(work).await?.ok_or("no work")?;
    let rendition = &saved_work.editions[0].renditions[0];
    assert_eq!((rendition.id, rendition.files.len()), (with_progress, 0));
    assert_eq!(
        test.database.progress(profile, with_progress).await?.place,
        Some(place(&saved))
    );
    assert_eq!(
        test.database.sessions(profile, with_history).await?,
        [sitting]
    );
    Ok(())
}
