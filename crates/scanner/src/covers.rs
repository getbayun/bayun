// SPDX-License-Identifier: AGPL-3.0-only

//! Makes thumbnails of covers in the background (ADR-0074).

use std::{
    collections::HashSet,
    error::Error,
    fs::{self, File},
    io::{self, BufReader, Write},
    path::{Path, PathBuf},
    time::Duration,
};

use bayun_formats::{
    PageError, THUMBNAIL_RULES, ThumbnailError, Thumbnails, image_size, make_thumbnails, read_page,
};
use bayun_storage::{CoverResult, WantedCover};
use tokio::{
    select,
    sync::watch::Receiver,
    task::{JoinError, spawn_blocking},
    time::sleep,
};
use tracing::{debug, info, warn};

use crate::{Scanner, scan::with_causes};

/// How many files to take from the database at once.
const BATCH: u32 = 50;
/// How many pages to measure together with the cover (ADR-0074).
const FIRST_PAGES: u32 = 4;
/// How long to wait after the database or the cache folder failed.
const BREAK: Duration = Duration::from_mins(1);

/// The size of a thumbnail.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ThumbnailSize {
    /// For lists.
    Small,
    /// For a grid.
    Large,
}

impl ThumbnailSize {
    const ALL: [Self; 2] = [Self::Small, Self::Large];

    const fn as_str(self) -> &'static str {
        match self {
            Self::Small => "small",
            Self::Large => "large",
        }
    }
}

/// What happened since the last look for covers.
#[derive(Debug, Default)]
pub(crate) struct News {
    pub(crate) is_stopped: bool,
    /// Grows when the cache folder has to be compared with the database.
    pub(crate) cache_checks: u64,
}

/// The folder with thumbnails. Everything in it can be made again.
#[derive(Debug, Clone)]
pub(crate) struct Cache(PathBuf);

impl Cache {
    pub(crate) fn new(folder: &Path) -> Self {
        Self(folder.join("covers"))
    }

    pub(crate) fn path(&self, version: &str, size: ThumbnailSize) -> PathBuf {
        // Many systems are slow with a hundred thousand files in one folder.
        let part = version.get(..2).unwrap_or_default();
        let name = format!("{version}-{}.jpg", size.as_str());
        self.0.join(part).join(name)
    }

    fn save(&self, version: &str, images: &Thumbnails) -> io::Result<()> {
        for (size, image) in [
            (ThumbnailSize::Small, &images.small),
            (ThumbnailSize::Large, &images.large),
        ] {
            let path = self.path(version, size);
            if let Some(folder) = path.parent() {
                fs::create_dir_all(folder)?;
            }
            // Nobody sees a half of it.
            let unfinished = path.with_extension("tmp");
            let mut file = File::create(&unfinished)?;
            file.write_all(image)?;
            // Otherwise it could be empty after a power cut and look finished.
            file.sync_all()?;
            fs::rename(unfinished, path)?;
        }
        Ok(())
    }

    /// Deletes thumbnails that aren't in `known` and returns those that are missing.
    fn tidy(&self, known: Vec<String>) -> io::Result<Vec<String>> {
        let expected = known.iter().flat_map(|version| {
            let paths = ThumbnailSize::ALL.map(|size| self.path(version, size));
            paths.into_iter()
        });
        let expected: HashSet<PathBuf> = expected.collect();
        let mut found = HashSet::new();
        fs::create_dir_all(&self.0)?;
        for folder in fs::read_dir(&self.0)? {
            let folder = folder?;
            if !folder.file_type()?.is_dir() {
                continue;
            }
            for file in fs::read_dir(folder.path())? {
                let path = file?.path();
                if expected.contains(&path) {
                    found.insert(path);
                } else if is_ours(&path) {
                    fs::remove_file(path)?;
                }
            }
        }
        let is_missing = |version: &String| {
            let mut sizes = ThumbnailSize::ALL.iter();
            sizes.any(|size| !found.contains(&self.path(version, *size)))
        };
        Ok(known.into_iter().filter(is_missing).collect())
    }
}

/// Whether the server made this file. The folder can be shared by mistake.
fn is_ours(path: &Path) -> bool {
    let name = path.file_stem().and_then(|name| name.to_str());
    let version = name.and_then(|name| name.rsplit_once('-'));
    version.is_some_and(|(version, size)| {
        version.len() == VERSION_LENGTH
            && version.bytes().all(|byte| byte.is_ascii_hexdigit())
            && ThumbnailSize::ALL
                .iter()
                .any(|known| known.as_str() == size)
    })
}

const VERSION_LENGTH: usize = 32;

/// The name of a thumbnail. It changes with the contents of the file and with the rules.
fn version(fingerprint: &str) -> String {
    let hash = blake3::hash(format!("{THUMBNAIL_RULES}:{fingerprint}").as_bytes());
    let mut version = hash.to_hex().to_string();
    version.truncate(VERSION_LENGTH);
    version
}

/// Why a thumbnail wasn't made, although the image may be fine.
#[derive(Debug, thiserror::Error)]
pub(crate) enum CoverError {
    #[error("the database failed")]
    Database(#[from] bayun_storage::Error),
    #[error("the cache folder can't be used")]
    Cache(#[source] io::Error),
    #[error("a task with files crashed")]
    Task(#[from] JoinError),
}

/// Why there is nothing to make a thumbnail from.
enum ReadError {
    /// The next scan or a mounted disk can change it.
    ForNow(PageError),
    Forever(PageError),
}

impl Scanner {
    /// Makes missing thumbnails now and whenever `news` changes. Runs until it is stopped.
    pub(crate) async fn keep_covers(&self, cache: Cache, mut news: Receiver<News>) {
        let mut checked = None;
        loop {
            let result = self.make_covers(&cache, &mut news, &mut checked).await;
            if news.borrow().is_stopped {
                return;
            }
            match result {
                // More could happen before the list ended.
                Ok(()) => {
                    if news.changed().await.is_err() {
                        return;
                    }
                }
                Err(error) => {
                    warn!(
                        error = with_causes(&error),
                        "making thumbnails failed, it will be repeated"
                    );
                    select! {
                        () = sleep(BREAK) => {}
                        _ = news.wait_for(|news| news.is_stopped) => {}
                    }
                }
            }
        }
    }

    /// Goes through all files without a thumbnail, the newest first. Starts again when a
    /// scan has ended, because it could find newer ones.
    async fn make_covers(
        &self,
        cache: &Cache,
        news: &mut Receiver<News>,
        checked: &mut Option<u64>,
    ) -> Result<(), CoverError> {
        let mut after = None;
        let mut made = 0;
        loop {
            let checks = {
                let news = news.borrow_and_update();
                if news.is_stopped {
                    return Ok(());
                }
                Some(news.cache_checks)
            };
            if *checked != checks {
                self.tidy_covers(cache).await?;
                *checked = checks;
            }
            let wanted = self
                .database
                .wanted_covers(THUMBNAIL_RULES, after, BATCH)
                .await?;
            if wanted.is_empty() {
                if made > 0 {
                    info!(made, "made thumbnails");
                }
                return Ok(());
            }
            for cover in wanted {
                after = Some(cover.file);
                made += usize::from(self.make_cover(cache, cover, news).await?);
                if news.has_changed().unwrap_or(true) {
                    after = None;
                    break;
                }
            }
        }
    }

    async fn tidy_covers(&self, cache: &Cache) -> Result<(), CoverError> {
        let known = self.database.cover_versions().await?;
        let cache = cache.clone();
        let missing = spawn_blocking(move || cache.tidy(known)).await?;
        let missing = missing.map_err(CoverError::Cache)?;
        self.database.forget_cover_versions(&missing).await?;
        Ok(())
    }

    /// Makes one thumbnail and returns whether it worked.
    async fn make_cover(
        &self,
        cache: &Cache,
        cover: WantedCover,
        news: &Receiver<News>,
    ) -> Result<bool, CoverError> {
        // A waiting scan goes first, because turns are given in the order of asking.
        let _turn = self.one_at_a_time.lock().await;
        let (file, fingerprint) = (cover.file, cover.fingerprint.clone());
        let path = Path::new(&cover.root_path).join(&cover.relative_path);

        let result = match spawn_blocking(move || read(&cover)).await? {
            Err(ReadError::ForNow(error)) => {
                debug!(path = %path.display(), error = with_causes(&error), "no cover for now");
                return Ok(false);
            }
            Err(ReadError::Forever(error)) => {
                let problem = match error {
                    PageError::TooLarge => "cover_too_large",
                    _ => "cover_damaged",
                };
                failed(problem, &error)
            }
            Ok((image, front_is_left)) => {
                let is_same = self
                    .database
                    .start_cover(file, &fingerprint, THUMBNAIL_RULES)
                    .await?;
                if !is_same {
                    return Ok(false);
                }
                match spawn_blocking(move || make_thumbnails(&image, front_is_left)).await {
                    Ok(Ok(images)) => {
                        let version = version(&fingerprint);
                        match self.save_cover(cache, &version, images).await {
                            Ok(bytes) => CoverResult::Made { version, bytes },
                            Err(error) => {
                                // The image is fine.
                                self.database.forget_cover(file).await?;
                                return Err(error);
                            }
                        }
                    }
                    Ok(Err(error)) => {
                        let problem = match error {
                            ThumbnailError::Unsupported => "cover_unsupported",
                            ThumbnailError::TooLarge => "cover_too_large",
                            _ => "cover_damaged",
                        };
                        failed(problem, &error)
                    }
                    // The decoder has a bug, but it didn't stop the server.
                    Err(error) => failed("cover_damaged", &error),
                }
            }
        };
        if let CoverResult::Failed { problem, .. } = &result {
            warn!(path = %path.display(), problem, "a cover has no thumbnail");
        }
        let is_made = matches!(result, CoverResult::Made { .. });
        self.database
            .finish_cover(file, &fingerprint, THUMBNAIL_RULES, result)
            .await?;
        // The disk works on this file anyway.
        self.measure_pages(file, Some(FIRST_PAGES), news.clone())
            .await?;
        Ok(is_made)
    }

    async fn save_cover(
        &self,
        cache: &Cache,
        version: &str,
        images: Thumbnails,
    ) -> Result<i64, CoverError> {
        let bytes = i64::try_from(images.small.len() + images.large.len()).unwrap_or(i64::MAX);
        let (cache, version) = (cache.clone(), version.to_owned());
        let saved = spawn_blocking(move || cache.save(&version, &images)).await?;
        saved.map_err(CoverError::Cache)?;
        Ok(bytes)
    }
}

fn failed(problem: &'static str, error: &(dyn Error + 'static)) -> CoverResult {
    CoverResult::Failed {
        problem,
        detail: Some(with_causes(error)),
    }
}

/// Reads the image of the cover and tells whether the front is its left half: when it is
/// wide, the next page isn't and the comic is read from right to left.
fn read(cover: &WantedCover) -> Result<(Vec<u8>, bool), ReadError> {
    let path = Path::new(&cover.root_path).join(&cover.relative_path);
    let page = |entry| {
        let file = File::open(&path).map_err(PageError::Io)?;
        read_page(BufReader::new(file), &cover.fingerprint, entry)
    };
    let image = page(cover.entry).map_err(|error| match error {
        PageError::Io(_) | PageError::Changed => ReadError::ForNow(error),
        error => ReadError::Forever(error),
    })?;
    let is_wide = |image: &[u8]| image_size(image).map(|(width, height)| width > height);
    let front_is_left = cover.right_to_left
        && is_wide(&image) == Some(true)
        && cover
            .next_entry
            .is_some_and(|next| page(next).is_ok_and(|next| is_wide(&next) == Some(false)));
    Ok((image, front_is_left))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tidying_deletes_only_unused_thumbnails() -> io::Result<()> {
        let folder = tempfile::tempdir()?;
        let cache = Cache::new(folder.path());
        let images = Thumbnails {
            small: b"small".into(),
            large: b"large".into(),
        };
        let [used, unused, half] = ["a", "b", "c"].map(version);
        for version in [&used, &unused, &half] {
            cache.save(version, &images)?;
        }
        fs::remove_file(cache.path(&half, ThumbnailSize::Large))?;
        let foreign = cache.path(&used, ThumbnailSize::Small);
        let foreign = foreign.with_file_name("holiday-small.jpg");
        fs::write(&foreign, "not ours")?;

        let gone = version("d");
        let known = vec![used.clone(), half.clone(), gone.clone()];
        assert_eq!(cache.tidy(known)?, [half, gone]);

        assert_eq!(fs::read(cache.path(&used, ThumbnailSize::Large))?, b"large");
        assert!(!cache.path(&unused, ThumbnailSize::Small).exists());
        assert!(foreign.exists());
        Ok(())
    }
}
