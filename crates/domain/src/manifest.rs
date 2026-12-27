// SPDX-License-Identifier: AGPL-3.0-only

use serde::{Deserialize, Serialize};

/// What the server saves about the inside of a CBZ, as JSON, so that it can list
/// the pages without opening the file (ADR-0017).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "version")]
pub enum CbzManifest {
    /// The first version.
    #[serde(rename = "1")]
    V1 {
        /// The pages in reading order.
        pages: Vec<ManifestPage>,
        /// Whether the pages go from right to left.
        #[serde(default)]
        right_to_left: bool,
    },
}

/// An image in the archive.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ManifestPage {
    /// The place in the archive's list of files, from 0.
    pub entry: usize,
    /// The path inside the archive.
    pub name: String,
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn json_has_a_version_and_other_versions_are_rejected() {
        let json = json!({
            "version": "1",
            "pages": [{ "entry": 4, "name": "01.jpg" }],
            "right_to_left": true,
        });
        let manifest = CbzManifest::V1 {
            pages: vec![ManifestPage {
                entry: 4,
                name: "01.jpg".into(),
            }],
            right_to_left: true,
        };
        assert_eq!(serde_json::to_value(&manifest).unwrap(), json);
        assert_eq!(
            serde_json::from_value::<CbzManifest>(json).unwrap(),
            manifest
        );

        let newer = json!({ "version": "2", "pages": [] });
        assert!(serde_json::from_value::<CbzManifest>(newer).is_err());
    }
}
