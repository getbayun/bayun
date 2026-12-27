// SPDX-License-Identifier: AGPL-3.0-only

//! What is known about thumbnails of covers (ADR-0074). The images are in the cache folder.

use sqlx::{QueryBuilder, Sqlite};

use crate::{Database, FileId, ProfileId, RenditionId, Result};

/// A file that needs a thumbnail.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WantedCover {
    /// The file.
    pub file: FileId,
    /// The folder of its library.
    pub root_path: String,
    /// Its path in that folder.
    pub relative_path: String,
    /// Recognises its contents (ADR-0069).
    pub fingerprint: String,
    /// Whether it is read from right to left.
    pub right_to_left: bool,
    /// The place of the first page in the archive.
    pub entry: u32,
    /// The place of the second page.
    pub next_entry: Option<u32>,
}

/// How making a thumbnail ended.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CoverResult {
    /// It is in the cache folder.
    Made {
        /// Its name.
        version: String,
        /// How much both sizes take.
        bytes: i64,
    },
    /// It can't be made from these contents.
    Failed {
        /// The short name of what is wrong.
        problem: &'static str,
        /// More about it, for people.
        detail: Option<String>,
    },
}

/// Which thumbnail a client can ask for.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CoverAddress {
    /// The rendition that it belongs to.
    pub rendition: RenditionId,
    /// The version, which is different for every image.
    pub version: String,
}

impl CoverAddress {
    pub(crate) fn new(rendition: Option<RenditionId>, version: Option<String>) -> Option<Self> {
        let (rendition, version) = rendition.zip(version)?;
        Some(Self { rendition, version })
    }
}

impl Database {
    /// At most `limit` files without a thumbnail made with these rules, the newest first,
    /// starting after the one in `after`.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn wanted_covers(
        &self,
        rules: u32,
        after: Option<FileId>,
        limit: u32,
    ) -> Result<Vec<WantedCover>> {
        let covers = sqlx::query_as!(
            WantedCover,
            r#"SELECT file.id AS "file: FileId", library.root_path, file.relative_path,
                      file.fingerprint AS "fingerprint!",
                      file.right_to_left AS "right_to_left: bool",
                      first.entry AS "entry: u32", second.entry AS "next_entry?: u32"
               FROM file
               JOIN library ON library.id = file.library_id
               JOIN page AS first ON first.file_id = file.id AND first.number = 0
               LEFT JOIN page AS second ON second.file_id = file.id AND second.number = 1
               WHERE (?1 IS NULL OR file.id < ?1)
                 AND file.missing_since IS NULL AND file.state = 'ok'
                 AND file.fingerprint IS NOT NULL
                 AND NOT EXISTS (
                     SELECT 1 FROM cover
                     WHERE cover.file_id = file.id AND cover.fingerprint = file.fingerprint
                       AND cover.rules = ?2
                       AND (cover.version IS NOT NULL OR cover.problem IS NOT NULL))
               ORDER BY file.id DESC LIMIT ?3"#,
            after,
            rules,
            limit,
        )
        .fetch_all(&self.reader)
        .await?;
        Ok(covers)
    }

    /// Notes that the image of a file is about to be unpacked. When that was noted before
    /// and never ended, the image stops the server, so this time is the last one. Returns
    /// whether the file still has these contents.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn start_cover(&self, file: FileId, fingerprint: &str, rules: u32) -> Result<bool> {
        let result = sqlx::query!(
            "INSERT INTO cover (file_id, fingerprint, rules)
             SELECT id, fingerprint, ?3 FROM file WHERE id = ?1 AND fingerprint = ?2
             ON CONFLICT (file_id) DO UPDATE SET
                 problem = CASE WHEN version IS NULL AND fingerprint = excluded.fingerprint
                                     AND rules = excluded.rules THEN 'cover_crashed' END,
                 problem_detail = NULL, version = NULL, bytes = 0,
                 fingerprint = excluded.fingerprint, rules = excluded.rules",
            file,
            fingerprint,
            rules,
        )
        .execute(&self.writer)
        .await?;
        Ok(result.rows_affected() > 0)
    }

    /// Saves how making a thumbnail ended. Does nothing when the file has other contents
    /// now.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn finish_cover(
        &self,
        file: FileId,
        fingerprint: &str,
        rules: u32,
        result: CoverResult,
    ) -> Result<()> {
        let (version, bytes, problem, detail) = match result {
            CoverResult::Made { version, bytes } => (Some(version), bytes, None, None),
            CoverResult::Failed { problem, detail } => (None, 0, Some(problem), detail),
        };
        sqlx::query!(
            "INSERT OR REPLACE INTO cover
                 (file_id, fingerprint, rules, version, bytes, problem, problem_detail)
             SELECT id, fingerprint, ?3, ?4, ?5, ?6, ?7 FROM file
             WHERE id = ?1 AND fingerprint = ?2",
            file,
            fingerprint,
            rules,
            version,
            bytes,
            problem,
            detail,
        )
        .execute(&self.writer)
        .await?;
        Ok(())
    }

    /// Forgets that a thumbnail was started, so that it can be made later.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn forget_cover(&self, file: FileId) -> Result<()> {
        sqlx::query!("DELETE FROM cover WHERE file_id = ?", file)
            .execute(&self.writer)
            .await?;
        Ok(())
    }

    /// Forgets thumbnails that aren't in the cache folder any more.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn forget_cover_versions(&self, versions: &[String]) -> Result<()> {
        // SQLite limits the number of values in one statement.
        for part in versions.chunks(1000) {
            let mut query = QueryBuilder::<Sqlite>::new("DELETE FROM cover WHERE version IN (");
            let mut list = query.separated(", ");
            for version in part {
                list.push_bind(version);
            }
            query.push(")");
            query.build().execute(&self.writer).await?;
        }
        Ok(())
    }

    /// The names of all thumbnails that should be in the cache folder.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn cover_versions(&self) -> Result<Vec<String>> {
        let versions = sqlx::query_scalar!(
            r#"SELECT DISTINCT version AS "version!" FROM cover WHERE version IS NOT NULL"#
        )
        .fetch_all(&self.reader)
        .await?;
        Ok(versions)
    }

    /// How many bytes all thumbnails take.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn cover_bytes(&self) -> Result<i64> {
        // Files with the same contents share a thumbnail.
        let bytes = sqlx::query_scalar!(
            r#"SELECT COALESCE(SUM(bytes), 0) AS "bytes!: i64" FROM (
                   SELECT max(bytes) AS bytes FROM cover
                   WHERE version IS NOT NULL GROUP BY version)"#
        )
        .fetch_one(&self.reader)
        .await?;
        Ok(bytes)
    }

    /// Whether a rendition has this version of a thumbnail and the profile can read the
    /// file that it was made from.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn is_cover_visible_to(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
        version: &str,
    ) -> Result<bool> {
        let is_visible = sqlx::query_scalar!(
            r#"SELECT EXISTS (
                   SELECT 1 FROM file
                   JOIN cover ON cover.file_id = file.id AND cover.fingerprint = file.fingerprint
                   WHERE file.rendition_id = ?2 AND cover.version = ?3
                     AND file.missing_since IS NULL
                     AND +file.library_id IN (
                         SELECT library_id FROM visible_library WHERE profile_id = ?1)
               ) AS "is_visible!: bool""#,
            profile,
            rendition,
            version,
        )
        .fetch_one(&self.reader)
        .await?;
        Ok(is_visible)
    }
}
