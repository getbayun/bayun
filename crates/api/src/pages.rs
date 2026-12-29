// SPDX-License-Identifier: AGPL-3.0-only

//! The pages of comics (ADR-0017).

use std::{error::Error, fs::File, io::BufReader, path::Path, sync::Arc};

use axum::{
    Json,
    extract::{self, State, rejection::PathRejection},
    http::{HeaderMap, HeaderName, StatusCode, header},
    response::{IntoResponse, Response},
};
use bayun_domain::Format;
use bayun_formats::{
    PageError, THUMBNAIL_RULES, ThumbnailError, image_type, make_page_thumbnail, page_to_jpeg,
    read_page,
};
use bayun_storage::{PagePlace, ProfileId, RenditionId};
use serde::Serialize;
use utoipa::ToSchema;

use crate::{
    App, in_turn,
    page_settings::AppliedSettings,
    problem::Problem,
    reading::{ReadingProgress, current},
    request::{PathId, Profile},
    thumbnails::Cover,
    values::{Id, Kind},
};

/// A rendition with what a client needs to open it.
#[derive(Serialize, ToSchema)]
pub(crate) struct FullRendition {
    /// The ID of the rendition.
    id: Id,
    /// What it is.
    kind: Kind,
    /// The format, such as `cbz`. New ones can come later.
    #[schema(example = "cbz")]
    format: &'static str,
    /// What the client can get. `pages` means images of pages. New ones can come later.
    #[schema(example = json!(["pages"]))]
    capabilities: Vec<&'static str>,
    /// Whether the file says that it is read from right to left.
    right_to_left: bool,
    /// The cover, or `null` when there is no thumbnail of it, also when it isn't made yet.
    #[schema(required)]
    cover: Option<Cover>,
    /// The pages in reading order. The number of the first one is 0.
    pages: Vec<PageSize>,
    /// Where the profile is in it.
    progress: ReadingProgress,
    /// How the profile reads it, or `null` when it has no fixed pages, such as an EPUB.
    #[schema(required)]
    page_settings: Option<AppliedSettings>,
}

/// The dimensions of a page in pixels, as in the header of the image. Both are `null` until
/// the server reads them, and for good when it can't.
#[derive(Serialize, ToSchema)]
pub(crate) struct PageSize {
    /// The width.
    #[schema(required)]
    width: Option<u32>,
    /// The height.
    #[schema(required)]
    height: Option<u32>,
}

/// Get a rendition
///
/// Sends what is needed to open a comic. When someone opens it for the first time, the
/// server knows the dimensions of a few pages at most. It reads the rest in the background,
/// after the scan that runs, so a client can ask again later.
#[utoipa::path(
    get,
    path = "/api/v1/renditions/{id}",
    tag = "library",
    params(
        ("id" = String, Path, description = "The ID of the rendition"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The rendition", body = FullRendition),
        (status = 400, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such rendition, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn rendition(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
) -> Result<Json<FullRendition>, Problem> {
    let rendition = app
        .database
        .rendition_visible_to(profile, RenditionId(id))
        .await?;
    let rendition = rendition.ok_or_else(Problem::not_found)?;
    let settings = app
        .database
        .settings_of_rendition(profile, RenditionId(id))
        .await?;
    let settings = settings.ok_or_else(Problem::not_found)?;
    if !rendition.are_pages_measured {
        app.scans.measure_pages(rendition.file);
    }
    let pages = rendition.pages.into_iter().map(|size| {
        let (width, height) = size.unzip();
        PageSize { width, height }
    });
    Ok(Json(FullRendition {
        id: Id(id),
        kind: rendition.kind.into(),
        format: rendition.format.as_str(),
        capabilities: match rendition.format {
            Format::Cbz => vec!["pages"],
            _ => Vec::new(),
        },
        right_to_left: rendition.right_to_left,
        cover: rendition.cover.map(Into::into),
        pages: pages.collect(),
        progress: current(&app, profile, RenditionId(id)).await?,
        page_settings: rendition
            .format
            .has_fixed_pages()
            .then(|| AppliedSettings::new(&settings, rendition.right_to_left)),
    }))
}

/// An image as it is in the archive.
#[derive(ToSchema)]
#[schema(value_type = String, format = Binary)]
#[expect(dead_code, reason = "only describes the answer")]
struct Image(Vec<u8>);

/// The version of how pages are converted. It has to grow when they come out different.
const CONVERSION: u32 = 1;

/// The formats that the client can show (ADR-0095).
const FORMATS: HeaderName = HeaderName::from_static("x-bayun-formats");

/// Whether the client gets a better page as a JPEG: it can't show the original, and the
/// server can convert it.
fn wants_jpeg(headers: &HeaderMap, media_type: &str) -> bool {
    let lists = headers.get_all(FORMATS).into_iter();
    let shown: Vec<_> = lists
        .filter_map(|list| list.to_str().ok())
        .flat_map(|list| list.split(','))
        .map(|name| format!("image/{}", name.trim().to_ascii_lowercase()))
        .collect();
    let has = |media_type| shown.iter().any(|shown| shown == media_type);
    media_type == "image/jxl" && !has(media_type) && has("image/jpeg")
}

/// Get a page
///
/// Sends the original image from the archive. A client can list the formats that it shows in
/// `X-Bayun-Formats`. A page in another format then comes as a JPEG with a little lower
/// quality, if `jpeg` is on the list and the server can convert it. If it can't, the
/// original comes. The answer has an `ETag`, and a client that sends it back in
/// `If-None-Match` gets 304 when the page is still the same.
#[utoipa::path(
    get,
    path = "/api/v1/renditions/{id}/pages/{number}",
    tag = "library",
    params(
        ("id" = String, Path, description = "The ID of the rendition"),
        ("number" = u32, Path, description = "The number of the page in reading order, from 0"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
        ("X-Bayun-Formats" = Option<String>, Header, description = "All formats that the client can show, such as `jpeg, png, webp, gif`: the media types without `image/`. Unknown ones don't matter. Without it the original always comes"),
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
    let (place, fingerprint) = find(&app, profile, path).await?;
    let media_type = image_type(&place.name).unwrap_or("application/octet-stream");
    let tag = format!("\"{fingerprint}-{}\"", place.entry);
    let varies = [(header::VARY, "X-Bayun-Formats")];
    if wants_jpeg(&headers, media_type) {
        let tag = format!("\"{fingerprint}-{}-j{CONVERSION}\"", place.entry);
        let caching = caching(&tag);
        if has_tag(&headers, &tag) {
            return Ok((StatusCode::NOT_MODIFIED, varies, caching).into_response());
        }
        let (place, fingerprint) = (place.clone(), fingerprint.clone());
        let image = in_turn(&app.converting, move || {
            Ok::<_, Problem>(page_to_jpeg(&read(&place, &fingerprint)?).ok())
        });
        if let Some(image) = image.await?? {
            return Ok((varies, caching, kind("image/jpeg"), image).into_response());
        }
    }
    let caching = caching(&tag);
    if has_tag(&headers, &tag) {
        return Ok((StatusCode::NOT_MODIFIED, varies, caching).into_response());
    }

    // shortcut: a slow client keeps its page in memory after the turn, stream large pages
    // if that fills the memory of a small server.
    let image = in_turn(&app.reading, move || read(&place, &fingerprint));
    let image = image.await??;
    Ok((varies, caching, kind(media_type), image).into_response())
}

/// The headers that say what an image is.
fn kind(media_type: &'static str) -> [(HeaderName, &'static str); 2] {
    [
        (header::CONTENT_TYPE, media_type),
        // The archive is from an untrusted source, so its image has to stay an image.
        (header::X_CONTENT_TYPE_OPTIONS, "nosniff"),
    ]
}

/// Get a thumbnail of a page
///
/// Makes a small JPEG of the page. The server doesn't keep it and makes one at a time, so
/// ask only for what is on the screen and stop waiting for what isn't there any more. The
/// answer has an `ETag`, and a client that sends it back in `If-None-Match` gets 304 when
/// the page is still the same.
#[utoipa::path(
    get,
    path = "/api/v1/renditions/{id}/pages/{number}/thumbnail",
    tag = "library",
    params(
        ("id" = String, Path, description = "The ID of the rendition"),
        ("number" = u32, Path, description = "The number of the page in reading order, from 0"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
        ("If-None-Match" = Option<String>, Header, description = "The `ETag` of the thumbnail that the client has"),
    ),
    responses(
        (status = 200, description = "A JPEG that fits in 240 × 360 pixels. A page more than twice as tall as wide is cut to its top", body = inline(Image), content_type = "image/jpeg",
            headers(("ETag" = String, description = "Changes when the thumbnail changes"))),
        (status = 304, description = "The client has the thumbnail already"),
        (status = 400, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such page, the profile can't read it, or the server can't make a thumbnail of it (`no-thumbnail`)", body = Problem,
            content_type = "application/problem+json"),
        (status = 500, description = "The page is damaged or too large", body = Problem,
            content_type = "application/problem+json"),
        (status = 503, description = "The file is gone or changed after the last scan. The client can try again later", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn page_thumbnail(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    path: Result<extract::Path<(Id, u32)>, PathRejection>,
    headers: HeaderMap,
) -> Result<Response, Problem> {
    let (place, fingerprint) = find(&app, profile, path).await?;
    let tag = format!("\"{fingerprint}-{}-t{THUMBNAIL_RULES}\"", place.entry);
    let caching = caching(&tag);
    if has_tag(&headers, &tag) {
        return Ok((StatusCode::NOT_MODIFIED, caching).into_response());
    }

    let image = in_turn(&app.thumbnails, move || {
        let page = read(&place, &fingerprint)?;
        make_page_thumbnail(&page).map_err(|error| match error {
            ThumbnailError::Unsupported | ThumbnailError::TooLarge => Problem::no_thumbnail(),
            _ => Problem::page_unreadable(),
        })
    });
    let image = image.await??;
    Ok((caching, kind("image/jpeg"), image).into_response())
}

/// Where the page is, and the fingerprint of its archive.
async fn find(
    app: &App,
    profile: ProfileId,
    path: Result<extract::Path<(Id, u32)>, PathRejection>,
) -> Result<(PagePlace, String), Problem> {
    let extract::Path((Id(rendition), number)) = path.map_err(|_| Problem::not_found())?;
    let place = app
        .database
        .page_visible_to(profile, RenditionId(rendition), number)
        .await?;
    let place = place.ok_or_else(Problem::not_found)?;
    let fingerprint = place.fingerprint.clone();
    let fingerprint = fingerprint.ok_or_else(Problem::page_unreadable)?;
    Ok((place, fingerprint))
}

/// Clients ask every time, because the address stays when the file changes and the profile
/// can lose access. The answer comes from the database, not the library disk.
fn caching(tag: &str) -> [(HeaderName, String); 2] {
    [
        (header::CACHE_CONTROL, "private, no-cache".to_owned()),
        (header::ETAG, tag.to_owned()),
    ]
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
