// SPDX-License-Identifier: AGPL-3.0-only

use std::fmt::{self, Display, Formatter};

use serde::{Deserialize, Serialize, de::DeserializeOwned};
use utoipa::{
    IntoParams, ToSchema,
    openapi::{Array, Ref},
};

use crate::values::Id;

/// A part of a list. Every list has this shape.
#[derive(Debug, Serialize, ToSchema)]
pub(crate) struct Page<T: ToSchema> {
    /// The items of this part.
    #[schema(schema_with = references::<T>)]
    pub(crate) items: Vec<T>,
    /// Sent back as `cursor`, it gives the next part. `null` at the end.
    #[schema(required)]
    pub(crate) next_cursor: Option<String>,
}

impl<T: ToSchema> Page<T> {
    /// Makes a part from items read with one more than `limit`, which shows whether
    /// there is a next part.
    pub(crate) fn new(items: Vec<T>, limit: Limit, cursor: impl Fn(&T) -> String) -> Self {
        Self::from_rows(items, limit, cursor)
    }

    /// The same, when the cursor needs something that isn't sent.
    pub(crate) fn from_rows<R: Into<T>>(
        mut rows: Vec<R>,
        limit: Limit,
        cursor: impl Fn(&R) -> String,
    ) -> Self {
        let limit = limit.0 as usize;
        let has_next = rows.len() > limit;
        rows.truncate(limit);
        let next_cursor = rows.last().filter(|_| has_next).map(cursor);
        let items = rows.into_iter().map(Into::into).collect();
        Self { items, next_cursor }
    }
}

/// A place in a list that isn't sorted by ID: everything it is sorted by, as JSON. The
/// next part stays right when the item at this place changes or is gone.
#[derive(Debug, Deserialize)]
#[serde(try_from = "String", bound = "T: DeserializeOwned")]
pub(crate) struct Cursor<T>(pub(crate) T);

impl<T: DeserializeOwned> TryFrom<String> for Cursor<T> {
    type Error = &'static str;

    fn try_from(text: String) -> Result<Self, Self::Error> {
        let place = serde_json::from_str(&text);
        place.map(Self).map_err(|_| "not a cursor of this list")
    }
}

impl<T: Serialize> Display for Cursor<T> {
    fn fmt(&self, formatter: &mut Formatter<'_>) -> fmt::Result {
        let text = serde_json::to_string(&self.0).map_err(|_| fmt::Error)?;
        formatter.write_str(&text)
    }
}

/// Refers to the schema of the items instead of repeating it in every list.
fn references<T: ToSchema>() -> Array {
    Array::new(Ref::from_schema_name(T::name()))
}

/// Which part of a list to send.
#[derive(Deserialize, IntoParams)]
#[serde(deny_unknown_fields)]
#[into_params(parameter_in = Query)]
pub(crate) struct Part {
    /// The largest number of items to send.
    #[serde(default)]
    #[param(inline, required = false)]
    pub(crate) limit: Limit,
    /// `next_cursor` from the previous part.
    #[param(value_type = Option<String>)]
    pub(crate) cursor: Option<Id>,
}

/// The largest number of items in one part of a list.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, ToSchema)]
#[serde(try_from = "u32")]
#[schema(minimum = 1, maximum = 200, default = 50)]
pub(crate) struct Limit(pub(crate) u32);

impl Default for Limit {
    fn default() -> Self {
        Self(50)
    }
}

impl TryFrom<u32> for Limit {
    type Error = &'static str;

    fn try_from(limit: u32) -> Result<Self, Self::Error> {
        match limit {
            1..=200 => Ok(Self(limit)),
            _ => Err("has to be from 1 to 200"),
        }
    }
}

#[cfg(test)]
mod tests {
    use axum::{
        Json, Router,
        http::{Method, StatusCode},
        routing::get,
    };
    use serde_json::json;

    use super::*;
    use crate::{request::Query, tests::send};

    #[derive(Deserialize)]
    #[serde(deny_unknown_fields)]
    struct Parameters {
        #[serde(default)]
        limit: Limit,
        cursor: Option<String>,
    }

    fn router() -> Router {
        Router::new().route(
            "/",
            get(async |Query(parameters): Query<Parameters>| {
                Json(Page {
                    items: vec![parameters.limit.0],
                    next_cursor: parameters.cursor,
                })
            }),
        )
    }

    #[tokio::test]
    async fn a_list_has_items_and_a_cursor() {
        for (uri, expected) in [
            ("/", json!({"items": [50], "next_cursor": null})),
            (
                "/?limit=200&cursor=a",
                json!({"items": [200], "next_cursor": "a"}),
            ),
        ] {
            let (status, _, body) = send(router(), Method::GET, uri).await;
            assert_eq!((status, body), (StatusCode::OK, expected));
        }
    }

    #[tokio::test]
    async fn wrong_parameters_are_a_problem() {
        for (query, name) in [
            ("limit=0", "limit"),
            ("limit=201", "limit"),
            ("limit=ten", "limit"),
            ("colour=10", "colour"),
        ] {
            let (status, content_type, body) =
                send(router(), Method::GET, &format!("/?{query}")).await;
            assert_eq!(status, StatusCode::BAD_REQUEST, "{query}");
            assert_eq!(content_type, "application/problem+json");
            let detail = body["detail"].as_str().unwrap();
            assert!(detail.contains(name), "{detail}");
        }
    }
}
