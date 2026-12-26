// SPDX-License-Identifier: AGPL-3.0-only

use std::str::FromStr;

use crate::kind::{UnknownName, find_by_name};

/// What the base numbering of a series counts.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CoverageUnit {
    /// Volumes.
    Volume,
    /// Chapters.
    Chapter,
}

impl CoverageUnit {
    const ALL: [Self; 2] = [Self::Volume, Self::Chapter];

    /// The name used in the database and the API.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Volume => "volume",
            Self::Chapter => "chapter",
        }
    }
}

impl FromStr for CoverageUnit {
    type Err = UnknownName;

    fn from_str(name: &str) -> Result<Self, Self::Err> {
        find_by_name(&Self::ALL, Self::as_str, name)
    }
}

/// Which volumes or chapters of a series an edition contains, for example
/// volumes 1 to 3 in a deluxe volume (ADR-0026). Both ends are included.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Coverage {
    unit: CoverageUnit,
    from: f64,
    to: f64,
}

impl Coverage {
    /// Creates a range.
    ///
    /// # Errors
    ///
    /// When the range runs backwards or an end isn't a finite number.
    pub fn new(unit: CoverageUnit, from: f64, to: f64) -> Result<Self, InvalidCoverage> {
        if from.is_finite() && to.is_finite() && from <= to {
            Ok(Self { unit, from, to })
        } else {
            Err(InvalidCoverage { from, to })
        }
    }

    /// Whether the range counts volumes or chapters.
    #[must_use]
    pub const fn unit(self) -> CoverageUnit {
        self.unit
    }

    /// The first number in the range.
    #[must_use]
    pub const fn from(self) -> f64 {
        self.from
    }

    /// The last number in the range.
    #[must_use]
    pub const fn to(self) -> f64 {
        self.to
    }
}

/// The range runs backwards or an end isn't a finite number.
#[derive(Debug, Clone, Copy, PartialEq, thiserror::Error)]
#[error("{from} to {to} is not a valid range")]
pub struct InvalidCoverage {
    from: f64,
    to: f64,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_ranges_that_make_no_sense() {
        let volumes = |from, to| Coverage::new(CoverageUnit::Volume, from, to);
        assert!(volumes(1.0, 3.0).is_ok());
        assert!(volumes(2.0, 2.0).is_ok());
        assert!(volumes(3.0, 1.0).is_err());
        assert!(volumes(1.0, f64::INFINITY).is_err());
        assert!(volumes(f64::NAN, 1.0).is_err());
    }
}
