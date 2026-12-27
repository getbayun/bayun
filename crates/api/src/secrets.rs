// SPDX-License-Identifier: AGPL-3.0-only

use argon2::{
    Argon2,
    password_hash::{self, PasswordHasher, PasswordVerifier, phc::PasswordHash},
};

const MIN_PASSWORD_LENGTH: usize = 8;

/// Letters and digits that are hard to mix up: no I, L, O or U.
const CODE_ALPHABET: &[u8; 32] = b"0123456789ABCDEFGHJKMNPQRSTVWXYZ";

/// Checked when an account doesn't exist, so that the answer takes as long as for a
/// wrong password and doesn't reveal who has an account.
const NO_ACCOUNT: &str = "$argon2id$v=19$m=19456,t=2,p=1$AAAAAAAAAAAAAAAAAAAAAA$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";

/// Why a password can't be used.
#[derive(Debug, thiserror::Error)]
#[non_exhaustive]
pub enum PasswordError {
    /// It is too easy to guess.
    #[error("the password has to have at least {MIN_PASSWORD_LENGTH} characters")]
    TooShort,
    /// The system gave no random numbers.
    #[error("the password can't be hashed")]
    Hash(#[from] password_hash::Error),
}

/// Hashes a password with Argon2id (ADR-0012).
///
/// # Errors
///
/// When the password is too short or the system gives no random numbers.
pub fn hash_password(password: &str) -> Result<String, PasswordError> {
    if password.chars().count() < MIN_PASSWORD_LENGTH {
        return Err(PasswordError::TooShort);
    }
    let hash: PasswordHash = Argon2::default().hash_password(password.as_bytes())?;
    Ok(hash.to_string())
}

/// Checks a password. Without a hash, it takes the same time and is always wrong.
pub(crate) fn is_password(
    password: &str,
    hash: Option<&str>,
) -> Result<bool, password_hash::Error> {
    let stored = PasswordHash::new(hash.unwrap_or(NO_ACCOUNT))?;
    match Argon2::default().verify_password(password.as_bytes(), &stored) {
        Ok(()) => Ok(hash.is_some()),
        Err(password_hash::Error::PasswordInvalid) => Ok(false),
        Err(error) => Err(error),
    }
}

/// A new device token.
pub(crate) fn new_token() -> Result<String, getrandom::Error> {
    let mut bytes = [0; 32];
    getrandom::fill(&mut bytes)?;
    Ok(blake3::Hash::from_bytes(bytes).to_hex().to_string())
}

/// A new code that a person can type, such as `K7QP-2M9X`.
pub(crate) fn new_code() -> Result<String, getrandom::Error> {
    let mut bytes = [0; 8];
    getrandom::fill(&mut bytes)?;
    let mut code: String = bytes
        .iter()
        .map(|byte| char::from(CODE_ALPHABET[usize::from(byte % 32)]))
        .collect();
    code.insert(4, '-');
    Ok(code)
}

/// The hash of a code, however a person typed it.
pub(crate) fn hash_code(code: &str) -> String {
    let code: String = code
        .chars()
        .filter(char::is_ascii_alphanumeric)
        .map(|letter| match letter.to_ascii_uppercase() {
            'O' => '0',
            'I' | 'L' => '1',
            other => other,
        })
        .collect();
    hash_secret(&code)
}

/// The hash of a token. A fast one is enough, because nobody can guess 32 random bytes.
pub(crate) fn hash_secret(secret: &str) -> String {
    blake3::hash(secret.as_bytes()).to_hex().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn passwords_are_checked() {
        assert!(matches!(
            hash_password("1234567"),
            Err(PasswordError::TooShort)
        ));
        let hash = hash_password("zażółć gęślą").unwrap();
        assert!(is_password("zażółć gęślą", Some(&hash)).unwrap());
        assert!(!is_password("zażółć jaźń", Some(&hash)).unwrap());
        assert!(!is_password("zażółć gęślą", None).unwrap());

        // The same settings take the same time.
        let settings = |hash: &str| {
            hash.split('$')
                .take(4)
                .map(str::to_owned)
                .collect::<Vec<_>>()
        };
        assert_eq!(settings(&hash), settings(NO_ACCOUNT));
    }

    #[test]
    fn codes_can_be_typed_carelessly() {
        let code = new_code().unwrap();
        assert_eq!(code.len(), 9);
        assert_eq!(
            hash_code(&code),
            hash_code(&code.to_lowercase().replace('-', " "))
        );
        assert_eq!(hash_code("K0QP-1M9X"), hash_code("kOqpLm9x"));
        assert_ne!(new_code().unwrap(), code);
        assert_ne!(new_token().unwrap(), new_token().unwrap());
    }
}
