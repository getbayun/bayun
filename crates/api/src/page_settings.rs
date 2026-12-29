// SPDX-License-Identifier: AGPL-3.0-only

//! How a profile reads fixed pages, such as comics (ADR-0044).

use std::sync::Arc;

use axum::{Json, extract::State};
use bayun_domain as domain;
use bayun_storage::{
    self as storage, LibraryId, ProfileId, SeriesId, SettingsOfRendition, SettingsOwner, WorkId,
};
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;

use crate::{
    App,
    problem::Problem,
    request::{self, PathId, Profile},
    values::Id,
};

/// How the pages follow each other.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, ToSchema)]
#[serde(rename_all = "snake_case")]
pub(crate) enum ReadingMode {
    /// Pages from left to right.
    LeftToRight,
    /// Pages from right to left, as in manga.
    RightToLeft,
    /// Pages below each other without gaps, as in webtoons.
    VerticalStrip,
}

impl From<ReadingMode> for domain::ReadingMode {
    fn from(mode: ReadingMode) -> Self {
        match mode {
            ReadingMode::LeftToRight => Self::LeftToRight,
            ReadingMode::RightToLeft => Self::RightToLeft,
            ReadingMode::VerticalStrip => Self::VerticalStrip,
        }
    }
}

impl From<domain::ReadingMode> for ReadingMode {
    fn from(mode: domain::ReadingMode) -> Self {
        use domain::ReadingMode as Stored;
        match mode {
            Stored::LeftToRight => Self::LeftToRight,
            Stored::RightToLeft => Self::RightToLeft,
            Stored::VerticalStrip => Self::VerticalStrip,
        }
    }
}

/// The settings that the profile chose in one place.
#[derive(Serialize, ToSchema)]
pub(crate) struct ChosenSettings {
    /// How the pages follow each other. `null` means no choice.
    #[schema(required)]
    mode: Option<ReadingMode>,
    /// Whether the first page stands alone when two pages are shown. `null` means no
    /// choice.
    #[schema(required)]
    first_page_alone: Option<bool>,
}

/// The settings to save in one place.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct PageSettings {
    /// How the pages follow each other. `null` removes the choice.
    #[serde(deserialize_with = "Option::deserialize")]
    #[schema(required)]
    mode: Option<ReadingMode>,
    /// Whether the first page stands alone when two pages are shown. `null` removes
    /// the choice.
    #[serde(deserialize_with = "Option::deserialize")]
    #[schema(required)]
    first_page_alone: Option<bool>,
}

impl From<storage::PageSettings> for ChosenSettings {
    fn from(settings: storage::PageSettings) -> Self {
        Self {
            mode: settings.mode.map(Into::into),
            first_page_alone: settings.first_page_alone,
        }
    }
}

impl From<PageSettings> for storage::PageSettings {
    fn from(settings: PageSettings) -> Self {
        Self {
            mode: settings.mode.map(Into::into),
            first_page_alone: settings.first_page_alone,
        }
    }
}

/// Where a setting comes from.
#[derive(Clone, Copy, Serialize, ToSchema)]
#[serde(rename_all = "snake_case")]
pub(crate) enum SettingSource {
    /// The profile chose it for the series.
    Series,
    /// The profile chose it for this work, which has no series.
    Work,
    /// The profile chose it for the library.
    Library,
    /// The metadata of the file.
    File,
    /// Nobody chose it.
    Default,
}

/// The settings that apply to a comic, and where to change them.
#[derive(Serialize, ToSchema)]
pub(crate) struct AppliedSettings {
    /// How the pages follow each other.
    mode: ReadingMode,
    /// Where `mode` comes from.
    mode_source: SettingSource,
    /// Whether the first page stands alone when two pages are shown.
    first_page_alone: bool,
    /// Where `first_page_alone` comes from.
    first_page_alone_source: SettingSource,
    /// The series whose settings apply, or `null` when the work has no series.
    #[schema(required)]
    series_id: Option<Id>,
    /// The work whose settings apply, or `null` when it has a series.
    #[schema(required)]
    work_id: Option<Id>,
    /// The library whose settings apply.
    library_id: Id,
}

impl AppliedSettings {
    pub(crate) fn new(settings: &SettingsOfRendition, is_file_right_to_left: bool) -> Self {
        let (owner, own) = settings.own;
        let (library_id, library) = settings.library;
        let (own_source, series, work) = match owner {
            SettingsOwner::Series(SeriesId(id)) => (SettingSource::Series, Some(Id(id)), None),
            SettingsOwner::Work(WorkId(id)) => (SettingSource::Work, None, Some(Id(id))),
            SettingsOwner::Library(_) => (SettingSource::Library, None, None),
        };
        let from_file = is_file_right_to_left.then_some(domain::ReadingMode::RightToLeft);
        let (mode, mode_source) = first([
            (own.mode, own_source),
            (library.mode, SettingSource::Library),
            (from_file, SettingSource::File),
        ])
        .unwrap_or((domain::ReadingMode::LeftToRight, SettingSource::Default));
        let (first_page_alone, first_page_alone_source) = first([
            (own.first_page_alone, own_source),
            (library.first_page_alone, SettingSource::Library),
        ])
        .unwrap_or((true, SettingSource::Default));
        Self {
            mode: mode.into(),
            mode_source,
            first_page_alone,
            first_page_alone_source,
            series_id: series,
            work_id: work,
            library_id: Id(library_id.0),
        }
    }
}

fn first<T, const N: usize>(
    choices: [(Option<T>, SettingSource); N],
) -> Option<(T, SettingSource)> {
    choices
        .into_iter()
        .find_map(|(value, source)| Some((value?, source)))
}

async fn get(
    app: &App,
    profile: ProfileId,
    owner: SettingsOwner,
) -> Result<Json<ChosenSettings>, Problem> {
    let settings = app.database.page_settings(profile, owner).await?;
    let settings = settings.ok_or_else(Problem::not_found)?;
    Ok(Json(settings.into()))
}

async fn save(
    app: &App,
    profile: ProfileId,
    owner: SettingsOwner,
    settings: PageSettings,
) -> Result<Json<ChosenSettings>, Problem> {
    let settings = settings.into();
    let is_saved = app
        .database
        .save_page_settings(profile, owner, settings)
        .await?;
    if is_saved {
        Ok(Json(settings.into()))
    } else {
        Err(Problem::not_found())
    }
}

/// Get the page settings of a series
///
/// Sends what the profile chose for the series. They come before those of the library.
#[utoipa::path(
    get,
    path = "/api/v1/series/{id}/page-settings",
    tag = "reading",
    params(
        ("id" = String, Path, description = "The ID of the series"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The settings", body = ChosenSettings),
        (status = 400, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such series, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn series_settings(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
) -> Result<Json<ChosenSettings>, Problem> {
    get(&app, profile, SettingsOwner::Series(SeriesId(id))).await
}

/// Save the page settings of a series
///
/// Replaces what the profile chose. A field with `null` removes the choice. They come
/// before those of the library.
#[utoipa::path(
    put,
    path = "/api/v1/series/{id}/page-settings",
    request_body(content = PageSettings, description = "The new settings"),
    tag = "reading",
    params(
        ("id" = String, Path, description = "The ID of the series"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The settings", body = ChosenSettings),
        (status = 400, description = "A field is missing, unknown or wrong, or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such series, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn save_series_settings(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
    request::Json(body): request::Json<PageSettings>,
) -> Result<Json<ChosenSettings>, Problem> {
    save(&app, profile, SettingsOwner::Series(SeriesId(id)), body).await
}

/// Get the page settings of a work
///
/// Sends what the profile chose for the work. They count only when the work has no
/// series.
#[utoipa::path(
    get,
    path = "/api/v1/works/{id}/page-settings",
    tag = "reading",
    params(
        ("id" = String, Path, description = "The ID of the work"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The settings", body = ChosenSettings),
        (status = 400, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such work, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn work_settings(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
) -> Result<Json<ChosenSettings>, Problem> {
    get(&app, profile, SettingsOwner::Work(WorkId(id))).await
}

/// Save the page settings of a work
///
/// Replaces what the profile chose. A field with `null` removes the choice. They count
/// only when the work has no series.
#[utoipa::path(
    put,
    path = "/api/v1/works/{id}/page-settings",
    request_body(content = PageSettings, description = "The new settings"),
    tag = "reading",
    params(
        ("id" = String, Path, description = "The ID of the work"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The settings", body = ChosenSettings),
        (status = 400, description = "A field is missing, unknown or wrong, or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such work, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn save_work_settings(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
    request::Json(body): request::Json<PageSettings>,
) -> Result<Json<ChosenSettings>, Problem> {
    save(&app, profile, SettingsOwner::Work(WorkId(id)), body).await
}

/// Get the page settings of a library
///
/// Sends what the profile chose for the library. They apply to comics that have no
/// settings of their own.
#[utoipa::path(
    get,
    path = "/api/v1/libraries/{id}/page-settings",
    tag = "reading",
    params(
        ("id" = String, Path, description = "The ID of the library"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The settings", body = ChosenSettings),
        (status = 400, description = "The account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such library, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn library_settings(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
) -> Result<Json<ChosenSettings>, Problem> {
    get(&app, profile, SettingsOwner::Library(LibraryId(id))).await
}

/// Save the page settings of a library
///
/// Replaces what the profile chose. A field with `null` removes the choice. They apply to
/// comics that have no settings of their own.
#[utoipa::path(
    put,
    path = "/api/v1/libraries/{id}/page-settings",
    request_body(content = PageSettings, description = "The new settings"),
    tag = "reading",
    params(
        ("id" = String, Path, description = "The ID of the library"),
        ("X-Profile-Id" = Option<String>, Header, description = "The profile that reads. Only a device limited to one profile can leave it out"),
    ),
    responses(
        (status = 200, description = "The settings", body = ChosenSettings),
        (status = 400, description = "A field is missing, unknown or wrong, or the account has no such profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 401, description = "No valid token", body = Problem,
            content_type = "application/problem+json"),
        (status = 403, description = "The device can use only another profile", body = Problem,
            content_type = "application/problem+json"),
        (status = 404, description = "There is no such library, or the profile can't read it", body = Problem,
            content_type = "application/problem+json"),
    ),
)]
pub(crate) async fn save_library_settings(
    State(app): State<Arc<App>>,
    Profile(profile): Profile,
    PathId(id): PathId,
    request::Json(body): request::Json<PageSettings>,
) -> Result<Json<ChosenSettings>, Problem> {
    save(&app, profile, SettingsOwner::Library(LibraryId(id)), body).await
}

#[cfg(test)]
mod tests {
    use bayun_storage::PageSettings as Chosen;
    use serde_json::json;

    use super::*;

    #[test]
    fn a_work_without_a_series_has_its_own_settings_and_the_file_comes_last() {
        let applied = |own: Option<domain::ReadingMode>, library: Option<domain::ReadingMode>| {
            let chosen = |mode| Chosen {
                mode,
                first_page_alone: None,
            };
            let settings = SettingsOfRendition {
                own: (SettingsOwner::Work(WorkId(7)), chosen(own)),
                library: (LibraryId(3), chosen(library)),
            };
            let applied = json!(AppliedSettings::new(&settings, true));
            assert_eq!(applied["work_id"], "7");
            assert_eq!(applied["series_id"], json!(null));
            json!([applied["mode"], applied["mode_source"]])
        };
        let (left, strip) = (
            domain::ReadingMode::LeftToRight,
            domain::ReadingMode::VerticalStrip,
        );
        assert_eq!(applied(None, None), json!(["right_to_left", "file"]));
        assert_eq!(
            applied(None, Some(left)),
            json!(["left_to_right", "library"])
        );
        assert_eq!(
            applied(Some(strip), Some(left)),
            json!(["vertical_strip", "work"])
        );
    }
}
