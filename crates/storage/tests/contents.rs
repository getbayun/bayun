// SPDX-License-Identifier: AGPL-3.0-only

//! Saving the pages of comics, and the numbers of deleted rows (ADR-0070).

use std::error::Error;

use bayun_domain::{CbzManifest, FileState, Kind, ManifestPage};
use bayun_storage::{Database, FileContents, FileId, LibraryId, NewLibrary, UnixMillis};
use tempfile::TempDir;

type TestResult<T = ()> = Result<T, Box<dyn Error>>;

async fn library() -> TestResult<(TempDir, Database, LibraryId)> {
    let folder = tempfile::tempdir()?;
    let database = Database::open(&folder.path().join("bayun.db")).await?;
    let library = NewLibrary {
        name: "Comics".into(),
        root_path: "/media/comics".into(),
        default_kind: Kind::Comic,
    };
    let library = database.add_library(&library).await?;
    Ok((folder, database, library))
}

fn manifest(names: &[&str], right_to_left: bool) -> CbzManifest {
    let pages = (0..).zip(names).map(|(entry, &name)| ManifestPage {
        entry,
        name: name.into(),
    });
    CbzManifest {
        pages: pages.collect(),
        right_to_left,
    }
}

fn contents(state: FileState, manifest: Option<CbzManifest>) -> FileContents {
    FileContents {
        problem: None,
        size: 1,
        mtime_ns: 1,
        fingerprint: None,
        state,
        manifest,
        metadata: None,
    }
}

async fn add(database: &Database, library: LibraryId, path: &str) -> TestResult<FileId> {
    let comic = contents(
        FileState::Ok,
        Some(manifest(&["b \"1\".jpg", "ą.jpg"], true)),
    );
    let file = database.add_comic(library, path, Kind::Comic, path, &comic);
    Ok(file.await?)
}

#[tokio::test]
async fn pages_change_with_the_file_and_stay_when_it_is_damaged() -> TestResult {
    let (_folder, database, library) = library().await?;
    let file = add(&database, library, "1.cbz").await?;
    let rendition = database.catalogued_files(library).await?[0].rendition;
    let first = manifest(&["b \"1\".jpg", "ą.jpg"], true);
    let saved = database.cbz_contents(rendition).await?;
    assert_eq!(saved, Some((FileState::Ok, Some(first.clone()))));

    let damaged = contents(FileState::Corrupt, None);
    database.replace_contents(file, &damaged).await?;
    let saved = database.cbz_contents(rendition).await?;
    assert_eq!(saved, Some((FileState::Corrupt, Some(first))));

    let second = manifest(&["c.jpg"], false);
    let repaired = contents(FileState::Ok, Some(second.clone()));
    database.replace_contents(file, &repaired).await?;
    let saved = database.cbz_contents(rendition).await?;
    assert_eq!(saved, Some((FileState::Ok, Some(second))));
    Ok(())
}

#[tokio::test]
async fn the_number_of_a_deleted_work_is_not_used_again() -> TestResult {
    let (_folder, database, library) = library().await?;
    let older = add(&database, library, "1.cbz").await?;
    let newer = add(&database, library, "1 r2.cbz").await?;
    let files = database.catalogued_files(library).await?;
    let deleted = files
        .iter()
        .find(|file| file.id == newer)
        .ok_or("no file")?;

    // Joining two versions deletes the work, edition and rendition of the second.
    database.replace_file(older, newer, UnixMillis(1)).await?;
    assert!(database.work(deleted.work).await?.is_none());
    let next = add(&database, library, "2.cbz").await?;

    let files = database.catalogued_files(library).await?;
    let next = files.iter().find(|file| file.id == next).ok_or("no file")?;
    assert!(next.work > deleted.work);
    assert!(next.edition > deleted.edition);
    assert!(next.rendition > deleted.rendition);
    Ok(())
}
