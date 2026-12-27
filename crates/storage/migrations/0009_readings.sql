-- SPDX-License-Identifier: AGPL-3.0-only

-- How progress becomes a reading (ADR-0077). Nothing wrote to the two tables below before
-- this migration, so there is nothing to copy.

DROP TABLE progress;
CREATE TABLE progress (
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  rendition_id INTEGER NOT NULL REFERENCES rendition(id),  -- no CASCADE: progress protects the rendition
  position_json TEXT,          -- NULL = marked as not read
  fraction REAL CHECK (fraction BETWEEN 0 AND 1),
  completed INTEGER NOT NULL DEFAULT 0 CHECK (completed IN (0, 1)),
  updated_at INTEGER NOT NULL,
  returned_at INTEGER,         -- the last moment at the start after finishing
  unread_at INTEGER,           -- reports up to this moment don't count
  PRIMARY KEY (profile_id, rendition_id),
  CHECK ((position_json IS NULL) = (fraction IS NULL))
) STRICT;

DROP TABLE reading_session;
CREATE TABLE reading_session (  -- belongs to the last reading that began before it ended
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  rendition_id INTEGER NOT NULL REFERENCES rendition(id),  -- no CASCADE: history protects the rendition
  client_id TEXT NOT NULL,     -- set by the client, prevents duplicates
  started_at INTEGER NOT NULL,
  ended_at INTEGER NOT NULL,
  start_fraction REAL NOT NULL CHECK (start_fraction BETWEEN 0 AND 1),
  end_fraction REAL NOT NULL CHECK (end_fraction BETWEEN 0 AND 1),
  UNIQUE (profile_id, client_id),
  CHECK (ended_at >= started_at)
) STRICT;
CREATE INDEX reading_session_rendition ON reading_session(rendition_id, profile_id);

-- When a reading ended without the last page.
ALTER TABLE reading_run ADD COLUMN abandoned_at INTEGER
  CHECK (abandoned_at IS NULL OR finished_at IS NULL);
DROP INDEX reading_run_open;
CREATE UNIQUE INDEX reading_run_open ON reading_run(profile_id, rendition_id)
  WHERE finished_at IS NULL AND abandoned_at IS NULL;
CREATE INDEX reading_run_rendition ON reading_run(rendition_id, profile_id);
