// SPDX-License-Identifier: AGPL-3.0-only

use std::collections::HashMap;

use crate::{Database, LibraryId, Result};

/// A file or folder that needs attention (ADR-0073).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileProblem {
    /// The path inside the library. Empty for its root folder.
    pub relative_path: String,
    /// The short name of what is wrong.
    pub problem: String,
    /// More about it, for people.
    pub detail: Option<String>,
}

impl Database {
    /// Replaces what earlier scans of a folder found there and returns whether any
    /// problem is new. What was wrong in the contents of a file stays with the file.
    ///
    /// # Errors
    ///
    /// When the database fails. Nothing is saved then.
    pub async fn save_scan_problems(
        &self,
        library: LibraryId,
        folder: &str,
        problems: &[FileProblem],
    ) -> Result<bool> {
        let mut transaction = self.writer.begin().await?;
        let old = sqlx::query_as!(
            FileProblem,
            "SELECT relative_path, problem, detail FROM scan_problem
             WHERE library_id = ?1
               AND (?2 = '' OR relative_path = ?2
                    OR substr(relative_path, 1, length(?2) + 1) = ?2 || '/')",
            library,
            folder,
        )
        .fetch_all(&mut *transaction)
        .await?;
        let mut old: HashMap<_, _> = old
            .into_iter()
            .map(|old| ((old.relative_path, old.problem), old.detail))
            .collect();
        let mut has_new = false;
        for new in problems {
            let key = (new.relative_path.clone(), new.problem.clone());
            let known = old.remove(&key);
            if known.as_ref() == Some(&new.detail) {
                continue;
            }
            has_new |= known.is_none();
            sqlx::query!(
                "INSERT OR REPLACE INTO scan_problem (library_id, relative_path, problem, detail)
                 VALUES (?, ?, ?, ?)",
                library,
                new.relative_path,
                new.problem,
                new.detail,
            )
            .execute(&mut *transaction)
            .await?;
        }
        for (path, problem) in old.into_keys() {
            sqlx::query!(
                "DELETE FROM scan_problem
                 WHERE library_id = ? AND relative_path = ? AND problem = ?",
                library,
                path,
                problem,
            )
            .execute(&mut *transaction)
            .await?;
        }
        transaction.commit().await?;
        Ok(has_new)
    }

    /// At most `limit` problems of a library by path, starting after the path and
    /// problem in `after`. Missing files are left out.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn file_problems(
        &self,
        library: LibraryId,
        after: Option<(&str, &str)>,
        limit: u32,
    ) -> Result<Vec<FileProblem>> {
        let (path, problem) = after.unwrap_or_default();
        let problems = sqlx::query_as!(
            FileProblem,
            r#"SELECT relative_path AS "relative_path!", problem AS "problem!", detail
               FROM (SELECT relative_path, problem, detail FROM scan_problem
                     WHERE library_id = ?1
                     UNION ALL
                     SELECT relative_path, problem, problem_detail FROM file
                     WHERE library_id = ?1 AND problem IS NOT NULL AND missing_since IS NULL
                     UNION ALL
                     SELECT relative_path, cover.problem, cover.problem_detail FROM file
                     JOIN cover ON cover.file_id = file.id AND cover.fingerprint = file.fingerprint
                     WHERE library_id = ?1 AND cover.problem IS NOT NULL AND missing_since IS NULL)
               WHERE (relative_path, problem) > (?2, ?3)
               ORDER BY relative_path, problem LIMIT ?4"#,
            library,
            path,
            problem,
            limit,
        )
        .fetch_all(&self.reader)
        .await?;
        Ok(problems)
    }

    /// The number of files and folders that need attention in a folder of a library.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn count_file_problems(&self, library: LibraryId, folder: &str) -> Result<i64> {
        let count = sqlx::query_scalar!(
            r#"SELECT COUNT(*) AS "count!: i64"
               FROM (SELECT relative_path FROM scan_problem WHERE library_id = ?1
                     UNION
                     SELECT relative_path FROM file
                     WHERE library_id = ?1 AND problem IS NOT NULL AND missing_since IS NULL
                     UNION
                     SELECT relative_path FROM file
                     JOIN cover ON cover.file_id = file.id AND cover.fingerprint = file.fingerprint
                     WHERE library_id = ?1 AND cover.problem IS NOT NULL AND missing_since IS NULL)
               WHERE ?2 = '' OR relative_path = ?2
                     OR substr(relative_path, 1, length(?2) + 1) = ?2 || '/'"#,
            library,
            folder,
        )
        .fetch_one(&self.reader)
        .await?;
        Ok(count)
    }
}
