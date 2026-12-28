// SPDX-License-Identifier: AGPL-3.0-only

//! The token in a cookie, for the web app only (ADR-0083).

use axum::http::{HeaderMap, HeaderName, HeaderValue, Method, header};

use crate::problem::Problem;

/// The browser accepts and sends the first one only over HTTPS. This is also how the
/// server knows that a cookie it renews has to stay secure.
const SECURE: &str = "__Secure-bayun-token";
const PLAIN: &str = "bayun-token";

/// 400 days, the longest that Chrome allows.
const LIFETIME_S: u32 = 400 * 24 * 60 * 60;

/// A page of another address can't send it, because the browser first asks this server
/// for permission and never gets it.
const FROM_OUR_APP: &str = "x-bayun-app";

/// A token that came in a cookie.
pub(crate) struct TokenCookie {
    name: &'static str,
    pub(crate) token: String,
}

impl TokenCookie {
    /// A cookie for a new device. A browser names the page in `Origin` of every `POST`.
    pub(crate) fn new(headers: &HeaderMap, token: String) -> Self {
        let origin = headers.get(header::ORIGIN).map(HeaderValue::as_bytes);
        let is_secure = origin.is_some_and(|origin| origin.starts_with(b"https://"));
        let name = if is_secure { SECURE } else { PLAIN };
        Self { name, token }
    }

    /// The cookie of a request. `Authorization` is more important, also a wrong one.
    pub(crate) fn read(headers: &HeaderMap) -> Option<Self> {
        if headers.contains_key(header::AUTHORIZATION) {
            return None;
        }
        [SECURE, PLAIN].into_iter().find_map(|name| {
            let lines = headers.get_all(header::COOKIE).iter();
            let mut cookies = lines.flat_map(|line| line.to_str().unwrap_or_default().split(';'));
            let token = cookies.find_map(|cookie| {
                let (key, value) = cookie.trim().split_once('=')?;
                (key == name).then(|| value.to_owned())
            })?;
            Some(Self { name, token })
        })
    }

    /// Refuses a change that a page of another address could have sent. Browsers add
    /// the cookie also for a page on another port of the same address.
    pub(crate) fn check_sender(method: &Method, headers: &HeaderMap) -> Result<(), Problem> {
        let only_reads = matches!(*method, Method::GET | Method::HEAD);
        if only_reads || headers.contains_key(FROM_OUR_APP) {
            Ok(())
        } else {
            Err(Problem::invalid_request("X-Bayun-App: it is missing"))
        }
    }

    /// The header that saves the cookie for the longest time.
    pub(crate) fn save(&self) -> (HeaderName, String) {
        self.header(&self.token, LIFETIME_S)
    }

    /// The header that deletes the cookie.
    pub(crate) fn delete(&self) -> (HeaderName, String) {
        self.header("", 0)
    }

    fn header(&self, value: &str, lifetime: u32) -> (HeaderName, String) {
        let name = self.name;
        let secure = if name == SECURE { "; Secure" } else { "" };
        let cookie = format!(
            "{name}={value}; Path=/api; Max-Age={lifetime}; HttpOnly; SameSite=Strict{secure}"
        );
        (header::SET_COOKIE, cookie)
    }
}
