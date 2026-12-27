// SPDX-License-Identifier: AGPL-3.0-only

//! What is known about thumbnails (ADR-0074).

use std::error::Error;

use bayun_domain::{CbzManifest, FileState, Kind, ManifestPage};
use bayun_storage::{CoverResult, Database, FileContents, FileId, LibraryId, NewLibrary};

type TestResult<T = ()> = Result<T, Box<dyn Error>>;

const RULES: u32 = 1;

fn contents(fingerprint: &str) -> FileContents {
    let page = |entry| ManifestPage {
        entry,
        name: format!("{entry}.jpg"),
    };
    FileContents {
        problem: None,
        size: 1,
        mtime_ns: 1,
        fingerprint: Some(fingerprint.into()),
        state: FileState::Ok,
        manifest: Some(CbzManifest {
            pages: vec![page(4), page(2)],
            right_to_left: true,
        }),
        metadata: None,
    }
}

async fn wanted(database: &Database, rules: u32) -> TestResult<Vec<FileId>> {
    let wanted = database.wanted_covers(rules, None, 10).await?;
    Ok(wanted.into_iter().map(|cover| cover.file).collect())
}

async fn problems(database: &Database, library: LibraryId) -> TestResult<Vec<String>> {
    let problems = database.file_problems(library, None, 10).await?;
    let count = database.count_file_problems(library, "").await?;
    assert_eq!(count, i64::try_from(problems.len())?);
    Ok(problems.into_iter().map(|it| it.problem).collect())
}

#[tokio::test]
async fn an_image_that_stops_the_server_twice_is_left_alone() -> TestResult {
    let folder = tempfile::tempdir()?;
    let database = Database::open(&folder.path().join("bayun.db")).await?;
    let library = NewLibrary {
        name: "Comics".into(),
        root_path: "/media/comics".into(),
        default_kind: Kind::Comic,
    };
    let library = database.add_library(&library).await?;
    let mut files = Vec::new();
    for name in ["a", "b"] {
        let contents = contents(name);
        let added = database.add_comic(library, name, Kind::Comic, name, &contents);
        files.push(added.await?);
    }
    let (first, second) = (files[0], files[1]);
    let newest = database.wanted_covers(RULES, None, 1).await?.remove(0);
    assert_eq!((newest.file, newest.right_to_left), (second, true));
    assert_eq!((newest.entry, newest.next_entry), (4, Some(2)));
    let next = database.wanted_covers(RULES, Some(second), 10).await?;
    assert_eq!(next.len(), 1);

    // The server stops for the first time, which can also be a power cut.
    assert!(database.start_cover(first, "a", RULES).await?);
    assert_eq!(wanted(&database, RULES).await?, [second, first]);
    assert_eq!(problems(&database, library).await?, [""; 0]);
    // And for the second time.
    assert!(database.start_cover(first, "a", RULES).await?);
    assert_eq!(wanted(&database, RULES).await?, [second]);
    assert_eq!(problems(&database, library).await?, ["cover_crashed"]);

    // Other contents get another chance.
    database.replace_contents(first, &contents("a2")).await?;
    assert_eq!(wanted(&database, RULES).await?, [second, first]);
    assert_eq!(problems(&database, library).await?, [""; 0]);
    assert!(!database.start_cover(first, "a", RULES).await?);
    assert!(database.start_cover(first, "a2", RULES).await?);
    let made = |version: &str| CoverResult::Made {
        version: version.into(),
        bytes: 10,
    };
    database
        .finish_cover(first, "a", RULES, made("old"))
        .await?;
    assert_eq!(wanted(&database, RULES).await?, [second, first]);
    database
        .finish_cover(first, "a2", RULES, made("new"))
        .await?;
    // Two files with the same contents share the images.
    database
        .finish_cover(second, "b", RULES, made("new"))
        .await?;
    assert_eq!(wanted(&database, RULES).await?, []);
    assert_eq!(database.cover_versions().await?, ["new"]);
    assert_eq!(database.cover_bytes().await?, 10);

    // New rules and a deleted cache folder make them again.
    assert_eq!(wanted(&database, RULES + 1).await?, [second, first]);
    database.forget_cover_versions(&["new".into()]).await?;
    assert_eq!(wanted(&database, RULES).await?, [second, first]);

    let failed = CoverResult::Failed {
        problem: "cover_too_large",
        detail: None,
    };
    database.finish_cover(first, "a2", RULES, failed).await?;
    assert_eq!(wanted(&database, RULES).await?, [second]);
    assert_eq!(problems(&database, library).await?, ["cover_too_large"]);
    Ok(())
}
