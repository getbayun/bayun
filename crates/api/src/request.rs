// SPDX-License-Identifier: AGPL-3.0-only

//! What handlers take from a request. Everything wrong becomes a [`Problem`].

use std::{
    net::{IpAddr, SocketAddr},
    sync::Arc,
};

use axum::{
    extract::{ConnectInfo, FromRequest, FromRequestParts, Request},
    http::{HeaderMap, header, request::Parts},
};
use bayun_storage::{ProfileId, SignedIn};
use serde::de::DeserializeOwned;

use crate::{App, cookie::TokenCookie, problem::Problem, secrets::hash_secret, values::Id};

/// The parameters after `?`. An unknown name is a problem only when `T` has
/// `#[serde(deny_unknown_fields)]`, which ADR-0071 requires.
pub(crate) struct Query<T>(pub(crate) T);

impl<T: DeserializeOwned, S: Send + Sync> FromRequestParts<S> for Query<T> {
    type Rejection = Problem;

    async fn from_request_parts(parts: &mut Parts, state: &S) -> Result<Self, Problem> {
        axum::extract::Query::from_request_parts(parts, state)
            .await
            .map(|axum::extract::Query(parameters)| Self(parameters))
            .map_err(|error| Problem::invalid_request(error.body_text()))
    }
}

/// The body. `T` also needs `#[serde(deny_unknown_fields)]`.
pub(crate) struct Json<T>(pub(crate) T);

impl<T: DeserializeOwned, S: Send + Sync> FromRequest<S> for Json<T> {
    type Rejection = Problem;

    async fn from_request(request: Request, state: &S) -> Result<Self, Problem> {
        axum::Json::from_request(request, state)
            .await
            .map(|axum::Json(body)| Self(body))
            .map_err(|error| Problem::invalid_request(error.body_text()))
    }
}

/// The only ID in the address. One that can't exist is simply not found.
pub(crate) struct PathId(pub(crate) i64);

impl<S: Send + Sync> FromRequestParts<S> for PathId {
    type Rejection = Problem;

    async fn from_request_parts(parts: &mut Parts, state: &S) -> Result<Self, Problem> {
        axum::extract::Path::from_request_parts(parts, state)
            .await
            .map(|axum::extract::Path(Id(id))| Self(id))
            .map_err(|_| Problem::not_found())
    }
}

/// The account and device behind the token.
pub(crate) struct Account(pub(crate) SignedIn);

impl FromRequestParts<Arc<App>> for Account {
    type Rejection = Problem;

    async fn from_request_parts(parts: &mut Parts, app: &Arc<App>) -> Result<Self, Problem> {
        let headers = &parts.headers;
        let cookie = TokenCookie::read(headers);
        if cookie.is_some() {
            TokenCookie::check_sender(&parts.method, headers)?;
        }
        let token = cookie.as_ref().map(|cookie| &*cookie.token);
        let token = token.or_else(|| bearer_token(headers));
        let token = token.ok_or_else(Problem::unauthorized)?;
        let signed_in = app.database.signed_in(&hash_secret(token)).await?;
        signed_in.map(Self).ok_or_else(Problem::unauthorized)
    }
}

/// An account whose device isn't limited to one profile. Only such a device can
/// connect others, because they could get more access than it has.
pub(crate) struct WholeAccount(pub(crate) SignedIn);

impl FromRequestParts<Arc<App>> for WholeAccount {
    type Rejection = Problem;

    async fn from_request_parts(parts: &mut Parts, app: &Arc<App>) -> Result<Self, Problem> {
        let Account(signed_in) = Account::from_request_parts(parts, app).await?;
        match signed_in.profile {
            None => Ok(Self(signed_in)),
            Some(_) => Err(Problem::forbidden()),
        }
    }
}

/// An administrator (ADR-0033) on a device that isn't limited to one profile.
pub(crate) struct Administrator;

impl FromRequestParts<Arc<App>> for Administrator {
    type Rejection = Problem;

    async fn from_request_parts(parts: &mut Parts, app: &Arc<App>) -> Result<Self, Problem> {
        let WholeAccount(account) = WholeAccount::from_request_parts(parts, app).await?;
        account
            .is_admin
            .then_some(Self)
            .ok_or_else(Problem::forbidden)
    }
}

/// The person who reads (ADR-0032). Everything from a library is shown for a profile.
///
/// A device limited to one profile doesn't have to name it and can't choose another.
/// Every other device names a profile of its account in `X-Profile-Id`.
pub(crate) struct Profile(pub(crate) ProfileId);

impl FromRequestParts<Arc<App>> for Profile {
    type Rejection = Problem;

    async fn from_request_parts(parts: &mut Parts, app: &Arc<App>) -> Result<Self, Problem> {
        let Account(account) = Account::from_request_parts(parts, app).await?;
        let mut lines = parts.headers.get_all("x-profile-id").iter();
        let named = match (lines.next(), lines.next()) {
            (None, _) => None,
            (Some(line), None) => {
                let id = line.to_str().ok().and_then(|id| id.parse().ok());
                Some(ProfileId(id.ok_or_else(no_profile)?))
            }
            (Some(_), Some(_)) => return Err(no_profile()),
        };
        match (account.profile, named) {
            (Some(only), None) => Ok(Self(only)),
            (Some(only), Some(named)) if only == named => Ok(Self(only)),
            (Some(_), Some(_)) => Err(Problem::forbidden()),
            (None, None) => Err(Problem::invalid_request("X-Profile-Id: it is missing")),
            (None, Some(named)) => app
                .database
                .has_profile(account.user, named)
                .await?
                .then_some(Self(named))
                .ok_or_else(no_profile),
        }
    }
}

/// The same for a profile that doesn't exist and one of another account.
fn no_profile() -> Problem {
    Problem::invalid_request("X-Profile-Id: the account has no such profile")
}

/// The address of the client, also behind a trusted proxy.
pub(crate) struct Client(pub(crate) IpAddr);

impl FromRequestParts<Arc<App>> for Client {
    type Rejection = Problem;

    async fn from_request_parts(parts: &mut Parts, app: &Arc<App>) -> Result<Self, Problem> {
        let ConnectInfo(peer) = ConnectInfo::<SocketAddr>::from_request_parts(parts, app)
            .await
            .map_err(|error| Problem::internal(&error))?;
        Ok(Self(client(
            peer.ip(),
            &parts.headers,
            &app.trusted_proxies,
        )))
    }
}

fn bearer_token(headers: &HeaderMap) -> Option<&str> {
    let value = headers.get(header::AUTHORIZATION)?.to_str().ok()?;
    let (scheme, token) = value.split_once(' ')?;
    scheme.eq_ignore_ascii_case("bearer").then(|| token.trim())
}

/// Every proxy adds the address it was called from at the end of `X-Forwarded-For`.
/// Anyone can write the beginning, so it is read from the end and only as long as the
/// address before was a trusted proxy.
fn client(peer: IpAddr, headers: &HeaderMap, trusted: &[IpAddr]) -> IpAddr {
    let lines = headers.get_all("x-forwarded-for").iter().rev();
    let mut hops = lines.flat_map(|line| line.to_str().unwrap_or_default().rsplit(','));
    let mut client = peer.to_canonical();
    while trusted.contains(&client) {
        match hops.next().map(|hop| hop.trim().parse::<IpAddr>()) {
            Some(Ok(hop)) => client = hop.to_canonical(),
            _ => break,
        }
    }
    client
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_trusted_proxies_name_the_client() {
        let proxy = "10.0.0.1".parse().unwrap();
        let inner = "10.0.0.2".parse().unwrap();
        for (peer, lines, expected) in [
            ("203.0.113.5", &["1.1.1.1"][..], "203.0.113.5"),
            ("10.0.0.1", &["1.1.1.1, 203.0.113.5"], "203.0.113.5"),
            ("::ffff:10.0.0.1", &["203.0.113.5"], "203.0.113.5"),
            (
                "10.0.0.1",
                &["1.1.1.1", "203.0.113.5, 10.0.0.2"],
                "203.0.113.5",
            ),
            ("10.0.0.1", &["1.1.1.1, nonsense"], "10.0.0.1"),
            ("10.0.0.1", &[], "10.0.0.1"),
        ] {
            let mut headers = HeaderMap::new();
            for line in lines {
                headers.append("x-forwarded-for", line.parse().unwrap());
            }
            let found = client(peer.parse().unwrap(), &headers, &[proxy, inner]);
            assert_eq!(found.to_string(), expected, "{peer} {lines:?}");
        }
    }
}
