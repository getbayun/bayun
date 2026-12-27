// SPDX-License-Identifier: AGPL-3.0-only

use serde::{Deserialize, Serialize};

/// What a file says about itself, saved as JSON. An empty field means unknown.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct FileMetadata {
    /// The title of the work.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
    /// The title of the series.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub series: Option<String>,
    /// The number in the series.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub number: Option<String>,
    /// The volume, which can also be a year.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub volume: Option<i32>,
    /// The language.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub language: Option<String>,
    /// The publisher.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub publisher: Option<String>,
    /// When the edition was published.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub published: Option<String>,
}
