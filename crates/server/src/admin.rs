// SPDX-License-Identifier: AGPL-3.0-only

//! Commands for administrators' accounts (ADR-0072).

use std::io::{self, IsTerminal, Write};

use axum::http::Uri;
use bayun_api::{NewCode, PasswordError, hash_password, is_login};
use bayun_storage::{Database, ProfileId, UnixMillis, UserId};
use jiff::Timestamp;

/// The name on the list of devices. Mihon is the only app that connects with a link so far.
const DEVICE_NAME: &str = "Mihon";

/// What to do with an account.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Action<'a> {
    Create,
    ResetPassword,
    /// Makes a link that connects a device to the server at this address, for the profile
    /// with this name.
    Pair(&'a str, Option<&'a str>),
}

/// Why a command failed.
#[derive(Debug, thiserror::Error)]
pub(crate) enum AdminError {
    #[error("the login has to have from 1 to 100 characters and no spaces around it")]
    Login,
    #[error("can't read the password")]
    Read(#[source] io::Error),
    #[error("the passwords are different")]
    Different,
    #[error(transparent)]
    Password(#[from] PasswordError),
    #[error("there is no account {0}")]
    NoAccount(String),
    #[error("the address has to look like https://bayun.example.org or http://192.168.1.10:7296")]
    Address,
    #[error("the account has no profile {0}")]
    NoProfile(String),
    #[error("add the name of the profile that will read: {0}")]
    ManyProfiles(String),
    #[error("the system gives no random numbers")]
    Random(#[source] io::Error),
    #[error("can't save the account")]
    Database(#[from] bayun_storage::Error),
}

pub(crate) async fn run(
    database: &Database,
    action: Action<'_>,
    login: &str,
) -> Result<(), AdminError> {
    if !is_login(login) {
        return Err(AdminError::Login);
    }
    let done = match action {
        Action::Create => {
            let hash = hash_password(&read_password()?)?;
            database.add_admin(login, &hash, login).await?;
            format!("Created the administrator {login}")
        }
        Action::ResetPassword => {
            let hash = hash_password(&read_password()?)?;
            if !database.set_password_hash(login, &hash).await? {
                return Err(AdminError::NoAccount(login.into()));
            }
            format!("Changed the password of {login}")
        }
        Action::Pair(address, profile) => {
            let link = pair(database, login, address, profile).await?;
            format!("Paste this link in Mihon within 10 minutes. It works once:\n{link}")
        }
    };
    // The change is saved, so a closed output isn't a failure.
    let _ = writeln!(io::stdout(), "{done}");
    Ok(())
}

/// Makes a link such as `https://bayun.example.org/connect#K7QP-2M9X` (ADR-0012).
async fn pair(
    database: &Database,
    login: &str,
    address: &str,
    profile: Option<&str>,
) -> Result<String, AdminError> {
    let origin = origin(address).ok_or(AdminError::Address)?;
    let Some((user, _)) = database.password_hash(login).await? else {
        return Err(AdminError::NoAccount(login.into()));
    };
    let profile = find_profile(database, user, profile).await?;
    let now = UnixMillis(Timestamp::now().as_millisecond());
    let new = NewCode::generate(now).map_err(|error| AdminError::Random(error.into()))?;
    let is_saved = database
        .add_pairing_code(
            user,
            Some(profile),
            DEVICE_NAME,
            &new.hash,
            now,
            new.expires_at,
        )
        .await?;
    // Someone can delete the profile in the meantime.
    if !is_saved {
        return Err(AdminError::NoAccount(login.into()));
    }
    Ok(format!("{origin}/connect#{}", new.code))
}

/// The address without a slash at the end, or nothing when it isn't one of a server.
fn origin(address: &str) -> Option<String> {
    let uri: Uri = address.parse().ok()?;
    let scheme = uri.scheme_str()?;
    let authority = uri.authority()?.as_str();
    let is_server = matches!(scheme, "http" | "https")
        && uri.path_and_query().is_none_or(|path| path == "/")
        && !authority.contains('@')
        && !address.contains('#');
    is_server.then(|| format!("{scheme}://{authority}"))
}

/// The profile with this name, or the only one of the account.
async fn find_profile(
    database: &Database,
    user: UserId,
    name: Option<&str>,
) -> Result<ProfileId, AdminError> {
    let profiles = database.profiles(user, None, u32::MAX).await?;
    match (name, &profiles[..]) {
        (None, [only]) => Ok(only.id),
        (None, _) => {
            let names: Vec<_> = profiles.into_iter().map(|profile| profile.name).collect();
            Err(AdminError::ManyProfiles(names.join(", ")))
        }
        (Some(name), _) => profiles
            .iter()
            .find(|profile| profile.name == name)
            .map(|profile| profile.id)
            .ok_or_else(|| AdminError::NoProfile(name.into())),
    }
}

/// Asks twice in a terminal. Otherwise reads one line, for scripts.
fn read_password() -> Result<String, AdminError> {
    if io::stdin().is_terminal() {
        let password = rpassword::prompt_password("Password: ").map_err(AdminError::Read)?;
        let again = rpassword::prompt_password("Repeat it: ").map_err(AdminError::Read)?;
        return (password == again)
            .then_some(password)
            .ok_or(AdminError::Different);
    }
    let mut line = String::new();
    io::stdin().read_line(&mut line).map_err(AdminError::Read)?;
    Ok(line.trim_end_matches(['\r', '\n']).to_owned())
}

#[cfg(test)]
mod tests {
    use super::origin;

    #[test]
    fn a_link_needs_the_address_of_a_server() {
        for (address, expected) in [
            ("https://bayun.example.org", "https://bayun.example.org"),
            ("http://192.168.1.10:7296/", "http://192.168.1.10:7296"),
        ] {
            assert_eq!(origin(address).as_deref(), Some(expected));
        }
        for address in [
            "bayun.example.org",
            "192.168.1.10:7296",
            "ftp://bayun.example.org",
            "https://tavi@bayun.example.org",
            "https://bayun.example.org/connect",
            "https://bayun.example.org/#K7QP-2M9X",
            "",
        ] {
            assert_eq!(origin(address), None, "{address}");
        }
    }
}
