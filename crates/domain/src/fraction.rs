// SPDX-License-Identifier: AGPL-3.0-only

use serde::{Deserialize, Serialize};

/// A number from 0 to 1, such as how much of a book has been read.
#[derive(Debug, Clone, Copy, PartialEq, PartialOrd, Serialize, Deserialize)]
#[serde(try_from = "f64", into = "f64")]
pub struct Fraction(f64);

impl Fraction {
    /// The value as a plain number.
    #[must_use]
    pub const fn get(self) -> f64 {
        self.0
    }
}

impl TryFrom<f64> for Fraction {
    type Error = FractionOutOfRange;

    fn try_from(value: f64) -> Result<Self, Self::Error> {
        // NaN is not in the range either.
        if (0.0..=1.0).contains(&value) {
            Ok(Self(value))
        } else {
            Err(FractionOutOfRange(value))
        }
    }
}

impl From<Fraction> for f64 {
    fn from(fraction: Fraction) -> Self {
        fraction.0
    }
}

/// The number is below 0, above 1 or not a number.
#[derive(Debug, Clone, Copy, PartialEq, thiserror::Error)]
#[error("{0} is not between 0 and 1")]
pub struct FractionOutOfRange(f64);

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn accepts_only_zero_to_one() {
        for value in [0.0, 0.5, 1.0] {
            assert!(Fraction::try_from(value).is_ok(), "{value}");
        }
        for value in [-0.001, 1.001, f64::NAN, f64::INFINITY] {
            assert!(Fraction::try_from(value).is_err(), "{value}");
        }
    }
}
