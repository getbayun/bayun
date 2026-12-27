// SPDX-License-Identifier: AGPL-3.0-only

use bayun_storage::UnixMillis;
use jiff::Timestamp;
use serde::{Deserialize, Deserializer, Serialize, Serializer, ser};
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

/// A name that a person gives to something.
#[derive(Debug, Deserialize, ToSchema)]
#[serde(try_from = "String")]
#[schema(value_type = String, min_length = 1, max_length = 100, example = "Tavi")]
pub(crate) struct Name(pub(crate) String);

impl TryFrom<String> for Name {
    type Error = &'static str;

    fn try_from(name: String) -> Result<Self, Self::Error> {
        let name = name.trim();
        match name.chars().count() {
            1..=100 => Ok(Self(name.to_owned())),
            _ => Err("a name has to have from 1 to 100 characters"),
        }
    }
}

/// A name for signing in.
#[derive(Debug, Deserialize, ToSchema)]
#[serde(try_from = "String")]
#[schema(value_type = String, min_length = 1, max_length = 100, example = "tavi")]
pub(crate) struct Login(pub(crate) String);

impl TryFrom<String> for Login {
    type Error = &'static str;

    fn try_from(login: String) -> Result<Self, Self::Error> {
        if is_login(&login) {
            Ok(Self(login))
        } else {
            Err("a login has to have from 1 to 100 characters and no spaces around it")
        }
    }
}

/// Whether an account can have this login: from 1 to 100 characters, without spaces
/// around them.
#[must_use]
pub fn is_login(login: &str) -> bool {
    login.trim() == login && (1..=100).contains(&login.chars().count())
}

/// What a library or an edition holds.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, ToSchema)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Kind {
    Comic,
    Ebook,
    Audiobook,
    Magazine,
    Podcast,
}

impl From<Kind> for bayun_domain::Kind {
    fn from(kind: Kind) -> Self {
        match kind {
            Kind::Comic => Self::Comic,
            Kind::Ebook => Self::Ebook,
            Kind::Audiobook => Self::Audiobook,
            Kind::Magazine => Self::Magazine,
            Kind::Podcast => Self::Podcast,
        }
    }
}

impl From<bayun_domain::Kind> for Kind {
    fn from(kind: bayun_domain::Kind) -> Self {
        use bayun_domain::Kind as Stored;
        match kind {
            Stored::Comic => Self::Comic,
            Stored::Ebook => Self::Ebook,
            Stored::Audiobook => Self::Audiobook,
            Stored::Magazine => Self::Magazine,
            Stored::Podcast => Self::Podcast,
        }
    }
}

/// Reads a field of `PATCH` that can be left out but not cleared, so `null` is wrong
/// (ADR-0071).
pub(crate) fn not_null<'de, D, T>(deserializer: D) -> Result<Option<T>, D::Error>
where
    D: Deserializer<'de>,
    T: Deserialize<'de>,
{
    T::deserialize(deserializer).map(Some)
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
        assert!(serde_json::from_value::<Name>(json!(" ")).is_err());
    }
}
