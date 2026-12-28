// SPDX-License-Identifier: AGPL-3.0-only

use std::{iter::successors, ops::Range};

/// More than this don't fit next to a list.
const MOST_RANGES: usize = 15;

/// Splits the numbers of a series into ranges such as 1–20 and 21–40, for moving through
/// a long list (ADR-0089). The numbers have to be in order. Returns the places of each
/// range that has any.
#[must_use]
pub fn split_into_ranges(numbers: &[f64]) -> Vec<Range<usize>> {
    // 10, 20, 50, 100, 200 and so on.
    let tens = successors(Some(10.0), |ten| Some(ten * 10.0));
    let sizes = tens.flat_map(|ten| [ten, ten * 2.0, ten * 5.0]);
    let mut ranges = Vec::new();
    for size in sizes {
        ranges = split_by(numbers, size);
        if ranges.len() <= MOST_RANGES {
            break;
        }
    }
    ranges
}

fn split_by(numbers: &[f64], size: f64) -> Vec<Range<usize>> {
    // 20.5 is still with 20, and a prologue with the number 0 is with 1.
    let range_of = |number: f64| ((number.floor() - 1.0).max(0.0) / size).floor();
    let mut end = 0;
    numbers
        .chunk_by(|one, next| range_of(*one).total_cmp(&range_of(*next)).is_eq())
        .map(|range| {
            let start = end;
            end += range.len();
            start..end
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use proptest::prelude::*;

    use super::*;

    /// The first and the last number of every range.
    fn ends(numbers: &[f64]) -> Vec<(f64, f64)> {
        let ranges = split_into_ranges(numbers);
        ranges
            .into_iter()
            .map(|range| (numbers[range.start], numbers[range.end - 1]))
            .collect()
    }

    fn up_to(last: u32) -> Vec<f64> {
        (1..=last).map(f64::from).collect()
    }

    #[test]
    fn long_series_have_larger_ranges() {
        assert_eq!(ends(&[]), []);
        assert_eq!(ends(&up_to(12)), [(1.0, 10.0), (11.0, 12.0)]);
        let volumes = ends(&up_to(112));
        assert_eq!(volumes.len(), 12);
        assert_eq!(volumes[4], (41.0, 50.0));
        let chapters = ends(&up_to(250));
        assert_eq!(chapters.len(), 13);
        assert_eq!(chapters[12], (241.0, 250.0));
        assert_eq!(ends(&up_to(1200))[1], (101.0, 200.0));
    }

    #[test]
    fn gaps_and_parts_stay_in_round_ranges() {
        let numbers = [0.0, 0.5, 1.0, 10.5, 11.0, 11.0, 98.0, 2016.0];
        assert_eq!(
            ends(&numbers),
            [(0.0, 10.5), (11.0, 11.0), (98.0, 98.0), (2016.0, 2016.0)]
        );
    }

    proptest! {
        #[test]
        fn every_number_is_in_one_range(mut numbers in prop::collection::vec(-1e12..1e12, 0..300)) {
            numbers.sort_by(f64::total_cmp);
            let ranges = split_into_ranges(&numbers);
            prop_assert!(ranges.len() <= MOST_RANGES);
            let places: Vec<_> = ranges.into_iter().flatten().collect();
            prop_assert_eq!(places, (0..numbers.len()).collect::<Vec<_>>());
        }
    }
}
