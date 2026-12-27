// SPDX-License-Identifier: AGPL-3.0-only

//! The width and height of pages (ADR-0070).

use crate::{Database, FileId, Result};

/// Pages of a file whose dimensions weren't read yet.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UnmeasuredPages {
    /// The folder of the library.
    pub root_path: String,
    /// The path of the file in that folder.
    pub relative_path: String,
    /// Recognises the archive that the entries are about (ADR-0069).
    pub fingerprint: String,
    /// The number and the place in the archive of each page, in reading order.
    pub pages: Vec<(u32, u32)>,
}

/// The dimensions of a page: its number, width and height.
pub type PageSize = (u32, u32, u32);

impl Database {
    /// The pages without dimensions among the first `limit` ones. Nothing when the server
    /// has tried all of them or can't open the file.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn unmeasured_pages(
        &self,
        file: FileId,
        limit: u32,
    ) -> Result<Option<UnmeasuredPages>> {
        let place = sqlx::query!(
            r#"SELECT library.root_path, file.relative_path, file.fingerprint AS "fingerprint!"
               FROM file JOIN library ON library.id = file.library_id
               WHERE file.id = ? AND page_sizes_read = 0 AND file.state = 'ok'
                 AND file.missing_since IS NULL AND file.fingerprint IS NOT NULL"#,
            file,
        )
        .fetch_optional(&self.reader)
        .await?;
        let Some(place) = place else {
            return Ok(None);
        };
        let pages = sqlx::query!(
            r#"SELECT number AS "number: u32", entry AS "entry: u32" FROM page
               WHERE file_id = ? AND number < ? AND width IS NULL ORDER BY number"#,
            file,
            limit,
        )
        .fetch_all(&self.reader)
        .await?;
        Ok(Some(UnmeasuredPages {
            root_path: place.root_path,
            relative_path: place.relative_path,
            fingerprint: place.fingerprint,
            pages: pages.iter().map(|page| (page.number, page.entry)).collect(),
        }))
    }

    /// Saves the dimensions of pages. `is_all` says that the others can't be read, so
    /// nobody has to try again. Does nothing when the file has other contents now.
    ///
    /// # Errors
    ///
    /// When the database fails. Nothing is saved then.
    pub async fn save_page_sizes(
        &self,
        file: FileId,
        fingerprint: &str,
        sizes: &[PageSize],
        is_all: bool,
    ) -> Result<()> {
        let mut transaction = self.writer.begin().await?;
        let same = sqlx::query!(
            "UPDATE file SET page_sizes_read = max(page_sizes_read, ?)
             WHERE id = ? AND fingerprint = ?",
            is_all,
            file,
            fingerprint,
        )
        .execute(&mut *transaction)
        .await?;
        if same.rows_affected() == 0 {
            return Ok(());
        }
        for (number, width, height) in sizes {
            sqlx::query!(
                "UPDATE page SET width = ?, height = ? WHERE file_id = ? AND number = ?",
                width,
                height,
                file,
                number,
            )
            .execute(&mut *transaction)
            .await?;
        }
        transaction.commit().await?;
        Ok(())
    }
}
