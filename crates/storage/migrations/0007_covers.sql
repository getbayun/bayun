-- SPDX-License-Identifier: AGPL-3.0-only

-- The thumbnails of a file's first page (ADR-0074). The row is added just before the
-- image is unpacked. It counts only while the file has the same contents.
CREATE TABLE cover (
  file_id INTEGER PRIMARY KEY REFERENCES file(id) ON DELETE CASCADE,
  fingerprint TEXT NOT NULL,   -- the contents of the file it was made from
  rules INTEGER NOT NULL,      -- the version of the sizes and other rules
  version TEXT,                -- its name in the cache folder and in addresses
  bytes INTEGER NOT NULL DEFAULT 0,  -- both sizes together
  problem TEXT,                -- why it can't be made; without version and problem = started
  problem_detail TEXT,
  CHECK (version IS NULL OR problem IS NULL)
) STRICT;
