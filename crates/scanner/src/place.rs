// SPDX-License-Identifier: AGPL-3.0-only

//! Turns folders into series after the files are saved (ADR-0065). Only the
//! database is read here.

use std::collections::{BTreeMap, HashMap, HashSet};

use bayun_domain::{ComicFile, ComicInFolder, CoverageUnit, FolderSeries, read_folder, sort_key};
use bayun_storage::{
    CataloguedFile, ComicPlace, Database, LibraryId, Publication, Result, SeriesId, SeriesPlace,
    UnixMillis,
};

use crate::{
    Problem,
    walk::{file_name, is_inside},
};

/// The files that can form one series.
struct Group<'a> {
    files: Vec<&'a CataloguedFile>,
    read: FolderSeries,
}

/// A folder and, in the library's root folder, the series that its files state.
type Groups<'a> = BTreeMap<(&'a str, &'a str), Group<'a>>;

/// Gives every comic of a library its series, number, title and revision. Names
/// that need attention are reported only in the scanned folder.
///
/// shortcut: every scan goes through the whole library, which also repairs what an
/// interrupted scan left. Limit it to changed folders when large libraries need it.
pub(crate) async fn place_comics(
    database: &Database,
    library: LibraryId,
    scanned: &str,
    now: UnixMillis,
    problems: &mut Vec<(String, Problem)>,
) -> Result<()> {
    let mut files = database.catalogued_files(library).await?;
    // A file may leave one comic and join another, so separating goes first.
    if separate_files(database, &group(&files)).await? {
        files = database.catalogued_files(library).await?;
    }
    if join_revisions(database, &group(&files), now).await? {
        files = database.catalogued_files(library).await?;
    }
    let known = database.series_folders(library).await?;
    let known: HashMap<_, _> = known
        .iter()
        .map(|known| ((&*known.folder, &*known.label), known))
        .collect();
    for ((folder, label), group) in group(&files) {
        let title = &group.read.title;
        let series = if let Some(known) = known.get(&(folder, label)) {
            if known.title != *title {
                let sort_title = sort_key(title);
                database
                    .set_series_title(known.series, title, &sort_title)
                    .await?;
            }
            Some(known.series)
        } else if folder.is_empty() && label.is_empty() {
            None
        } else {
            Some(new_series(database, library, (folder, label), &group).await?)
        };
        let same_number = place_group(database, series, &group).await?;
        if is_inside(folder, scanned) {
            problems.extend(same_number);
            problems.extend(replaced(&group));
            let shown = shown(&group).filter(|(_, comic)| comic.lacks_marker);
            problems.extend(
                shown.map(|(file, _)| (file.relative_path.clone(), Problem::NoChapterMarker)),
            );
        }
    }
    Ok(())
}

/// Groups the files by folder. Folders whose files are all gone are left out, so
/// they stay as they were.
fn group(files: &[CataloguedFile]) -> Groups<'_> {
    let mut groups: BTreeMap<_, Vec<_>> = BTreeMap::new();
    for file in files {
        let folder = file.relative_path.rsplit_once('/');
        let folder = folder.map_or("", |(folder, _)| folder);
        let label = match &file.metadata.series {
            Some(series) if folder.is_empty() => series,
            _ => "",
        };
        groups.entry((folder, label)).or_default().push(file);
    }
    groups.retain(|_, files| files.iter().any(|file| !file.is_missing));
    groups
        .into_iter()
        .map(|((folder, label), files)| {
            let name = if label.is_empty() {
                file_name(folder)
            } else {
                label
            };
            let comics: Vec<_> = files.iter().map(|file| comic_file(file)).collect();
            let read = read_folder(name, &comics);
            ((folder, label), Group { files, read })
        })
        .collect()
}

fn comic_file(file: &CataloguedFile) -> ComicFile {
    ComicFile {
        name: stem(file).to_owned(),
        series: file.metadata.series.clone(),
        number: file.metadata.number.clone(),
        volume: file.metadata.volume,
        is_missing: file.is_missing,
    }
}

fn stem(file: &CataloguedFile) -> &str {
    let name = file_name(&file.relative_path);
    name.rsplit_once('.').map_or(name, |(stem, _)| stem)
}

/// Separates files that no longer are revisions of the file that replaced them,
/// for example because one of them is in another folder now. Returns whether
/// there were any.
async fn separate_files(database: &Database, groups: &Groups<'_>) -> Result<bool> {
    let mut has_changed = false;
    for group in groups.values() {
        let comics = &group.read.comics;
        let newest: HashSet<usize> = comics
            .iter()
            .filter_map(|comic| comic.replaced_by)
            .collect();
        for (index, (file, comic)) in group.files.iter().zip(comics).enumerate() {
            let Some(newer) = file.replaced_by else {
                continue;
            };
            let is_revision = comic.replaced_by.is_some() || newest.contains(&index);
            let is_here = group.files.iter().any(|other| other.id == newer);
            // A missing file stays what it was, until it comes back or joins others.
            if (!file.is_missing || is_revision) && !(is_revision && is_here) {
                database.separate_file(file.id, stem(file)).await?;
                has_changed = true;
            }
        }
    }
    Ok(has_changed)
}

/// Joins revisions of one comic. Returns whether there were any new ones.
async fn join_revisions(database: &Database, groups: &Groups<'_>, now: UnixMillis) -> Result<bool> {
    let mut has_changed = false;
    for group in groups.values() {
        for (older, comic) in group.files.iter().zip(&group.read.comics) {
            let Some(newer) = comic.replaced_by.map(|index| group.files[index]) else {
                continue;
            };
            let is_new = older.rendition != newer.rendition;
            if !is_new && older.replaced_by == Some(newer.id) {
                continue;
            }
            database.replace_file(older.id, newer.id, now).await?;
            has_changed = true;
        }
    }
    Ok(has_changed)
}

/// The series for a folder that isn't known yet.
async fn new_series(
    database: &Database,
    library: LibraryId,
    (folder, label): (&str, &str),
    group: &Group<'_>,
) -> Result<SeriesId> {
    let title = &group.read.title;
    let sort_title = sort_key(title);
    if !folder.is_empty() {
        let mut tried = HashSet::new();
        for place in group
            .files
            .iter()
            .filter_map(|file| file.place.series.as_ref())
        {
            if tried.insert(place.series.0)
                && database
                    .take_over_series(place.series, library, folder)
                    .await?
            {
                database
                    .set_series_title(place.series, title, &sort_title)
                    .await?;
                return Ok(place.series);
            }
        }
    }
    database
        .add_series_folder(library, folder, label, title, &sort_title)
        .await
}

/// The files that aren't missing and have no newer revision.
fn shown<'a>(
    group: &'a Group<'_>,
) -> impl Iterator<Item = (&'a CataloguedFile, &'a ComicInFolder)> {
    let files = group.files.iter().copied().zip(&group.read.comics);
    files.filter(|(file, comic)| !file.is_missing && comic.replaced_by.is_none())
}

/// Older revisions that are still on the disk next to the newer one.
fn replaced(group: &Group<'_>) -> impl Iterator<Item = (String, Problem)> {
    let files = group.files.iter().zip(&group.read.comics);
    files.filter_map(|(older, comic)| {
        let newer = group.files[comic.replaced_by?];
        let by = newer.relative_path.clone();
        (!older.is_missing && !newer.is_missing)
            .then(|| (older.relative_path.clone(), Problem::Replaced { by }))
    })
}

/// Saves the places that changed and returns comics with the same number as another.
async fn place_group(
    database: &Database,
    series: Option<SeriesId>,
    group: &Group<'_>,
) -> Result<Vec<(String, Problem)>> {
    let mut same_number = Vec::new();
    let mut numbers = HashMap::new();
    for (file, comic) in shown(group) {
        let place = place(file, series, comic);
        if place != file.place {
            database
                .place_comic(file.work, file.edition, &place)
                .await?;
        }
        let number = place
            .series
            .as_ref()
            .and_then(|place| place.number.as_ref());
        if let Some(number) = number {
            let key = number
                .sort
                .map_or_else(|| number.text.clone(), |sort| sort.to_string());
            // An unknown unit is most likely a chapter.
            let key = (comic.unit == Some(CoverageUnit::Volume), key);
            if let Some(other) = numbers.insert(key, &file.relative_path) {
                let other = other.clone();
                same_number.push((file.relative_path.clone(), Problem::SameNumber { other }));
            }
        }
    }
    Ok(same_number)
}

fn place(file: &CataloguedFile, series: Option<SeriesId>, comic: &ComicInFolder) -> ComicPlace {
    let metadata = &file.metadata;
    let title = metadata.title.as_deref().unwrap_or_else(|| stem(file));
    let current = &file.place.publication;
    let unless_locked = |field: &str, current: &Option<String>, new: &Option<String>| {
        let is_locked = file.locked_fields.iter().any(|locked| locked == field);
        if is_locked { current } else { new }.clone()
    };
    let published = metadata.published.clone().or_else(|| comic.year.clone());
    ComicPlace {
        title: title.to_owned(),
        sort_title: sort_key(title),
        publication: Publication {
            language: unless_locked("language", &current.language, &metadata.language),
            publisher: unless_locked("publisher", &current.publisher, &metadata.publisher),
            published: unless_locked("published", &current.published, &published),
        },
        series: series.map(|series| SeriesPlace {
            series,
            number: comic.number.clone().filter(|_| !file.is_collected),
            unit: comic.unit.filter(|_| !file.is_collected),
            sort_name: sort_key(stem(file)),
        }),
    }
}
