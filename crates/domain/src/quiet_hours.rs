// SPDX-License-Identifier: AGPL-3.0-only

const DAY: u16 = 24 * 60;

/// A part of every day, such as 02:00 to 06:00. It can pass midnight (ADR-0073).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct QuietHours {
    from: u16,
    to: u16,
}

impl QuietHours {
    /// Creates quiet hours from minutes of a day. The last one is outside. Returns
    /// nothing when they are equal or not in a day.
    #[must_use]
    pub const fn new(from: u16, to: u16) -> Option<Self> {
        if from < DAY && to < DAY && from != to {
            Some(Self { from, to })
        } else {
            None
        }
    }

    /// The minute of a day when they start.
    #[must_use]
    pub const fn from(self) -> u16 {
        self.from
    }

    /// The minute of a day when they end.
    #[must_use]
    pub const fn to(self) -> u16 {
        self.to
    }

    /// Whether a minute of a day is in them.
    #[must_use]
    pub const fn contains(self, minute: u16) -> bool {
        if self.from < self.to {
            self.from <= minute && minute < self.to
        } else {
            self.from <= minute || minute < self.to
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hours_can_pass_midnight() {
        let night = QuietHours::new(2 * 60, 6 * 60).unwrap();
        let evening = QuietHours::new(22 * 60, 6 * 60).unwrap();
        for (minute, in_night, in_evening) in [
            (0, false, true),
            (2 * 60, true, true),
            (6 * 60 - 1, true, true),
            (6 * 60, false, false),
            (22 * 60, false, true),
        ] {
            assert_eq!(night.contains(minute), in_night, "{minute}");
            assert_eq!(evening.contains(minute), in_evening, "{minute}");
        }
        assert_eq!(QuietHours::new(60, 60), None);
        assert_eq!(QuietHours::new(0, DAY), None);
    }
}
