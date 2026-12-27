-- SPDX-License-Identifier: AGPL-3.0-only
--
-- Main schema and reading history (ADR-0007, 0026, 0032, 0033, 0038, 0041, 0064, 0069, 0070).
--
-- Columns ending in _at and missing_since hold Unix time in milliseconds, UTC.
-- mtime_ns holds nanoseconds. Dates of publication are text, because a book
-- may state only the year.
--
-- STRICT makes SQLite check the column types. Foreign keys are switched on for
-- every connection in the code, because the setting isn't stored in the file.
--
-- AUTOINCREMENT never gives the number of a deleted row to a new one, because
-- clients remember the numbers.

CREATE TABLE library (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  root_path TEXT NOT NULL UNIQUE,
  default_kind TEXT NOT NULL CHECK (default_kind IN ('comic','ebook','audiobook','magazine','podcast')),
  mode TEXT NOT NULL DEFAULT 'external' CHECK (mode IN ('external','managed')),
  CHECK (mode = 'external' OR default_kind = 'podcast')  -- the server may only write podcasts (ADR-0038)
) STRICT;

CREATE TABLE series (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  title TEXT NOT NULL,
  sort_title TEXT NOT NULL
) STRICT;

CREATE TABLE work (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  title TEXT NOT NULL,
  sort_title TEXT NOT NULL,
  first_published TEXT         -- first publication of the work, not this edition
) STRICT;

CREATE TABLE series_work (
  series_id INTEGER NOT NULL REFERENCES series(id) ON DELETE CASCADE,
  work_id INTEGER NOT NULL REFERENCES work(id) ON DELETE CASCADE,
  number_text TEXT,          -- e.g. "10.5", "Special"
  number_sort REAL,
  PRIMARY KEY (series_id, work_id)
) STRICT;
CREATE INDEX series_work_work ON series_work(work_id);

CREATE TABLE series_line (     -- publication line: regular, Deluxe, omnibus
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  series_id INTEGER NOT NULL REFERENCES series(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  publisher TEXT,
  language TEXT
) STRICT;

CREATE TABLE edition (         -- an edition in the publishing sense
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  work_id INTEGER NOT NULL REFERENCES work(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('comic','ebook','audiobook','magazine','podcast')),
  title TEXT,                  -- when different from the work title, e.g. a translation
  statement TEXT,              -- e.g. "2nd revised edition"
  edition_number INTEGER,      -- e.g. 1; NULL = unknown
  line_id INTEGER REFERENCES series_line(id) ON DELETE SET NULL,
  line_number_text TEXT,
  line_number_sort REAL,
  language TEXT,
  publisher TEXT,
  published TEXT,
  locked_fields TEXT NOT NULL DEFAULT '[]'  -- fields corrected by hand
) STRICT;
CREATE INDEX edition_work ON edition(work_id);

CREATE TABLE edition_coverage ( -- coverage in the base numbering of the series
  edition_id INTEGER NOT NULL REFERENCES edition(id) ON DELETE CASCADE,
  unit TEXT NOT NULL CHECK (unit IN ('volume','chapter')),
  from_sort REAL NOT NULL,
  to_sort REAL NOT NULL,
  PRIMARY KEY (edition_id, unit, from_sort),
  CHECK (from_sort <= to_sort)
) STRICT;

CREATE TABLE rendition (       -- an edition in one format
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  edition_id INTEGER NOT NULL REFERENCES edition(id) ON DELETE CASCADE,
  format TEXT NOT NULL         -- cbz, epub, pdf, audio; guarded by domain code
) STRICT;
CREATE INDEX rendition_edition ON rendition(edition_id);

CREATE TABLE file (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  rendition_id INTEGER NOT NULL REFERENCES rendition(id) ON DELETE CASCADE,
  library_id INTEGER NOT NULL REFERENCES library(id) ON DELETE CASCADE,
  relative_path TEXT NOT NULL,
  part_index INTEGER NOT NULL DEFAULT 0,
  size INTEGER NOT NULL,
  mtime_ns INTEGER NOT NULL,
  fingerprint TEXT,          -- recognises the contents, starts with its kind; NULL = unreadable
  state TEXT NOT NULL DEFAULT 'ok',  -- ok, corrupt, password, drm
  right_to_left INTEGER NOT NULL DEFAULT 0,  -- reading direction
  missing_since INTEGER,
  UNIQUE (library_id, relative_path)
) STRICT;
CREATE INDEX file_rendition ON file(rendition_id, part_index);
CREATE INDEX file_fingerprint ON file(fingerprint);

CREATE TABLE page (             -- an image in a comic
  file_id INTEGER NOT NULL REFERENCES file(id) ON DELETE CASCADE,
  number INTEGER NOT NULL CHECK (number >= 0),  -- reading order, from 0
  entry INTEGER NOT NULL,      -- place in the archive's list of files, from 0
  name TEXT NOT NULL,          -- path inside the archive
  width INTEGER CHECK (width > 0),    -- in pixels, NULL until it is read
  height INTEGER CHECK (height > 0),
  PRIMARY KEY (file_id, number),
  CHECK ((width IS NULL) = (height IS NULL))
) STRICT, WITHOUT ROWID;

CREATE TABLE user (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  login TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  is_admin INTEGER NOT NULL DEFAULT 0
) STRICT;

CREATE TABLE profile (          -- a person who reads; an account has at least one
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES user(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  color TEXT,
  pin_hash TEXT,               -- NULL = no PIN
  history_enabled INTEGER NOT NULL DEFAULT 1,
  UNIQUE (user_id, name)
) STRICT;

CREATE TABLE user_library (     -- account scope, set by the administrator
  user_id INTEGER NOT NULL REFERENCES user(id) ON DELETE CASCADE,
  library_id INTEGER NOT NULL REFERENCES library(id) ON DELETE CASCADE,
  PRIMARY KEY (user_id, library_id)
) STRICT;

CREATE TABLE profile_library (  -- profile scope, at most the account's
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  library_id INTEGER NOT NULL REFERENCES library(id) ON DELETE CASCADE,
  PRIMARY KEY (profile_id, library_id)
) STRICT;

CREATE TABLE api_token (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES user(id) ON DELETE CASCADE,
  profile_id INTEGER REFERENCES profile(id) ON DELETE CASCADE,  -- fixed profile, e.g. Mihon
  device_name TEXT NOT NULL,
  token_hash TEXT NOT NULL UNIQUE,
  created_at INTEGER NOT NULL,
  revoked_at INTEGER
) STRICT;

CREATE TABLE pairing_code (     -- one-time code from the link that connects a device
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES user(id) ON DELETE CASCADE,
  profile_id INTEGER REFERENCES profile(id) ON DELETE CASCADE,
  device_name TEXT NOT NULL,
  code_hash TEXT NOT NULL UNIQUE,
  expires_at INTEGER NOT NULL,
  used_at INTEGER
) STRICT;

CREATE TABLE progress (
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  rendition_id INTEGER NOT NULL REFERENCES rendition(id),  -- no CASCADE: progress protects the rendition
  position_json TEXT NOT NULL,
  fraction REAL NOT NULL CHECK (fraction BETWEEN 0 AND 1),
  completed INTEGER NOT NULL DEFAULT 0,
  device_name TEXT,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (profile_id, rendition_id)
) STRICT;

CREATE TABLE reading_run (      -- one read; rereading is a new row
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  rendition_id INTEGER NOT NULL REFERENCES rendition(id),  -- no CASCADE: history protects the rendition
  started_at INTEGER NOT NULL,
  finished_at INTEGER
) STRICT;
CREATE UNIQUE INDEX reading_run_open ON reading_run(profile_id, rendition_id) WHERE finished_at IS NULL;

CREATE TABLE reading_session (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  run_id INTEGER NOT NULL REFERENCES reading_run(id) ON DELETE CASCADE,
  client_id TEXT NOT NULL UNIQUE,  -- set by the client, prevents duplicates
  started_at INTEGER NOT NULL,
  ended_at INTEGER NOT NULL,
  start_fraction REAL NOT NULL,
  end_fraction REAL NOT NULL,
  device_name TEXT,
  CHECK (ended_at >= started_at)
) STRICT;
