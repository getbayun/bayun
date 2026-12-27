// SPDX-License-Identifier: AGPL-3.0-only

use bayun_storage::UnixMillis;
use jiff::Timestamp;
use serde::{Deserialize, Deserializer, Serialize, Serializer, ser};
use utoipa::ToSchema;

use crate::problem::Problem;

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
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, ToSchema)]
#[serde(try_from = "String")]
#[schema(value_type = String, format = DateTime, example = "2026-12-27T01:55:08.123Z")]
pub(crate) struct Moment(pub(crate) UnixMillis);

impl Moment {
    pub(crate) fn now() -> Self {
        Self(UnixMillis(Timestamp::now().as_millisecond()))
    }

    /// The same moment, or now when it is a little ahead, because clocks differ. One that
    /// is far ahead is a problem with `field` (ADR-0077).
    pub(crate) fn not_ahead(self, field: &str) -> Result<Self, Problem> {
        const TOLERANCE: i64 = 5 * 60 * 1000;
        let now = Self::now();
        if self.0.0 > now.0.0 + TOLERANCE {
            let detail = format!("{field}: it is more than 5 minutes ahead of the server");
            return Err(Problem::invalid_request(detail));
        }
        Ok(Self(self.0.min(now.0)))
    }
}

impl TryFrom<String> for Moment {
    type Error = &'static str;

    fn try_from(text: String) -> Result<Self, Self::Error> {
        let moment: Timestamp = text
            .parse()
            .map_err(|_| "a time has to look like 2026-12-27T01:55:08.123Z")?;
        Ok(Self(UnixMillis(moment.as_millisecond())))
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

/// A title or another short text.
#[derive(Debug, Deserialize, ToSchema)]
#[serde(try_from = "String")]
#[schema(value_type = String, min_length = 1, max_length = 500, example = "Senvar")]
pub(crate) struct Title(pub(crate) String);

impl TryFrom<String> for Title {
    type Error = &'static str;

    fn try_from(title: String) -> Result<Self, Self::Error> {
        let title = title.trim();
        match title.chars().count() {
            1..=500 => Ok(Self(title.to_owned())),
            _ => Err("has to have from 1 to 500 characters"),
        }
    }
}

/// A language as a BCP 47 tag, which can also hold the script.
#[derive(Debug, Deserialize, ToSchema)]
#[serde(try_from = "String")]
#[schema(value_type = String, max_length = 35, pattern = "^[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*$", example = "ja-Latn")]
pub(crate) struct LanguageTag(pub(crate) String);

impl TryFrom<String> for LanguageTag {
    type Error = &'static str;

    /// Checks only the shape, because the list of languages grows.
    fn try_from(tag: String) -> Result<Self, Self::Error> {
        let mut parts = tag.split('-');
        let language = parts.next().unwrap_or_default();
        let is_right = (2..=8).contains(&language.len())
            && language.bytes().all(|byte| byte.is_ascii_alphabetic())
            && parts.all(|part| {
                (1..=8).contains(&part.len())
                    && part.bytes().all(|byte| byte.is_ascii_alphanumeric())
            });
        if is_right && tag.len() <= 35 {
            Ok(Self(tag))
        } else {
            Err("a language has to look like en or ja-Latn")
        }
    }
}

/// What a number in a series counts.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, ToSchema)]
#[serde(rename_all = "snake_case")]
pub(crate) enum NumberUnit {
    Volume,
    Chapter,
}

impl From<bayun_domain::CoverageUnit> for NumberUnit {
    fn from(unit: bayun_domain::CoverageUnit) -> Self {
        match unit {
            bayun_domain::CoverageUnit::Volume => Self::Volume,
            bayun_domain::CoverageUnit::Chapter => Self::Chapter,
        }
    }
}

impl From<NumberUnit> for bayun_domain::CoverageUnit {
    fn from(unit: NumberUnit) -> Self {
        match unit {
            NumberUnit::Volume => Self::Volume,
            NumberUnit::Chapter => Self::Chapter,
        }
    }
}

/// A date of publication, which can be only a year or a month (ADR-0071).
#[derive(Debug, Deserialize, ToSchema)]
#[serde(try_from = "String")]
#[schema(value_type = String, pattern = "^[0-9]{4}(-[0-9]{2}(-[0-9]{2})?)?$", example = "2026-05")]
pub(crate) struct PublicationDate(pub(crate) String);

impl TryFrom<String> for PublicationDate {
    type Error = &'static str;

    fn try_from(text: String) -> Result<Self, Self::Error> {
        let has_shape = text.bytes().enumerate().all(|(index, byte)| match index {
            4 | 7 => byte == b'-',
            _ => byte.is_ascii_digit(),
        });
        let whole = match text.len() {
            4 => format!("{text}-01-01"),
            7 => format!("{text}-01"),
            _ => text.clone(),
        };
        if has_shape && whole.len() == 10 && whole.parse::<jiff::civil::Date>().is_ok() {
            Ok(Self(text))
        } else {
            Err("a date has to look like 2026, 2026-05 or 2026-05-14")
        }
    }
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

/// Reads a field of `PATCH` where `null` clears the value. The outer nothing means that
/// it was left out.
#[expect(clippy::option_option, reason = "null and a missing field differ")]
pub(crate) fn nullable<'de, D, T>(deserializer: D) -> Result<Option<Option<T>>, D::Error>
where
    D: Deserializer<'de>,
    T: Deserialize<'de>,
{
    Option::deserialize(deserializer).map(Some)
}

/// A part of every day.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, ToSchema)]
#[serde(deny_unknown_fields, try_from = "TimesOfDay")]
pub(crate) struct QuietHours {
    /// When they start.
    from: TimeOfDay,
    /// When they end. An earlier time than `from` is on the next day.
    to: TimeOfDay,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct TimesOfDay {
    from: TimeOfDay,
    to: TimeOfDay,
}

impl TryFrom<TimesOfDay> for QuietHours {
    type Error = &'static str;

    fn try_from(TimesOfDay { from, to }: TimesOfDay) -> Result<Self, Self::Error> {
        if from == to {
            return Err("quiet hours can't start and end at the same time");
        }
        Ok(Self { from, to })
    }
}

impl From<bayun_domain::QuietHours> for QuietHours {
    fn from(hours: bayun_domain::QuietHours) -> Self {
        Self {
            from: TimeOfDay(hours.from()),
            to: TimeOfDay(hours.to()),
        }
    }
}

impl QuietHours {
    pub(crate) fn stored(self) -> Option<bayun_domain::QuietHours> {
        bayun_domain::QuietHours::new(self.from.0, self.to.0)
    }
}

/// A time of day in the time zone of the server, in minutes.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, ToSchema)]
#[serde(try_from = "String")]
#[schema(value_type = String, pattern = "^([01][0-9]|2[0-3]):[0-5][0-9]$", example = "02:00")]
pub(crate) struct TimeOfDay(u16);

impl TryFrom<String> for TimeOfDay {
    type Error = &'static str;

    fn try_from(text: String) -> Result<Self, Self::Error> {
        let part = |part: &str, limit| {
            let is_right = part.len() == 2 && part.bytes().all(|byte| byte.is_ascii_digit());
            let number = part.parse::<u16>().ok().filter(|_| is_right);
            number.filter(|number| *number < limit)
        };
        let time = text
            .split_once(':')
            .and_then(|(hour, minute)| Some(Self(part(hour, 24)? * 60 + part(minute, 60)?)));
        time.ok_or("a time has to look like 02:00")
    }
}

impl Serialize for TimeOfDay {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.collect_str(&format_args!("{:02}:{:02}", self.0 / 60, self.0 % 60))
    }
}

/// Minutes between full scans of a library.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, ToSchema)]
#[serde(try_from = "u32")]
#[schema(value_type = u32, minimum = 1, maximum = 525_600, example = 1440)]
pub(crate) struct ScanInterval(pub(crate) u32);

impl TryFrom<u32> for ScanInterval {
    type Error = &'static str;

    fn try_from(minutes: u32) -> Result<Self, Self::Error> {
        match minutes {
            1..=525_600 => Ok(Self(minutes)),
            _ => Err("the interval has to be from a minute to a year"),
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
        assert!(serde_json::from_value::<Name>(json!(" ")).is_err());

        for (tag, is_right) in [
            ("en", true),
            ("ja-Latn", true),
            ("", false),
            ("e", false),
            ("ja-", false),
            ("ja_Latn", false),
            ("japanese language", false),
        ] {
            let read = serde_json::from_value::<LanguageTag>(json!(tag));
            assert_eq!(read.is_ok(), is_right, "{tag}");
        }

        for (date, is_right) in [
            ("2026", true),
            ("2026-05", true),
            ("2024-02-29", true),
            ("2026-02-29", false),
            ("2026-13", false),
            ("2026-5", false),
            ("20260514", false),
            ("2026/05/14", false),
            ("May 2026", false),
            ("", false),
        ] {
            let read = serde_json::from_value::<PublicationDate>(json!(date));
            assert_eq!(read.is_ok(), is_right, "{date}");
        }

        let hours = json!({"from": "22:05", "to": "06:00"});
        let read = serde_json::from_value::<QuietHours>(hours.clone()).unwrap();
        assert_eq!(json!(read), hours);
        for wrong in ["24:00", "02:60", "2:00", "+2:00", "0200", "22:05"] {
            let hours = json!({"from": "22:05", "to": wrong});
            assert!(
                serde_json::from_value::<QuietHours>(hours).is_err(),
                "{wrong}"
            );
        }
    }
}
