// SPDX-License-Identifier: AGPL-3.0-only

use bayun_storage::UnixMillis;
use jiff::Timestamp;
use serde::{Deserialize, Serialize, Serializer, ser};
use utoipa::ToSchema;

/// An ID. It is text in the API, so that its kind can change later.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, ToSchema)]
#[serde(try_from = "String")]
#[schema(value_type = String, example = "1234")]
pub(crate) struct Id(pub(crate) i64);

impl TryFrom<String> for Id {
    type Error = &'static str;

    fn try_from(text: String) -> Result<Self, Self::Error> {
        text.parse().map(Self).map_err(|_| "not an ID")
    }
}

impl Serialize for Id {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.collect_str(&self.0)
    }
}

/// A moment in UTC with milliseconds.
#[derive(Debug, Clone, Copy, PartialEq, Eq, ToSchema)]
#[schema(value_type = String, format = DateTime, example = "2026-12-27T01:55:08.123Z")]
pub(crate) struct Moment(pub(crate) UnixMillis);

impl Moment {
    pub(crate) fn now() -> Self {
        Self(UnixMillis(Timestamp::now().as_millisecond()))
    }
}

impl Serialize for Moment {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let moment = Timestamp::from_millisecond(self.0.0).map_err(ser::Error::custom)?;
        serializer.collect_str(&format_args!("{moment:.3}"))
    }
}

/// A name that a person gives to a device.
#[derive(Debug, Deserialize, ToSchema)]
#[serde(try_from = "String")]
#[schema(value_type = String, min_length = 1, max_length = 100, example = "Tavi's phone")]
pub(crate) struct DeviceName(pub(crate) String);

impl TryFrom<String> for DeviceName {
    type Error = &'static str;

    fn try_from(name: String) -> Result<Self, Self::Error> {
        let name = name.trim();
        match name.chars().count() {
            1..=100 => Ok(Self(name.to_owned())),
            _ => Err("the name of a device has to have from 1 to 100 characters"),
        }
    }
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn values_look_as_the_rules_say() {
        let moment = Moment(UnixMillis(1_798_336_508_120));
        assert_eq!(json!(moment), json!("2026-12-27T01:55:08.120Z"));
        assert_eq!(json!(Id(12)), json!("12"));
        assert_eq!(serde_json::from_value::<Id>(json!("12")).unwrap(), Id(12));
        assert!(serde_json::from_value::<Id>(json!(12)).is_err());
        assert!(serde_json::from_value::<DeviceName>(json!(" ")).is_err());
    }
}
