// SPDX-License-Identifier: AGPL-3.0-only

//! What a correction of an edition changes around it (ADR-0026).

use std::error::Error;

use bayun_domain::{Coverage, CoverageUnit, Format, Kind, SequenceNumber};
use bayun_storage::{
    Database, EditionChange, EditionData, File, NewLibrary, PlaceInLine, SeriesId, WorkData,
};
use sqlx::{Connection, SqliteConnection, sqlite::SqliteConnectOptions};

fn line(place: Option<(SeriesId, &str)>) -> EditionChange {
    let line = place.map(|(series, number)| PlaceInLine {
        series,
        name: "Deluxe".into(),
        number: Some(SequenceNumber::read(number)),
    });
    EditionChange {
        line: Some(line),
        ..EditionChange::default()
    }
}

#[tokio::test]
async fn a_line_stays_as_long_as_an_edition_uses_it() -> Result<(), Box<dyn Error>> {
    let folder = tempfile::tempdir()?;
    let path = folder.path().join("bayun.db");
    let database = Database::open(&path).await?;
    let mut connection =
        SqliteConnection::connect_with(&SqliteConnectOptions::new().filename(&path)).await?;
    let mut lines = async || {
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM series_line")
            .fetch_one(&mut connection)
            .await
    };
    let series = database.add_series("Senvar", "senvar").await?;
    let mut editions = Vec::new();
    for title in ["Senvar Deluxe 1", "Senvar Deluxe 2"] {
        let work = WorkData {
            title: title.into(),
            sort_title: title.into(),
            first_published: None,
        };
        let work = database.add_work(&work).await?;
        database.add_work_to_series(work, series, None).await?;
        let edition = EditionData::new(Kind::Comic);
        editions.push(database.add_edition(work, &edition).await?);
    }
    for (edition, number) in editions.iter().zip(["1", "2"]) {
        let change = line(Some((series, number)));
        database.correct_edition(*edition, &change).await?;
    }
    assert_eq!(lines().await?, 1);

    database.correct_edition(editions[0], &line(None)).await?;
    let second = database.edition(editions[1]).await?.ok_or("no edition")?;
    assert_eq!(second.line, line(Some((series, "2"))).line.flatten());
    database.correct_edition(editions[1], &line(None)).await?;
    assert_eq!(lines().await?, 0);
    Ok(())
}

#[tokio::test]
async fn only_a_number_that_comes_back_needs_a_scan() -> Result<(), Box<dyn Error>> {
    let folder = tempfile::tempdir()?;
    let database = Database::open(&folder.path().join("bayun.db")).await?;
    let library = NewLibrary {
        name: "Comics".into(),
        root_path: "/media/comics".into(),
        default_kind: Kind::Comic,
    };
    let library = database.add_library(&library).await?;
    // Without a series, so there is no number to take away.
    let work = WorkData {
        title: "Senvar Deluxe".into(),
        sort_title: "senvar deluxe".into(),
        first_published: None,
    };
    let work = database.add_work(&work).await?;
    let edition = EditionData {
        coverage: vec![Coverage::new(CoverageUnit::Volume, 1.0, 3.0)?],
        ..EditionData::new(Kind::Comic)
    };
    let edition = database.add_edition(work, &edition).await?;
    let rendition = database.add_rendition(edition, Format::Cbz).await?;
    let file = File {
        library,
        relative_path: "Senvar Deluxe.cbz".into(),
        part_index: 0,
        size: 1,
        mtime_ns: 1,
    };
    database.add_file(rendition, &file).await?;

    let publisher = EditionChange {
        publisher: Some(Some("Tavi".into())),
        ..EditionChange::default()
    };
    let to_scan = database.correct_edition(edition, &publisher).await?;
    assert_eq!(to_scan, Some(Vec::new()));
    let nothing = EditionChange {
        coverage: Some(Vec::new()),
        ..EditionChange::default()
    };
    let to_scan = database.correct_edition(edition, &nothing).await?;
    assert_eq!(to_scan, Some(vec![library]));
    Ok(())
}
