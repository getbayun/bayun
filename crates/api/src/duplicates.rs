// SPDX-License-Identifier: AGPL-3.0-only

//! Identical files (ADR-0069).

use std::sync::Arc;

use axum::{Json, extract::State};
use bayun_storage::LibraryId;
use serde::{Deserialize, Serialize};
use utoipa::{IntoParams, ToSchema};

use crate::{
    App,
    list::{Cursor, Limit, Page},
    problem::Problem,
    request::{Administrator, Query},
    values::Id,
};

/// Files with the same contents.
#[derive(Serialize, ToSchema)]
pub(crate) struct Duplicates {
    /// How many bytes each of them has.
    file_bytes: i64,
    /// All of them, at least two.
    files: Vec<DuplicateFile>,
}

/// One of the files with the same contents.
#[derive(Serialize, ToSchema)]
pub(crate) struct DuplicateFile {
    /// The ID of the library.
    library_id: Id,
    /// The path inside the library.
    path: String,
    /// The ID of the work it is shown as.
    work_id: Id,
}

impl From<bayun_storage::Duplicates> for Duplicates {
    fn from(group: bayun_storage::Duplicates) -> Self {
        let files = group.files.into_iter().map(|file| DuplicateFile {
            library_id: Id(file.library.0),
            path: file.relative_path,
            work_id: Id(file.work.0),
        });
        Self {
            file_bytes: group.size,
            files: files.collect(),
        }
    }
}

/// Which identical files to send.
#[derive(Deserialize, IntoParams)]
#[serde(deny_unknown_fields)]
#[into_params(parameter_in = Query)]
pub(crate) struct DuplicatesQuery {
    /// Only groups with a file in this library. Their files from other libraries are sent
    /// too.
    #[param(value_type = Option<String>)]
    library_id: Option<Id>,
    /// The largest number of groups to send.
    #[serde(default)]
    #[param(inline, required = false)]
    limit: Limit,
    /// `next_cursor` from the previous part.
    #[param(value_type = Option<String>)]
    cursor: Option<Cursor<(i64, String)>>,
}

/// List identical files
///
/// Sends groups of files with the same contents, the largest files first. Files are the
/// same when their size and the list of contents of the archive are. The server never
/// deletes files.
#[utoipa::path(
    get,
    path = "/api/v1/admin/duplicates",
    tag = "administration",
    params(DuplicatesQuery),
    responses(
        (status = 200, description = "Groups of identical files", body = Page<Duplicates>),
        (status = 400, description = "A parameter is unknown or wrong", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "Only for administrators", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn duplicates(
    State(app): State<Arc<App>>,
    _: Administrator,
    Query(query): Query<DuplicatesQuery>,
) -> Result<Json<Page<Duplicates>>, Problem> {
    let library = query.library_id.map(|Id(id)| LibraryId(id));
    let after = query.cursor.as_ref();
    let after = after.map(|Cursor((size, fingerprint))| (*size, fingerprint.as_str()));
    let groups = app
        .database
        .duplicates(library, after, query.limit.0 + 1)
        .await?;
    Ok(Json(Page::from_rows(groups, query.limit, |last| {
        Cursor((last.size, last.fingerprint.clone())).to_string()
    })))
}
