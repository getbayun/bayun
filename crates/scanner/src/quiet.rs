// SPDX-License-Identifier: AGPL-3.0-only

use bayun_domain::QuietHours;
use bayun_storage::UnixMillis;
use jiff::{Timestamp, ToSpan, ZonedDateTime, tz::TimeZone};

/// The first moment from `due` on when a scan can start. A day when the clock moves
/// forward over all quiet hours is left out.
pub(crate) fn next_start(
    due: UnixMillis,
    hours: Option<QuietHours>,
    time_zone: &TimeZone,
) -> UnixMillis {
    let start = hours.and_then(|hours| {
        let due = Timestamp::from_millisecond(due.0).ok()?;
        let due = due.to_zoned_datetime(time_zone.clone());
        if hours.contains(minute(&due)) {
            return None;
        }
        (0..=2).find_map(|days| {
            let start = i64::from(hours.from());
            let day = due.date().checked_add(days.days()).ok()?;
            let start = day.at(0, 0, 0, 0).checked_add(start.minutes()).ok()?;
            let start = start.to_zoned_datetime(time_zone.clone()).ok()?;
            (start >= due && hours.contains(minute(&start))).then_some(start)
        })
    });
    start.map_or(due, |start| UnixMillis(start.timestamp().as_millisecond()))
}

fn minute(moment: &ZonedDateTime) -> u16 {
    // Both numbers are small and never negative.
    u16::from(moment.hour().unsigned_abs()) * 60 + u16::from(moment.minute().unsigned_abs())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_scan_waits_for_quiet_hours() {
        let zone = TimeZone::get("Europe/Warsaw").unwrap();
        let night = QuietHours::new(2 * 60, 6 * 60);
        let evening = QuietHours::new(22 * 60, 60);
        let skipped = QuietHours::new(2 * 60, 3 * 60);
        for (due, hours, expected) in [
            ("2026-12-27T14:00", None, "2026-12-27T14:00"),
            ("2026-12-27T03:30", night, "2026-12-27T03:30"),
            ("2026-12-27T01:00", night, "2026-12-27T02:00"),
            ("2026-12-27T06:00", night, "2026-12-28T02:00"),
            ("2026-12-31T23:00", night, "2027-01-01T02:00"),
            ("2026-12-27T00:30", evening, "2026-12-27T00:30"),
            ("2026-12-27T01:00", evening, "2026-12-27T22:00"),
            // On 2026-03-29 the clock moves from 02:00 to 03:00, and on 2026-10-25 it
            // goes back from 03:00 to 02:00.
            ("2026-03-28T12:00", night, "2026-03-29T03:00"),
            ("2026-03-28T12:00", skipped, "2026-03-30T02:00"),
            ("2026-10-24T12:00", night, "2026-10-25T02:00"),
        ] {
            let at = |text: &str| {
                let local: jiff::civil::DateTime = text.parse().unwrap();
                let moment = local.to_zoned_datetime(zone.clone()).unwrap();
                UnixMillis(moment.timestamp().as_millisecond())
            };
            let start = next_start(at(due), hours, &zone);
            assert_eq!(start, at(expected), "{due} {hours:?}");
        }
    }
}
