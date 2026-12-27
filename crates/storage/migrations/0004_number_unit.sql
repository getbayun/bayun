-- SPDX-License-Identifier: AGPL-3.0-only

-- Volume 12 and chapter 12 are different things (ADR-0067). NULL = unknown.
ALTER TABLE series_work ADD COLUMN number_unit TEXT
  CHECK (number_unit IN ('volume','chapter'));
