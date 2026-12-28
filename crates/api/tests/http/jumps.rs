// SPDX-License-Identifier: AGPL-3.0-only

//! Places in long lists to start from (ADR-0089), over HTTP.

use serde_json::{Value, json};

use crate::{
    catalogue::{Reader, encoded, with_comics},
    server::{TestResult, kind},
};

/// The items that every place leads to, read with its cursor and its count.
async fn behind(
    reader: &Reader,
    places: &str,
    count: &str,
    list: &str,
    field: &str,
) -> TestResult<Vec<Vec<Value>>> {
    let answer = reader.get(places).await?;
    assert_eq!(answer.status, 200, "{places}: {}", answer.body);
    assert_eq!(answer.body["next_cursor"], Value::Null);
    let mut found = Vec::new();
    for place in answer.body["items"].as_array().ok_or("no items")? {
        let cursor = encoded(place["cursor"].as_str().ok_or("no cursor")?);
        let uri = format!("{list}cursor={cursor}&limit={}", place[count]);
        found.push(reader.list(&uri, field).await?);
    }
    Ok(found)
}

#[tokio::test]
async fn letters_lead_to_their_series() -> TestResult {
    let comics = &[
        "100 Lanterns/100 Lanterns 1.cbz",
        "!!!/!!! 1.cbz",
        "Lama/Lama 1.cbz",
        "Łąka/Łąka 1.cbz",
        "Mira/Mira 1.cbz",
        "Z/Z 1.cbz",
        "Zebra/Zebra 1.cbz",
        "灯港/灯港 1.cbz",
    ];
    let hidden = &["Alone/Alone 1.cbz"];
    let (reader, [visible, other]) = with_comics([("Comics", comics), ("Hidden", hidden)]).await?;

    let letters = reader.list("series/letters", "letter").await?;
    assert_eq!(letters, ["#", "L", "M", "Z", "…"]);
    let titles = behind(
        &reader,
        "series/letters",
        "series_count",
        "series?",
        "title",
    )
    .await?;
    let expected = json!([
        ["!!!", "100 Lanterns"],
        ["Łąka", "Lama"],
        ["Mira"],
        ["Z", "Zebra"],
        ["灯港"],
    ]);
    assert_eq!(json!(titles), expected);
    assert_eq!(titles.concat(), reader.list("series", "title").await?);

    for (query, expected) in [
        ("q=la", vec!["#", "L"]),
        ("q=nothing", vec![]),
        (
            &format!("library_id={visible}"),
            vec!["#", "L", "M", "Z", "…"],
        ),
        (&format!("library_id={other}"), vec![]),
    ] {
        let uri = format!("series/letters?{query}");
        assert_eq!(reader.list(&uri, "letter").await?, expected, "{query}");
    }
    let wrong = reader.get("series/letters?limit=5").await?;
    assert_eq!(kind(&wrong), (400, "invalid-request"));
    Ok(())
}

#[tokio::test]
async fn ranges_lead_to_their_works() -> TestResult {
    let mut comics: Vec<_> = (1..=12)
        .map(|n| format!("Senvar/Senvar v{n:02}.cbz"))
        .collect();
    comics.extend(["c012", "c013", "014", "c212.5"].map(|n| format!("Senvar/Senvar {n}.cbz")));
    comics.push("Senvar/Extra.cbz".into());
    comics.push("Mira/Mira 7.cbz".into());
    let comics: Vec<_> = comics.iter().map(String::as_str).collect();
    let (reader, [visible, other]) =
        with_comics([("Comics", &comics), ("Hidden", &["Alone/Alone 1.cbz"])]).await?;
    let ids = reader.list("series", "id").await?;
    let [mira, senvar] = [&ids[0], &ids[1]].map(|id| id.as_str().unwrap_or_default());

    let uri = format!("series/{senvar}/ranges");
    let ranges = reader.get(&uri).await?.body["items"].clone();
    let ranges: Vec<_> = ranges.as_array().ok_or("no items")?.iter().collect();
    let fields = ["number_unit", "first_number", "last_number", "work_count"];
    let ranges: Vec<_> = ranges
        .iter()
        .map(|range| fields.map(|name| &range[name]))
        .collect();
    let expected = json!([
        ["volume", "1", "10", 10],
        ["volume", "11", "12", 2],
        ["chapter", "12", "14", 3],
        ["chapter", "212.5", "212.5", 1],
        [null, null, null, 1],
    ]);
    assert_eq!(json!(ranges), expected);

    let works = format!("works?series_id={senvar}");
    let found = behind(&reader, &uri, "work_count", &format!("{works}&"), "id").await?;
    assert_eq!(found.concat(), reader.list(&works, "id").await?);

    let unmarked = format!("series/{mira}/ranges");
    assert_eq!(reader.list(&unmarked, "number_unit").await?, [Value::Null]);
    let visible = format!("{uri}?library_id={visible}");
    assert_eq!(reader.list(&visible, "work_count").await?.len(), 5);
    for hidden in [
        format!("{uri}?library_id={other}"),
        "series/999/ranges".into(),
    ] {
        let answer = reader.get(&hidden).await?;
        assert_eq!(kind(&answer), (404, "not-found"), "{hidden}");
    }
    Ok(())
}
