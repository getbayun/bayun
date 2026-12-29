-- SPDX-License-Identifier: AGPL-3.0-only

-- How a profile reads fixed pages, such as comics, of a series, a library or one work
-- (ADR-0044). Text that flows, such as EPUB, will have its own settings.
CREATE TABLE page_setting (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  series_id INTEGER REFERENCES series(id) ON DELETE CASCADE,
  work_id INTEGER REFERENCES work(id) ON DELETE CASCADE,  -- counts only for a work without a series
  library_id INTEGER REFERENCES library(id) ON DELETE CASCADE,
  mode TEXT CHECK (mode IN ('left_to_right','right_to_left','vertical_strip')),
  first_page_alone INTEGER CHECK (first_page_alone IN (0, 1)),
  CHECK ((series_id IS NOT NULL) + (work_id IS NOT NULL) + (library_id IS NOT NULL) = 1),
  CHECK (mode IS NOT NULL OR first_page_alone IS NOT NULL)
) STRICT;
CREATE UNIQUE INDEX page_setting_series ON page_setting(series_id, profile_id)
  WHERE series_id IS NOT NULL;
CREATE UNIQUE INDEX page_setting_work ON page_setting(work_id, profile_id)
  WHERE work_id IS NOT NULL;
CREATE UNIQUE INDEX page_setting_library ON page_setting(library_id, profile_id)
  WHERE library_id IS NOT NULL;
CREATE INDEX page_setting_profile ON page_setting(profile_id);
