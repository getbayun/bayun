// SPDX-License-Identifier: AGPL-3.0-only

use crate::{Database, LibraryId, Result, WorkId};

/// Files with the same contents (ADR-0069).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Duplicates {
    /// The size of each file in bytes.
    pub size: i64,
    /// Recognises the contents.
    pub fingerprint: String,
    /// All of them, by library and path.
    pub files: Vec<DuplicateFile>,
}

/// One of the files with the same contents.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DuplicateFile {
    /// The library.
    pub library: LibraryId,
    /// The path inside the library.
    pub relative_path: String,
    /// The work it is shown as.
    pub work: WorkId,
}

impl Database {
    /// At most `limit` groups of identical files, the largest files first, starting after
    /// the size and fingerprint in `after`. With a library, only groups with a file in it,
    /// but also with their files from other libraries.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn duplicates(
        &self,
        library: Option<LibraryId>,
        after: Option<(i64, &str)>,
        limit: u32,
    ) -> Result<Vec<Duplicates>> {
        let (after_size, after_fingerprint) = after.unwrap_or((i64::MAX, ""));
        let rows = sqlx::query!(
            r#"WITH listed AS (
                   SELECT fingerprint, size FROM file
                   WHERE missing_since IS NULL AND fingerprint IS NOT NULL
                     AND (size < ?1 OR (size = ?1 AND fingerprint > ?2))
                   GROUP BY fingerprint, size
                   HAVING count(*) > 1 AND (?3 IS NULL OR max(library_id = ?3))
                   ORDER BY size DESC, fingerprint LIMIT ?4)
               SELECT listed.size AS "size!", listed.fingerprint AS "fingerprint!",
                      file.library_id AS "library: LibraryId", file.relative_path,
                      edition.work_id AS "work: WorkId"
               FROM listed
               JOIN file ON file.fingerprint = listed.fingerprint AND file.size = listed.size
                        AND file.missing_since IS NULL
               JOIN rendition ON rendition.id = file.rendition_id
               JOIN edition ON edition.id = rendition.edition_id
               ORDER BY listed.size DESC, listed.fingerprint, file.library_id,
                        file.relative_path"#,
            after_size,
            after_fingerprint,
            library,
            limit,
        )
        .fetch_all(&self.reader)
        .await?;
        let mut groups: Vec<Duplicates> = Vec::new();
        for row in rows {
            let file = DuplicateFile {
                library: row.library,
                relative_path: row.relative_path,
                work: row.work,
            };
            match groups.last_mut() {
                Some(group) if group.fingerprint == row.fingerprint && group.size == row.size => {
                    group.files.push(file);
                }
                _ => groups.push(Duplicates {
                    size: row.size,
                    fingerprint: row.fingerprint,
                    files: vec![file],
                }),
            }
        }
        Ok(groups)
    }
}
