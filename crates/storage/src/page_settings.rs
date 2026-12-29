// SPDX-License-Identifier: AGPL-3.0-only

//! How a profile reads fixed pages, such as comics (ADR-0044).

use bayun_domain::ReadingMode;
use sqlx::SqliteConnection;

use crate::{Database, LibraryId, ProfileId, RenditionId, Result, SeriesId, WorkId};

/// What the settings are for.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SettingsOwner {
    /// All comics of a series.
    Series(SeriesId),
    /// One work. Counts only when it has no series.
    Work(WorkId),
    /// All comics of a library.
    Library(LibraryId),
}

impl SettingsOwner {
    const fn ids(self) -> (Option<SeriesId>, Option<WorkId>, Option<LibraryId>) {
        match self {
            Self::Series(id) => (Some(id), None, None),
            Self::Work(id) => (None, Some(id), None),
            Self::Library(id) => (None, None, Some(id)),
        }
    }
}

/// The settings that a person chose in one place. An empty field means no choice.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct PageSettings {
    /// How the pages follow each other.
    pub mode: Option<ReadingMode>,
    /// Whether the first page stands alone when two pages are shown.
    pub first_page_alone: Option<bool>,
}

/// The settings that can apply to a comic, the most important first.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SettingsOfRendition {
    /// The series, or the work when it has no series.
    pub own: (SettingsOwner, PageSettings),
    /// The library of the file that is shown.
    pub library: (LibraryId, PageSettings),
}

impl Database {
    /// The settings that a profile chose for `owner`. Nothing when it can't read it.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn page_settings(
        &self,
        profile: ProfileId,
        owner: SettingsOwner,
    ) -> Result<Option<PageSettings>> {
        let mut connection = self.reader.acquire().await?;
        if !is_visible(&mut connection, profile, owner).await? {
            return Ok(None);
        }
        chosen(&mut connection, profile, owner).await.map(Some)
    }

    /// Replaces the settings that a profile chose for `owner`. Returns `false` when it
    /// can't read it.
    ///
    /// # Errors
    ///
    /// When the database fails.
    pub async fn save_page_settings(
        &self,
        profile: ProfileId,
        owner: SettingsOwner,
        settings: PageSettings,
    ) -> Result<bool> {
        let mut transaction = self.writer.begin().await?;
        if !is_visible(&mut transaction, profile, owner).await? {
            return Ok(false);
        }
        let (series, work, library) = owner.ids();
        sqlx::query!(
            "DELETE FROM page_setting
             WHERE profile_id = ? AND series_id IS ? AND work_id IS ? AND library_id IS ?",
            profile,
            series,
            work,
            library,
        )
        .execute(&mut *transaction)
        .await?;
        if settings != PageSettings::default() {
            let mode = settings.mode.map(ReadingMode::as_str);
            sqlx::query!(
                "INSERT INTO page_setting (profile_id, series_id, work_id, library_id, mode,
                                             first_page_alone)
                 VALUES (?, ?, ?, ?, ?, ?)",
                profile,
                series,
                work,
                library,
                mode,
                settings.first_page_alone,
            )
            .execute(&mut *transaction)
            .await?;
        }
        transaction.commit().await?;
        Ok(true)
    }

    /// The settings that can apply to a rendition. Nothing when the profile can't read it.
    /// A work in more than one series follows the first one by title.
    ///
    /// # Errors
    ///
    /// When the database fails or holds a value this version doesn't know.
    pub async fn settings_of_rendition(
        &self,
        profile: ProfileId,
        rendition: RenditionId,
    ) -> Result<Option<SettingsOfRendition>> {
        let mut connection = self.reader.acquire().await?;
        // The same file as in `rendition_visible_to`.
        let place = sqlx::query!(
            r#"SELECT edition.work_id AS "work: WorkId", file.library_id AS "library: LibraryId",
                      (SELECT series.id
                       FROM series_work JOIN series ON series.id = series_work.series_id
                       WHERE series_work.work_id = edition.work_id
                       ORDER BY series.sort_title, series.id LIMIT 1) AS "series?: SeriesId"
               FROM file
               JOIN rendition ON rendition.id = file.rendition_id
               JOIN edition ON edition.id = rendition.edition_id
               WHERE file.rendition_id = ?2 AND file.missing_since IS NULL
                 AND +file.library_id IN (
                     SELECT library_id FROM visible_library WHERE profile_id = ?1)
               ORDER BY file.replaced_by IS NOT NULL, file.id LIMIT 1"#,
            profile,
            rendition,
        )
        .fetch_optional(&mut *connection)
        .await?;
        let Some(place) = place else {
            return Ok(None);
        };
        let owner = place
            .series
            .map_or(SettingsOwner::Work(place.work), SettingsOwner::Series);
        let library = SettingsOwner::Library(place.library);
        Ok(Some(SettingsOfRendition {
            own: (owner, chosen(&mut connection, profile, owner).await?),
            library: (
                place.library,
                chosen(&mut connection, profile, library).await?,
            ),
        }))
    }
}

async fn chosen(
    connection: &mut SqliteConnection,
    profile: ProfileId,
    owner: SettingsOwner,
) -> Result<PageSettings> {
    let (series, work, library) = owner.ids();
    let row = sqlx::query!(
        r#"SELECT mode, first_page_alone AS "first_page_alone: bool" FROM page_setting
           WHERE profile_id = ? AND series_id IS ? AND work_id IS ? AND library_id IS ?"#,
        profile,
        series,
        work,
        library,
    )
    .fetch_optional(connection)
    .await?;
    let Some(row) = row else {
        return Ok(PageSettings::default());
    };
    Ok(PageSettings {
        mode: row.mode.map(|mode| mode.parse()).transpose()?,
        first_page_alone: row.first_page_alone,
    })
}

/// Whether the profile can use the library, or a library with a file of the series or work.
async fn is_visible(
    connection: &mut SqliteConnection,
    profile: ProfileId,
    owner: SettingsOwner,
) -> Result<bool> {
    let (series, work, library) = owner.ids();
    let is_visible = sqlx::query_scalar!(
        r#"SELECT EXISTS (SELECT 1 FROM visible_library
                          WHERE profile_id = ?1 AND library_id = ?4)
               OR EXISTS (SELECT 1 FROM edition
                          JOIN rendition ON rendition.edition_id = edition.id
                          JOIN file ON file.rendition_id = rendition.id
                          WHERE (edition.work_id = ?3 OR edition.work_id IN (
                                    SELECT work_id FROM series_work WHERE series_id = ?2))
                            AND file.missing_since IS NULL
                            AND +file.library_id IN (
                                SELECT library_id FROM visible_library WHERE profile_id = ?1))
               AS "is_visible!: bool""#,
        profile,
        series,
        work,
        library,
    )
    .fetch_one(connection)
    .await?;
    Ok(is_visible)
}
