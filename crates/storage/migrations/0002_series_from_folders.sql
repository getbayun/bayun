-- SPDX-License-Identifier: AGPL-3.0-only
--
-- What the scanner needs to turn folders into series (ADR-0065) and to undo a
-- wrong match (ADR-0008).

CREATE TABLE series_folder (    -- which folder leads to which series
  library_id INTEGER NOT NULL REFERENCES library(id) ON DELETE CASCADE,
  folder TEXT NOT NULL,         -- path inside the library, '' = its root folder
  label TEXT NOT NULL DEFAULT '',  -- in the root folder: the series stated by the files
  series_id INTEGER NOT NULL REFERENCES series(id) ON DELETE CASCADE,
  PRIMARY KEY (library_id, folder, label)
) STRICT;
CREATE INDEX series_folder_series ON series_folder(series_id);

-- 1 = the scanner put the work here, and it may move it.
ALTER TABLE series_work ADD COLUMN from_folder INTEGER NOT NULL DEFAULT 0;
-- Sorts works without a number.
ALTER TABLE series_work ADD COLUMN sort_name TEXT NOT NULL DEFAULT '';
CREATE UNIQUE INDEX series_work_from_folder ON series_work(work_id) WHERE from_folder = 1;

-- What the file says about itself, so that new rules don't need to open it again.
ALTER TABLE file ADD COLUMN metadata_json TEXT;
-- A newer revision of the same scan, which is shown instead.
ALTER TABLE file ADD COLUMN replaced_by INTEGER REFERENCES file(id) ON DELETE SET NULL;
CREATE INDEX file_replaced_by ON file(replaced_by);

CREATE TABLE file_match (       -- what the scanner recognised on its own
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  file_id INTEGER NOT NULL REFERENCES file(id) ON DELETE CASCADE,
  reason TEXT NOT NULL CHECK (reason IN ('moved','revision')),
  old_path TEXT NOT NULL,
  new_path TEXT NOT NULL,
  matched_at INTEGER NOT NULL
) STRICT;
CREATE INDEX file_match_file ON file_match(file_id);
