-- SPDX-License-Identifier: AGPL-3.0-only

-- How often the whole library is scanned. A network share may need it more often
-- than once a day, because folder watching doesn't work there (ADR-0042).
ALTER TABLE library ADD COLUMN scan_interval_minutes INTEGER NOT NULL DEFAULT 1440
  CHECK (scan_interval_minutes BETWEEN 1 AND 525600);
