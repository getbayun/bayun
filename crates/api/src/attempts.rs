// SPDX-License-Identifier: AGPL-3.0-only

use std::{
    collections::HashMap,
    net::{IpAddr, Ipv6Addr},
    sync::{Mutex, PoisonError},
    time::{Duration, Instant},
};

/// How many wrong passwords and codes one client can send within [`WINDOW`].
const MAX_FAILED: u32 = 10;
const WINDOW: Duration = Duration::from_mins(15);

/// Counts attempts to sign in, so that nobody can guess for long (ADR-0012).
///
/// Only clients are limited. Limiting an account would let a stranger lock its owner
/// out. The counts start again with the server.
#[derive(Debug, Default)]
pub(crate) struct Attempts(Mutex<HashMap<IpAddr, Window>>);

#[derive(Debug)]
struct Window {
    started: Instant,
    failed: u32,
}

impl Attempts {
    /// Counts an attempt as failed before its result is known, because many can run at
    /// the same time. Returns how long to wait when there were too many.
    pub(crate) fn start(&self, client: IpAddr, now: Instant) -> Result<(), Duration> {
        let mut windows = self.0.lock().unwrap_or_else(PoisonError::into_inner);
        windows.retain(|_, window| now.duration_since(window.started) < WINDOW);
        let window = windows.entry(network(client)).or_insert(Window {
            started: now,
            failed: 0,
        });
        if window.failed >= MAX_FAILED {
            return Err(WINDOW.saturating_sub(now.duration_since(window.started)));
        }
        window.failed += 1;
        Ok(())
    }

    /// Takes back one attempt, because it succeeded. The others still count, so an own
    /// account doesn't help to guess the password of another.
    pub(crate) fn succeeded(&self, client: IpAddr) {
        let mut windows = self.0.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(window) = windows.get_mut(&network(client)) {
            window.failed = window.failed.saturating_sub(1);
        }
    }
}

/// One home usually gets a whole /64 network of IPv6 addresses.
fn network(client: IpAddr) -> IpAddr {
    match client {
        IpAddr::V4(_) => client,
        IpAddr::V6(address) => {
            Ipv6Addr::from_bits(address.to_bits() & !u128::from(u64::MAX)).into()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_failed_attempts_of_one_client_count() {
        let attempts = Attempts::default();
        let now = Instant::now();
        let client = "2001:db8::1".parse().unwrap();
        for _ in 0..50 {
            attempts.start(client, now).unwrap();
            attempts.succeeded(client);
        }
        for _ in 0..MAX_FAILED {
            attempts.start(client, now).unwrap();
        }

        let later = now + Duration::from_mins(5);
        let neighbour = "2001:db8::2".parse().unwrap();
        let wait = Duration::from_mins(10);
        assert_eq!(attempts.start(neighbour, later), Err(wait));
        let stranger = "2001:db8:0:1::1".parse().unwrap();
        assert_eq!(attempts.start(stranger, later), Ok(()));
        assert_eq!(attempts.start(client, now + WINDOW), Ok(()));
    }
}
