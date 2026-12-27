-- SPDX-License-Identifier: AGPL-3.0-only

-- When a full scan that is due may start, in minutes of the server's local day
-- (ADR-0073). Without quiet hours both are NULL.
ALTER TABLE library ADD COLUMN quiet_from INTEGER CHECK (quiet_from BETWEEN 0 AND 1439);
ALTER TABLE library ADD COLUMN quiet_to INTEGER
  CHECK (quiet_to BETWEEN 0 AND 1439)
  CHECK ((quiet_from IS NULL) = (quiet_to IS NULL) AND (quiet_from IS NULL OR quiet_from <> quiet_to));

-- What was wrong when the file was opened. It stays with the file, because an
-- unchanged file isn't opened again.
ALTER TABLE file ADD COLUMN problem TEXT;
ALTER TABLE file ADD COLUMN problem_detail TEXT;

CREATE TABLE scan_problem (     -- other problems, as the last scan of the place saw them
  library_id INTEGER NOT NULL REFERENCES library(id) ON DELETE CASCADE,
  relative_path TEXT NOT NULL,  -- a file or a folder, '' = the library's folder
  problem TEXT NOT NULL,
  detail TEXT,
  PRIMARY KEY (library_id, relative_path, problem)
) STRICT, WITHOUT ROWID;

CREATE TABLE job (              -- finished work in the background; old rows are deleted
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  kind TEXT NOT NULL,           -- scan
  library_id INTEGER REFERENCES library(id) ON DELETE CASCADE,  -- NULL = the whole server
  folder TEXT,                  -- '' = the whole library
  started_at INTEGER NOT NULL,
  ended_at INTEGER NOT NULL,
  error TEXT,                   -- NULL = it succeeded
  added INTEGER NOT NULL,       -- the rest counts files
  changed INTEGER NOT NULL,
  moved INTEGER NOT NULL,
  returned INTEGER NOT NULL,
  missing INTEGER NOT NULL,
  skipped_cbr INTEGER NOT NULL,
  problems INTEGER NOT NULL
) STRICT;
CREATE INDEX job_library ON job(library_id, id);
