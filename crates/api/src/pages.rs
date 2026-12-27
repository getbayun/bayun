// SPDX-License-Identifier: AGPL-3.0-only

//! The pages of comics (ADR-0017).

use std::{error::Error, fs::File, io::BufReader, path::Path, sync::Arc};

use axum::{
    extract::{self, State, rejection::PathRejection},
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
};
use bayun_formats::{PageError, image_type, read_page};
use bayun_storage::{PagePlace, RenditionId};
use utoipa::ToSchema;

use crate::{App, in_turn, problem::Problem, request::Profile, values::Id};

/// An image as it is in the archive.
#[derive(ToSchema)]
#[schema(value_type = String, format = Binary)]
#[expect(dead_code, reason = "only describes the answer")]
struct Image(Vec<u8>);

/// Get a page
///
/// Sends the original image from the archive. The answer has an `ETag`, and a client that
/// sends it back in `If-None-Match` gets 304 when the page is still the same.
#[utoipa::path(
    get,
    path = "/api/v1/renditions/{id}/pages/{number}",
    tag = "library",
    params(
        ("id" = String, Path, description = "The ID of the rendition"),
        ("number" = u32, Path, description = "The number of the page in reading order, from 0"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
        ("If-None-Match" = Option<String>, Header, description = "The `ETag` of the page that the client has"),
    ),
    responses(
        (status = 200, description = "The image. Its format is in `Content-Type`", body = inline(Image), content_type = "image/*",
            headers(("ETag" = String, description = "Changes when the page changes"))),
        (status = 304, description = "The client has the page already"),
        (status = 400, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such page, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
        (status = 500, description = "The page is damaged or too large", body = Problem,
            content_type = "application/problem+json"),
        (status = 503, description = "The file is gone or changed after the last scan. The client can try again later", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn page(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    path: Result<extract::Path<(Id, u32)>, PathRejection>,
    headers: HeaderMap,
) -> Result<Response, Problem> {
    let extract::Path((Id(rendition), number)) = path.map_err(|_| Problem::not_found())?;
    let place = app
        .database
        .page_visible_to(profile, RenditionId(rendition), number)
        .await?;
    let place = place.ok_or_else(Problem::not_found)?;
    let Some(fingerprint) = place.fingerprint.clone() else {
        return Err(Problem::page_unreadable());
    };

    let tag = format!("\"{fingerprint}-{}\"", place.entry);
    // Clients ask every time, because the address stays when the file changes and the
    // profile can lose access. The answer comes from the database, not the library disk.
    let caching = [
        (header::CACHE_CONTROL, "private, no-cache".to_owned()),
        (header::ETAG, tag.clone()),
    ];
    if has_tag(&headers, &tag) {
        return Ok((StatusCode::NOT_MODIFIED, caching).into_response());
    }

    let media_type = image_type(&place.name).unwrap_or("application/octet-stream");
    // shortcut: a slow client keeps its page in memory after the turn, stream large pages
    // if that fills the memory of a small server.
    let image = in_turn(&app.reading, move || read(&place, &fingerprint)).await??;
    let kind = [
        (header::CONTENT_TYPE, media_type),
        // The archive is from an untrusted source, so its image has to stay an image.
        (header::X_CONTENT_TYPE_OPTIONS, "nosniff"),
    ];
    Ok((caching, kind, image).into_response())
}

/// Whether the client has the page with this tag.
fn has_tag(headers: &HeaderMap, tag: &str) -> bool {
    let lines = headers.get_all(header::IF_NONE_MATCH).iter();
    let mut tags = lines
        .filter_map(|line| line.to_str().ok())
        .flat_map(|line| line.split(','));
    // A proxy that compresses answers makes the tag weak.
    tags.any(|known| matches!(known.trim(), "*") || known.trim().trim_start_matches("W/") == tag)
}

fn read(place: &PagePlace, fingerprint: &str) -> Result<Vec<u8>, Problem> {
    let path = Path::new(&place.root_path).join(&place.relative_path);
    let page = File::open(&path)
        .map_err(PageError::Io)
        .and_then(|file| read_page(BufReader::new(file), fingerprint, place.entry));
    page.map_err(|error| {
        let cause = error.source().map(ToString::to_string);
        tracing::warn!(path = %path.display(), entry = place.entry, %error, cause, "a page can't be sent");
        match error {
            PageError::Io(_) | PageError::Changed => Problem::file_unavailable(),
            _ => Problem::page_unreadable(),
        }
    })
}
