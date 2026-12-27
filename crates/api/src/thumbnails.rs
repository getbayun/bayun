// SPDX-License-Identifier: AGPL-3.0-only

//! Thumbnails of covers (ADR-0074).

use std::sync::Arc;

use axum::{
    extract::State,
    http::header,
    response::{IntoResponse, Response},
};
use bayun_scanner::ThumbnailSize;
use bayun_storage::{CoverAddress, RenditionId};
use serde::{Deserialize, Serialize};
use utoipa::{IntoParams, ToSchema};

use crate::{
    App,
    problem::Problem,
    request::{PathId, Profile, Query},
};

/// The addresses of a cover, on this server. They change when the image changes, so a
/// client can keep it for good.
#[derive(Serialize, ToSchema)]
pub(crate) struct Cover {
    /// A JPEG that fits in 240 × 360 pixels, for lists.
    #[schema(example = "/api/v1/renditions/1/thumbnail?size=small&version=5f0c")]
    small: String,
    /// A JPEG that fits in 480 × 720 pixels, for a grid.
    #[schema(example = "/api/v1/renditions/1/thumbnail?size=large&version=5f0c")]
    large: String,
}

impl From<CoverAddress> for Cover {
    fn from(cover: CoverAddress) -> Self {
        let (rendition, version) = (cover.rendition.0, cover.version);
        let address = |size| {
            format!("/api/v1/renditions/{rendition}/thumbnail?size={size}&version={version}")
        };
        Self {
            small: address("small"),
            large: address("large"),
        }
    }
}

/// The size of a thumbnail.
#[derive(Clone, Copy, Deserialize, ToSchema)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Size {
    Small,
    Large,
}

/// Which thumbnail to send.
#[derive(Deserialize, IntoParams)]
#[serde(deny_unknown_fields)]
#[into_params(parameter_in = Query)]
pub(crate) struct ThumbnailQuery {
    /// The size.
    #[param(inline)]
    size: Size,
    /// The version from the address of the cover.
    version: String,
}

/// A thumbnail.
#[derive(ToSchema)]
#[schema(value_type = String, format = Binary)]
#[expect(dead_code, reason = "only describes the answer")]
struct Thumbnail(Vec<u8>);

/// Get a thumbnail
///
/// Sends a cover made smaller. Its address comes from `cover` in series, works and
/// renditions. The same address never leads to another image.
#[utoipa::path(
    get,
    path = "/api/v1/renditions/{id}/thumbnail",
    tag = "library",
    params(
        ("id" = String, Path, description = "The ID of the rendition"),
        ThumbnailQuery,
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The thumbnail", body = inline(Thumbnail), content_type = "image/jpeg"),
        (status = 400, description = "A parameter is wrong or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such thumbnail any more, or the profile can't read the comic", body = Problem,
            content_type = "application/problem+json"),
        (status = 503, description = "The thumbnail is gone from the cache folder and will be made again", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn thumbnail(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
    Query(query): Query<ThumbnailQuery>,
) -> Result<Response, Problem> {
    let is_visible = app
        .database
        .is_cover_visible_to(profile, RenditionId(id), &query.version)
        .await?;
    if !is_visible {
        return Err(Problem::not_found());
    }
    let size = match query.size {
        Size::Small => ThumbnailSize::Small,
        Size::Large => ThumbnailSize::Large,
    };
    let image = app.scans.thumbnail(&query.version, size).await;
    let image = image.map_err(|error| {
        tracing::warn!(%error, "a thumbnail can't be read, it will be made again");
        Problem::file_unavailable()
    })?;
    let headers = [
        (header::CONTENT_TYPE, "image/jpeg"),
        (
            header::CACHE_CONTROL,
            "private, max-age=31536000, immutable",
        ),
        (header::X_CONTENT_TYPE_OPTIONS, "nosniff"),
    ];
    Ok((headers, image).into_response())
}
