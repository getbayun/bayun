// SPDX-License-Identifier: AGPL-3.0-only

//! Libraries, accounts and profiles, and what must stay true about them (ADR-0033).

use bayun_domain::Kind;
use bayun_storage::{
    AccountChange, Database, Error, LibraryChange, LibraryId, NewLibrary, ProfileChange,
};
use tempfile::TempDir;

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

async fn database() -> TestResult<(Database, TempDir)> {
    let folder = tempfile::tempdir()?;
    let database = Database::open(&folder.path().join("bayun.db")).await?;
    Ok((database, folder))
}

fn library(root_path: &str) -> NewLibrary {
    NewLibrary {
        name: "Comics".into(),
        root_path: root_path.into(),
        default_kind: Kind::Comic,
    }
}

#[tokio::test]
async fn no_library_is_inside_another() -> TestResult {
    let (database, _folder) = database().await?;
    let manga = database.add_library(&library("/media/manga")).await?;
    let comics = database.add_library(&library("/media/manga2")).await?;
    for taken in ["/media/manga", "/media/manga/new", "/media", "/"] {
        let added = database.add_library(&library(taken)).await;
        assert!(matches!(added, Err(Error::FolderTaken)), "{taken}");
    }

    let to = |root_path: &str| LibraryChange {
        root_path: Some(root_path.into()),
        ..LibraryChange::default()
    };
    let moved = database
        .change_library(comics, &to("/media/manga/new"))
        .await;
    assert!(matches!(moved, Err(Error::FolderTaken)));
    assert!(
        database
            .change_library(manga, &to("/media/manga/new"))
            .await?
    );
    let changed = database.library(manga).await?.ok_or("no library")?;
    assert_eq!(changed.root_path, "/media/manga/new");
    assert_eq!(changed.name, "Comics");

    assert!(database.remove_library(manga).await?);
    assert!(!database.remove_library(manga).await?);
    assert!(!database.change_library(manga, &to("/other")).await?);
    let left = database.libraries(None, 10).await?;
    assert_eq!(
        left.iter().map(|left| left.id).collect::<Vec<_>>(),
        [comics]
    );
    Ok(())
}

#[tokio::test]
async fn an_administrator_always_stays() -> TestResult {
    let (database, _folder) = database().await?;
    let (first, _) = database.add_admin("tavi", "no hash", "Tavi").await?;
    let second = database.add_account("mira", "no hash", false, &[]).await?;
    let admin = |is_admin| AccountChange {
        is_admin: Some(is_admin),
        ..AccountChange::default()
    };
    let demoted = database.change_account(first, &admin(false)).await;
    assert!(matches!(demoted, Err(Error::LastAdmin)));
    let deleted = database.delete_account(first).await;
    assert!(matches!(deleted, Err(Error::LastAdmin)));
    assert!(database.account(first).await?.ok_or("no account")?.is_admin);

    assert!(database.change_account(second, &admin(true)).await?);
    assert!(database.delete_account(first).await?);
    assert!(!database.delete_account(first).await?);
    assert_eq!(database.accounts(None, 10).await?.len(), 1);
    assert_eq!(database.accounts(Some(second), 10).await?, []);
    Ok(())
}

#[tokio::test]
async fn an_account_shares_only_its_libraries() -> TestResult {
    let (database, _folder) = database().await?;
    let own = database.add_library(&library("/media/own")).await?;
    let other = database.add_library(&library("/media/other")).await?;
    let tavi = database
        .add_account("tavi", "no hash", false, &[own])
        .await?;
    let mira = database.add_account("mira", "no hash", false, &[]).await?;

    let first = database.profiles(tavi, None, 10).await?.remove(0);
    assert_eq!((first.name.as_str(), &*first.libraries), ("tavi", &[][..]));
    let child = database.add_profile(tavi, "Child", &[own, own]).await?;
    let visible = database.libraries_visible_to(child, None, 10).await?;
    assert_eq!(visible.iter().map(|one| one.id).collect::<Vec<_>>(), [own]);

    // The answer is the same for a library of others and one that doesn't exist.
    for wrong in [other, LibraryId(999)] {
        let added = database.add_profile(tavi, "Second", &[own, wrong]).await;
        assert!(matches!(added, Err(Error::NoLibrary)));
        let change = ProfileChange {
            name: Some("Renamed".into()),
            libraries: Some(vec![wrong]),
        };
        let changed = database.change_profile(tavi, child, &change).await;
        assert!(matches!(changed, Err(Error::NoLibrary)));
    }
    let kept = database.profile(tavi, child).await?.ok_or("no profile")?;
    assert_eq!(
        (kept.name.as_str(), &*kept.libraries),
        ("Child", &[own][..])
    );

    // Another account can't reach the profile.
    assert_eq!(database.profile(mira, child).await?, None);
    assert!(!database.has_profile(mira, child).await?);
    let change = ProfileChange::default();
    assert!(!database.change_profile(mira, child, &change).await?);
    assert!(!database.delete_profile(mira, child).await?);

    let taken = database.add_profile(tavi, "Child", &[]).await;
    assert!(matches!(taken, Err(Error::ProfileNameTaken)));
    assert!(database.delete_profile(tavi, first.id).await?);
    let last = database.delete_profile(tavi, child).await;
    assert!(matches!(last, Err(Error::LastProfile)));
    assert!(database.has_profile(tavi, child).await?);
    Ok(())
}
