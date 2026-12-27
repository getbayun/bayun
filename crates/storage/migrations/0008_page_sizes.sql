-- SPDX-License-Identifier: AGPL-3.0-only

-- Whether the server tried to read the width and height of every page (ADR-0070). A page
-- can still have none, when its header is damaged.
ALTER TABLE file ADD COLUMN page_sizes_read INTEGER NOT NULL DEFAULT 0
  CHECK (page_sizes_read IN (0, 1));
