// SPDX-License-Identifier: AGPL-3.0-only

//! Joining two renditions that both have a reading history (ADR-0008).

use std::error::Error;

use bayun_domain::{FileState, Fraction, Kind, Position};
use bayun_storage::{
    Database, EditionChange, FileContents, NewLibrary, PlaceReport, ReadingSession, UnixMillis,
};

fn contents() -> FileContents {
    FileContents {
        problem: None,
        size: 1,
        mtime_ns: 1,
        fingerprint: None,
        state: FileState::Ok,
        manifest: None,
        metadata: None,
    }
}

fn report(index: u32, fraction: Fraction, at: i64) -> PlaceReport {
    PlaceReport {
        position: Position::Page { index },
        fraction,
        at: UnixMillis(at),
    }
}

#[tokio::test]
async fn a_replaced_file_passes_on_its_history() -> Result<(), Box<dyn Error>> {
    let (start, half) = (Fraction::try_from(0.01)?, Fraction::try_from(0.5)?);
    let whole = Fraction::try_from(1.0)?;
    let folder = tempfile::tempdir()?;
    let database = Database::open(&folder.path().join("bayun.db")).await?;
    let library = NewLibrary {
        name: "Comics".into(),
        root_path: "/media/comics".into(),
        default_kind: Kind::Comic,
    };
    let library = database.add_library(&library).await?;
    let mut added = Vec::new();
    for path in ["1.cbz", "1 r2.cbz"] {
        let file = database
            .add_comic(library, path, Kind::Comic, path, &contents())
            .await?;
        added.push(file);
    }
    let (older, newer) = (added[0], added[1]);
    let files = database.catalogued_files(library).await?;
    let find = |id| files.iter().find(|file| file.id == id).ok_or("no file");
    let (first, second) = (find(older)?, find(newer)?);

    let mut profiles = Vec::new();
    for (name, on_first, on_second) in [("anna", 10, 20), ("jan", 40, 30)] {
        let (_, profile) = database.add_user(name, "no hash", name).await?;
        for (rendition, time) in [(first.rendition, on_first), (second.rendition, on_second)] {
            // One reading is finished, one ends when the third begins.
            database
                .save_progress(profile, rendition, &report(99, whole, time))
                .await?;
            for at in [time + 1, time + 2] {
                database
                    .start_reading(profile, rendition, &report(0, start, at))
                    .await?;
                let page = u32::try_from(time)?;
                database
                    .save_progress(profile, rendition, &report(page, half, at))
                    .await?;
            }
            let session = ReadingSession {
                client_id: format!("{name} {time}"),
                started_at: UnixMillis(time + 2),
                ended_at: UnixMillis(time + 3),
                start_fraction: half,
                end_fraction: half,
            };
            database.add_session(profile, rendition, &session).await?;
        }
        profiles.push((profile, on_first.max(on_second), on_first.min(on_second)));
    }
    // Read, but the other file was marked as not read later.
    let (_, unread) = database.add_user("mira", "no hash", "mira").await?;
    database
        .save_progress(unread, first.rendition, &report(99, whole, 10))
        .await?;
    database
        .save_progress(unread, second.rendition, &report(5, half, 11))
        .await?;
    database
        .mark_unread(unread, second.rendition, UnixMillis(12))
        .await?;
    // A corrected edition isn't deleted, also when nothing is left in it.
    database
        .correct_edition(
            second.edition,
            &EditionChange {
                publisher: Some(Some("Right".into())),
                ..EditionChange::default()
            },
        )
        .await?;

    database.replace_file(older, newer, UnixMillis(50)).await?;

    for (profile, later, earlier) in profiles {
        let kept = database.progress(profile, first.rendition).await?;
        let page = Position::Page {
            index: u32::try_from(later)?,
        };
        assert_eq!(kept.place, Some((page, half)));
        assert_eq!(kept.updated_at, Some(UnixMillis(later + 2)));
        assert_eq!((kept.is_read, kept.times_read), (true, 2));
        let runs = database.runs(profile, first.rendition).await?;
        let unfinished = runs.iter().filter(|run| run.abandoned_at.is_some());
        assert_eq!((runs.len(), unfinished.count()), (5, 2));
        let open: Vec<_> = runs
            .iter()
            .filter(|run| run.finished_at.is_none() && run.abandoned_at.is_none())
            .collect();
        assert_eq!(open.len(), 1);
        assert_eq!(open[0].started_at, UnixMillis(earlier + 2));
        let sessions = database.sessions(profile, first.rendition).await?;
        assert_eq!(sessions.len(), 2);
    }
    let marked = database.progress(unread, first.rendition).await?;
    assert_eq!((marked.place, marked.is_read), (None, false));
    assert_eq!(marked.times_read, 1, "the history stays");
    let files = database.catalogued_files(library).await?;
    assert!(files.iter().all(|file| file.rendition == first.rendition));
    assert!(database.work(second.work).await?.is_some());
    Ok(())
}
