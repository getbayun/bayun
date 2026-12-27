// SPDX-License-Identifier: AGPL-3.0-only

//! Commands for administrators' accounts (ADR-0072).

use std::io::{self, IsTerminal, Write};

use bayun_api::{PasswordError, hash_password, is_login};
use bayun_storage::Database;

/// What to do with an account.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Action {
    Create,
    ResetPassword,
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
    #[error("can't save the account")]
    Database(#[from] bayun_storage::Error),
}

pub(crate) async fn run(
    database: &Database,
    action: Action,
    login: &str,
) -> Result<(), AdminError> {
    if !is_login(login) {
        return Err(AdminError::Login);
    }
    let hash = hash_password(&read_password()?)?;
    let done = match action {
        Action::Create => {
            database.add_admin(login, &hash, login).await?;
            "Created the administrator"
        }
        Action::ResetPassword => {
            if !database.set_password_hash(login, &hash).await? {
                return Err(AdminError::NoAccount(login.into()));
            }
            "Changed the password of"
        }
    };
    // The account is saved, so a closed output isn't a failure.
    let _ = writeln!(io::stdout(), "{done} {login}");
    Ok(())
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
