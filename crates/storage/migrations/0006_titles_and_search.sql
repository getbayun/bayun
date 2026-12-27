-- SPDX-License-Identifier: AGPL-3.0-only

-- Titles as search compares them, without accents, spaces and punctuation (ADR-0076).
ALTER TABLE series ADD COLUMN search_title TEXT NOT NULL DEFAULT '';
ALTER TABLE work ADD COLUMN search_title TEXT NOT NULL DEFAULT '';

CREATE TABLE series_title (     -- titles next to the main one
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  series_id INTEGER NOT NULL REFERENCES series(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  search_title TEXT NOT NULL,
  language TEXT,                -- BCP 47, also with a script: ja-Latn; NULL = unknown
  source TEXT NOT NULL,         -- manual; a source changes only its own titles
  UNIQUE (series_id, title)
) STRICT;

-- The order of lists.
CREATE INDEX series_sorted ON series(sort_title, id);
CREATE INDEX work_sorted ON work(sort_title, id);

-- What a profile may read (ADR-0033). Its scope never exceeds the account's, so both
-- must have the library.
CREATE VIEW visible_library AS
  SELECT profile.id AS profile_id, profile_library.library_id
  FROM profile
  JOIN profile_library ON profile_library.profile_id = profile.id
  JOIN user_library ON user_library.user_id = profile.user_id
                   AND user_library.library_id = profile_library.library_id;
