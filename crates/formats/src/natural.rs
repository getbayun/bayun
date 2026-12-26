// SPDX-License-Identifier: AGPL-3.0-only

use std::{cmp::Ordering, iter};

/// Compares paths the way people order them: page 2 comes before page 10,
/// letter case doesn't matter and a folder's files stay together. Files next to
/// folders come first, because that is where a volume made of chapter folders has
/// its cover. Only names that start with Z, such as "zzz credits.jpg", come last.
#[must_use]
pub(crate) fn natural_cmp(a: &str, b: &str) -> Ordering {
    tokens(a).cmp(tokens(b)).then_with(|| a.cmp(b))
}

/// A piece of a path. The order of the variants is the sorting order.
#[derive(PartialEq, Eq, PartialOrd, Ord)]
enum Token<'a> {
    /// The end of a folder's name.
    Separator,
    /// What the following name belongs to.
    File,
    Folder,
    LastFile,
    Symbol(char),
    /// Digits without leading zeros. The length goes first, so a longer number
    /// is larger and no number is too big to compare.
    Number(usize, &'a str),
    Letter(char),
}

fn tokens(path: &str) -> impl Iterator<Item = Token<'_>> {
    let mut rest = path;
    let mut at_name = true;
    iter::from_fn(move || {
        let first = rest.chars().next()?;
        if std::mem::take(&mut at_name) {
            return Some(if rest.contains('/') {
                Token::Folder
            } else if matches!(first, 'z' | 'Z') {
                Token::LastFile
            } else {
                Token::File
            });
        }
        if first.is_ascii_digit() {
            let end = rest
                .find(|character: char| !character.is_ascii_digit())
                .unwrap_or(rest.len());
            let (digits, after) = rest.split_at(end);
            rest = after;
            let digits = digits.trim_start_matches('0');
            return Some(Token::Number(digits.len(), digits));
        }
        rest = &rest[first.len_utf8()..];
        Some(match first {
            '/' => {
                at_name = true;
                Token::Separator
            }
            letter if letter.is_alphanumeric() => {
                // A few letters become two in lower case. The first one is enough here,
                // because equal paths are compared once more as they are.
                Token::Letter(letter.to_lowercase().next().unwrap_or(letter))
            }
            symbol => Token::Symbol(symbol),
        })
    })
}

#[cfg(test)]
mod tests {
    use proptest::prelude::*;

    use super::*;

    #[test]
    fn paths_are_ordered_as_people_expect() {
        for sorted in [
            &["1.jpg", "2.jpg", "10.jpg"][..],
            &["page 001.jpg", "page 2.jpg", "page 0010.jpg"],
            &["page.jpg", "page1.jpg", "page1a.jpg"],
            &["A1.jpg", "a2.jpg", "B1.jpg"],
            &["ch 2/9.jpg", "ch 2 extra/1.jpg", "ch 10/1.jpg"],
            &[
                "cover.jpg",
                "Chapter 1/1.jpg",
                "Chapter 1.5/1.jpg",
                "Chapter 2/1.jpg",
                "Chapter 10/1.jpg",
                "zzz.jpg",
            ],
            &["Vol 1/cover.jpg", "Vol 1/Ch 1/1.jpg", "Vol 2/a.jpg"],
            &["99999999999999999999998.jpg", "99999999999999999999999.jpg"],
        ] {
            let mut paths = sorted.to_vec();
            paths.reverse();
            paths.sort_by(|a, b| natural_cmp(a, b));
            assert_eq!(paths, sorted);
        }
    }

    #[test]
    fn numbers_inside_a_long_name_are_compared_in_turn() {
        let page = |chapter, volume, page| {
            format!(
                "Backstabbed in a Backwater Dungeon - My Party Tried to Kill Me, But Thanks to \
                 an Infinite Gacha I Got LVL 9999 Friends and Am Out For Revenge - c{chapter} \
                 (v{volume}) - p{page} [Seven Seas Entertainment] [Digital] [1r0n] {{HQ}}.jpg"
            )
        };
        let sorted = [
            page("031", "05", "006"),
            page("031", "05", "007"),
            page("031", "05", "010"),
            page("032", "05", "001"),
            page("100", "12", "002"),
        ];
        let mut paths = sorted.to_vec();
        paths.reverse();
        paths.sort_by(|a, b| natural_cmp(a, b));
        assert_eq!(paths, sorted);
    }

    proptest! {
        #[test]
        fn numbers_are_ordered_by_value(a: u64, b: u64, zeros in 0_usize..5) {
            let zeros = "0".repeat(zeros);
            let order = natural_cmp(&format!("p{zeros}{a}.jpg"), &format!("p{b}.jpg"));
            prop_assert!(a == b || order == a.cmp(&b));
        }

        #[test]
        fn the_order_has_no_contradictions(
            a in "[aAz0-2/. ]{0,6}",
            b in "[aAz0-2/. ]{0,6}",
            c in "[aAz0-2/. ]{0,6}",
        ) {
            prop_assert_eq!(natural_cmp(&a, &b), natural_cmp(&b, &a).reverse());
            prop_assert_eq!(natural_cmp(&a, &b).is_eq(), a == b);
            if natural_cmp(&a, &b).is_le() && natural_cmp(&b, &c).is_le() {
                prop_assert!(natural_cmp(&a, &c).is_le());
            }
        }

        #[test]
        fn any_text_is_compared_without_a_panic(a in ".*", b in ".*") {
            let _ = natural_cmp(&a, &b);
        }
    }
}
