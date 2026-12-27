// SPDX-License-Identifier: AGPL-3.0-only

//! Reads the dimensions of pages (ADR-0070).

use std::{fs::File, io::BufReader, path::Path};

use bayun_formats::{PageError, page_sizes};
use bayun_storage::FileId;
use tokio::{sync::watch::Receiver, task::spawn_blocking};
use tracing::debug;

use crate::{
    Scanner,
    covers::{CoverError, News},
    scan::with_causes,
};

impl Scanner {
    /// Reads the dimensions of the first `limit` pages, or all without it. The caller
    /// holds `one_at_a_time`. A file that can't be read now is left for the next time.
    pub(crate) async fn measure_pages(
        &self,
        file: FileId,
        limit: Option<u32>,
        news: Receiver<News>,
    ) -> Result<(), CoverError> {
        let wanted = self
            .database
            .unmeasured_pages(file, limit.unwrap_or(u32::MAX));
        let Some(wanted) = wanted.await? else {
            return Ok(());
        };
        let path = Path::new(&wanted.root_path).join(&wanted.relative_path);
        let (numbers, entries): (Vec<u32>, Vec<u32>) = wanted.pages.into_iter().unzip();
        let (archive, fingerprint) = (path.clone(), wanted.fingerprint.clone());
        let sizes = spawn_blocking(move || {
            if entries.is_empty() {
                return Ok(Vec::new());
            }
            let archive = BufReader::new(File::open(archive).map_err(PageError::Io)?);
            page_sizes(archive, &fingerprint, &entries, || news.borrow().is_stopped)
        });
        let sizes = match sizes.await? {
            Ok(sizes) => sizes,
            Err(error) => {
                debug!(path = %path.display(), error = with_causes(&error), "no dimensions of pages for now");
                return Ok(());
            }
        };
        // It is shorter when the server stops.
        let is_all = limit.is_none() && sizes.len() == numbers.len();
        let known = numbers.into_iter().zip(sizes);
        let known: Vec<_> = known
            .filter_map(|(number, size)| size.map(|(width, height)| (number, width, height)))
            .collect();
        self.database
            .save_page_sizes(file, &wanted.fingerprint, &known, is_all)
            .await?;
        Ok(())
    }
}
