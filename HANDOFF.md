# HANDOFF: Bayun, a library server for comics, ebooks and audiobooks

Date: 2026-12-26. Name: Bayun (ADR-0055). Domain: getbayun.com, GitHub: <https://github.com/getbayun> (ADR-0058). State: no code, plan ready, stage 0 unblocked.

## 1. Goal

One self-hosted server that replaces a set of Komga + Kavita + Audiobookshelf, with a mobile and web app. What sets it apart: a good mobile app, shared progress between an ebook and an audiobook, support for editions, and native trackers.

## 2. Rules that must not be broken

1. **Clean room (ADR-0002).** Don't read the code of Komga, Kavita, Audiobookshelf, BookOrbit, Stump, Grimmory or other similar projects (ADR-0034), including fragments in issues and PRs. Public documentation, format specifications and the behaviour of a running app are allowed. If AI does the work, it doesn't recreate the code of these projects from memory and follows this document.
2. **Every decision has an ADR in the separate `adr` repository (ADR-0001, ADR-0060).** First the ADR, then the code. A PR gives the ADR number.
3. **Sources of requirements** go to `PROVENANCE.md`.
4. **User files are read-only.** The server never changes, moves or deletes them.
5. **No paywall, telemetry or central service (ADR-0057).** Everything runs on the user's hardware.
6. **Accessibility is a requirement (ADR-0063).** A feature that isn't accessible isn't finished.
7. **Code is clear, readable and testable (ADR-0062).**
8. **Everything public is in English (ADR-0061).**
9. An ADR with the status "Proposed" needs the owner's acceptance before implementation.

### Companion documents

- `assets/logo/`: logo and icons in two versions (ADR-0056). A brand book will follow.
- `PROVENANCE.md`: where the requirements come from.
- `IDEAS.md`: needs collected from the public pages of similar projects. Section 2 is accepted (ADR-0036), section 3 is rejected.

## 3. Repositories

| Repository | Contents |
|---|---|
| `bayun` | server, Flutter app, `openapi.json`, `HANDOFF.md`, `PROVENANCE.md`, `IDEAS.md` |
| `adr` | ADRs, template and index only |
| `website` | getbayun.com, for now a placeholder page |
| `mihon` | Mihon extension (Kotlin), from stage 3 |

```text
bayun/
  crates/
    domain/     # types and rules, no I/O
    storage/    # SQLx, migrations
    scanner/    # scan, hash, file matching
    formats/    # CBZ, ComicInfo; later EPUB, PDF, audio
    api/        # Axum, auth, OpenAPI
    server/     # executable, configuration
  apps/client/  # Flutter: mobile and web
  packages/design/      # M3 Expressive and bookshelf widgets
  packages/api_client/  # Dart client generated from OpenAPI
```

## 4. Decisions

| ADR | Decision | Status |
|---|---|---|
| 0001 | ADRs in a separate repository | Accepted |
| 0002 | Clean room | Accepted |
| 0003 | Server in Rust with Axum | Accepted |
| 0004 | Mobile app in Flutter | Accepted |
| 0005 | Web app in Flutter Web | Proposed |
| 0006 | SQLite with SQLx | Accepted |
| 0007 | Data model | Accepted |
| 0008 | File identity | Accepted |
| 0009 | Progress position | Accepted |
| 0010 | Shared progress for ebooks and audiobooks | Proposed |
| 0011 | REST and OpenAPI | Accepted |
| 0012 | Device tokens | Accepted |
| 0013 | CBZ-only MVP | Accepted |
| 0014 | Mihon as the first client | Proposed |
| 0015 | Modular monolith | Accepted |
| 0016 | Dependency licenses | Accepted |
| 0017 | Pages and thumbnails | Accepted |
| 0018 | Project license | Accepted |
| 0019 | No Rust in the app at first | Proposed |
| 0020 | EPUB and PDF in scope | Accepted |
| 0021 | Content kind separate from format | Accepted |
| 0022 | PDF support | Proposed |
| 0023 | EPUB support on the server | Proposed |
| 0024 | EPUB engine in the app | Open |
| 0025 | Editions and trackers in scope | Accepted |
| 0026 | Model of editions and publication lines | Accepted |
| 0027 | Tracker architecture | Proposed |
| 0028 | MangaBaka as the first tracker | Proposed |
| 0029 | Storing tracker tokens | Proposed |
| 0030 | Visual language of the app | Proposed |
| 0031 | Navigation and layout on different screens | Proposed |
| 0032 | Accounts and profiles | Accepted |
| 0033 | Roles and library access | Accepted |
| 0034 | The clean room covers every similar project | Accepted |
| 0035 | Theme based on Material 3 Expressive | Proposed |
| 0036 | Accepting the list of ideas | Accepted |
| 0037 | Podcasts and magazines in the model, support later | Accepted |
| 0038 | Podcast and magazine model | Accepted |
| 0039 | Collections, reading lists and relations | Proposed |
| 0040 | Saved filters | Open |
| 0041 | Reading history | Accepted |
| 0042 | Detecting file changes | Proposed |
| 0043 | Backups | Proposed |
| 0044 | Reader settings | Proposed |
| 0045 | Online metadata | Proposed |
| 0046 | Review queue for new files | Proposed |
| 0047 | Bookmarks, highlights and notes | Proposed |
| 0048 | Text synchronized with a recording | Proposed |
| 0049 | MOBI, AZW3 and FB2 | Open |
| 0050 | Age limits | Proposed |
| 0051 | OIDC sign-in | Proposed |
| 0052 | Import from other servers | Proposed |
| 0053 | Full-text search in books | Proposed |
| 0054 | English as the base language, many interface languages | Accepted |
| 0055 | The product is called Bayun | Accepted |
| 0056 | Logo and icon | Accepted |
| 0057 | A non-commercial, self-hosted-only project | Accepted |
| 0058 | Domain, organization and identifiers | Accepted |
| 0059 | A universe connects series of different kinds | Accepted |
| 0060 | Repository layout | Accepted |
| 0061 | Everything public is in English | Accepted |
| 0062 | Clear, readable and testable code | Accepted |
| 0063 | Accessibility is a requirement | Proposed |

## 5. MVP scope

**In:** CBZ scanner with ComicInfo.xml, SQLite, accounts, profiles, library access and tokens, series list, search, pages, thumbnails, saving progress and history, folder watching, duplicates, backups, edition data with manual correction, Mihon extension, Docker image.

**Later, but the model and API are ready from stage 0:** trackers (ADR-0025), audio, PDF, EPUB (ADR-0020).

**Out:** CBR, MOBI, AZW3, FB2, online metadata, OPDS, Kobo, KOReader, an extensive web app.

## 6. Database schema (working version)

```sql
PRAGMA foreign_keys = ON;

CREATE TABLE library (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  root_path TEXT NOT NULL UNIQUE,
  default_kind TEXT NOT NULL CHECK (default_kind IN ('comic','ebook','audiobook','magazine','podcast')),
  mode TEXT NOT NULL DEFAULT 'external' CHECK (mode IN ('external','managed'))  -- managed only for podcasts
);
CREATE TABLE series (
  id INTEGER PRIMARY KEY,
  title TEXT NOT NULL,
  sort_title TEXT NOT NULL
);
CREATE TABLE work (
  id INTEGER PRIMARY KEY,
  title TEXT NOT NULL,
  sort_title TEXT NOT NULL,
  first_published TEXT         -- first publication of the work, not this edition
);
CREATE TABLE series_work (
  series_id INTEGER NOT NULL REFERENCES series(id) ON DELETE CASCADE,
  work_id INTEGER NOT NULL REFERENCES work(id) ON DELETE CASCADE,
  number_text TEXT,          -- e.g. "10.5", "Special"
  number_sort REAL,
  PRIMARY KEY (series_id, work_id)
);
CREATE INDEX series_work_work ON series_work(work_id);
CREATE TABLE series_line (     -- publication line: regular, Deluxe, omnibus
  id INTEGER PRIMARY KEY,
  series_id INTEGER NOT NULL REFERENCES series(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  publisher TEXT,
  language TEXT
);
CREATE TABLE edition (         -- an edition in the publishing sense
  id INTEGER PRIMARY KEY,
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
);
CREATE INDEX edition_work ON edition(work_id);
CREATE TABLE edition_coverage ( -- coverage in the base numbering of the series
  edition_id INTEGER NOT NULL REFERENCES edition(id) ON DELETE CASCADE,
  unit TEXT NOT NULL CHECK (unit IN ('volume','chapter')),
  from_sort REAL NOT NULL,
  to_sort REAL NOT NULL,
  PRIMARY KEY (edition_id, unit, from_sort),
  CHECK (from_sort <= to_sort)
);
CREATE TABLE rendition (       -- an edition in one format
  id INTEGER PRIMARY KEY,
  edition_id INTEGER NOT NULL REFERENCES edition(id) ON DELETE CASCADE,
  format TEXT NOT NULL         -- cbz, epub, pdf, audio; guarded by domain code
);
CREATE INDEX rendition_edition ON rendition(edition_id);
CREATE TABLE file (
  id INTEGER PRIMARY KEY,
  rendition_id INTEGER NOT NULL REFERENCES rendition(id) ON DELETE CASCADE,
  library_id INTEGER NOT NULL REFERENCES library(id) ON DELETE CASCADE,
  relative_path TEXT NOT NULL,
  part_index INTEGER NOT NULL DEFAULT 0,
  size INTEGER NOT NULL,
  mtime_ns INTEGER NOT NULL,
  blake3 TEXT,               -- NULL until the hash is computed
  state TEXT NOT NULL DEFAULT 'ok',  -- ok, corrupt, password, drm
  manifest_json TEXT,        -- depends on the format, with a version number
  missing_since INTEGER,
  UNIQUE (library_id, relative_path)
);
CREATE INDEX file_rendition ON file(rendition_id, part_index);
CREATE INDEX file_blake3 ON file(blake3);
CREATE TABLE user (
  id INTEGER PRIMARY KEY,
  login TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  is_admin INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE profile (          -- a person who reads; an account has at least one
  id INTEGER PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES user(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  color TEXT,
  pin_hash TEXT,               -- NULL = no PIN
  history_enabled INTEGER NOT NULL DEFAULT 1,
  UNIQUE (user_id, name)
);
CREATE TABLE user_library (     -- account scope, set by the administrator
  user_id INTEGER NOT NULL REFERENCES user(id) ON DELETE CASCADE,
  library_id INTEGER NOT NULL REFERENCES library(id) ON DELETE CASCADE,
  PRIMARY KEY (user_id, library_id)
);
CREATE TABLE profile_library (  -- profile scope, at most the account's
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  library_id INTEGER NOT NULL REFERENCES library(id) ON DELETE CASCADE,
  PRIMARY KEY (profile_id, library_id)
);
CREATE TABLE api_token (
  id INTEGER PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES user(id) ON DELETE CASCADE,
  profile_id INTEGER REFERENCES profile(id) ON DELETE CASCADE,  -- fixed profile, e.g. Mihon
  device_name TEXT NOT NULL,
  token_hash TEXT NOT NULL UNIQUE,
  created_at INTEGER NOT NULL,
  revoked_at INTEGER
);
CREATE TABLE pairing_code (     -- one-time code from the link that connects a device
  id INTEGER PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES user(id) ON DELETE CASCADE,
  profile_id INTEGER REFERENCES profile(id) ON DELETE CASCADE,
  device_name TEXT NOT NULL,
  code_hash TEXT NOT NULL UNIQUE,
  expires_at INTEGER NOT NULL,
  used_at INTEGER
);
CREATE TABLE progress (
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  rendition_id INTEGER NOT NULL REFERENCES rendition(id),  -- no CASCADE: progress protects the rendition
  position_json TEXT NOT NULL,
  fraction REAL NOT NULL CHECK (fraction BETWEEN 0 AND 1),
  completed INTEGER NOT NULL DEFAULT 0,
  device_name TEXT,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (profile_id, rendition_id)
);
```

### Reading history (stage 2)

```sql
CREATE TABLE reading_run (      -- one read; rereading is a new row
  id INTEGER PRIMARY KEY,
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  rendition_id INTEGER NOT NULL REFERENCES rendition(id),  -- no CASCADE: history protects the rendition
  started_at INTEGER NOT NULL,
  finished_at INTEGER
);
CREATE UNIQUE INDEX reading_run_open ON reading_run(profile_id, rendition_id) WHERE finished_at IS NULL;
CREATE TABLE reading_session (
  id INTEGER PRIMARY KEY,
  run_id INTEGER NOT NULL REFERENCES reading_run(id) ON DELETE CASCADE,
  client_id TEXT NOT NULL UNIQUE,  -- set by the client, prevents duplicates
  started_at INTEGER NOT NULL,
  ended_at INTEGER NOT NULL,
  start_fraction REAL NOT NULL,
  end_fraction REAL NOT NULL,
  device_name TEXT,
  CHECK (ended_at >= started_at)
);
```

### Model rules

- Hierarchy: `work` → `edition` → `rendition` → `file`.
- An edition is an edition in the publishing sense, such as "1st edition". A rendition is that edition in one format, with one position space and its own progress.
- A Deluxe or omnibus volume is a separate work in the same series. `edition_coverage` says which volumes or chapters it contains (ADR-0026).
- Volumes covered by a finished collected volume have the computed state "read in …". Don't save progress or history for them (ADR-0026).
- An account is for signing in, and a profile is a person who reads. Progress, shelf, trackers and annotations belong to the profile (ADR-0032).
- Library access must be granted. No entry means no access (ADR-0033).
- A magazine is a series of issues, and a podcast is a series of episodes. Both kinds are in the model, but their support comes in stage 10 (ADR-0037, ADR-0038).
- An empty edition means "unknown", not "first". The scanner doesn't overwrite manual corrections.
- `kind` says what the content is, and `format` how to open it (ADR-0021).
- Only files belong to a library. A work can have files in several libraries.
- The scanner never deletes a rendition with progress, history or annotations. When merging renditions, move these to the target (ADR-0008).
- A position in an EPUB points to a character in the text and the fragment around it, never to a place on the screen (ADR-0009).
- A universe connects series of different kinds. It has no progress of its own (ADR-0059).

| Format | Position | Manifest | Stage |
|---|---|---|---|
| CBZ | `page` | ordered list of pages | 1 |
| audio | `time` | duration, codec | 6 |
| PDF | `page` | number and size of pages | 7 |
| EPUB | `locator` | resource order and text length | 8 |

### Tables from later stages

They aren't part of the first migration, but the model is ready for them. The shelf and trackers come in stage 5, `chapter`, `person`, `contributor` and `identifier` in stage 6, and `annotation` in stage 6 for audiobook bookmarks and in stage 8 for the rest.

```sql
CREATE TABLE shelf_entry (     -- the profile's own state, works without a tracker
  id INTEGER PRIMARY KEY,
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  series_id INTEGER REFERENCES series(id) ON DELETE CASCADE,
  work_id INTEGER REFERENCES work(id) ON DELETE CASCADE,
  status TEXT NOT NULL,        -- planned, reading, paused, completed, dropped, rereading
  rating INTEGER CHECK (rating BETWEEN 0 AND 100),
  started_on TEXT,
  finished_on TEXT,
  reread_count INTEGER NOT NULL DEFAULT 0,
  sync_enabled INTEGER NOT NULL DEFAULT 1,
  UNIQUE (profile_id, series_id),
  UNIQUE (profile_id, work_id),
  CHECK ((series_id IS NULL) <> (work_id IS NULL))
);
CREATE TABLE tracker_account (
  id INTEGER PRIMARY KEY,
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  provider TEXT NOT NULL,      -- e.g. mangabaka
  credential_enc BLOB NOT NULL, -- encrypted (ADR-0029)
  state TEXT NOT NULL DEFAULT 'ok',
  UNIQUE (profile_id, provider)
);
CREATE TABLE tracker_link (    -- shared across the server
  id INTEGER PRIMARY KEY,
  provider TEXT NOT NULL,
  external_id TEXT NOT NULL,
  series_id INTEGER REFERENCES series(id) ON DELETE CASCADE,
  work_id INTEGER REFERENCES work(id) ON DELETE CASCADE,
  UNIQUE (provider, series_id),
  UNIQUE (provider, work_id),
  CHECK ((series_id IS NULL) <> (work_id IS NULL))
);
CREATE TABLE tracker_job (     -- at most one job per item
  account_id INTEGER NOT NULL REFERENCES tracker_account(id) ON DELETE CASCADE,
  link_id INTEGER NOT NULL REFERENCES tracker_link(id) ON DELETE CASCADE,
  payload_json TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  next_attempt_at INTEGER NOT NULL,
  last_error TEXT,
  PRIMARY KEY (account_id, link_id)
);
CREATE TABLE chapter (         -- shared table of contents: PDF, EPUB, audio
  id INTEGER PRIMARY KEY,
  rendition_id INTEGER NOT NULL REFERENCES rendition(id) ON DELETE CASCADE,
  parent_id INTEGER REFERENCES chapter(id) ON DELETE CASCADE,
  order_index INTEGER NOT NULL,
  title TEXT NOT NULL,
  start_json TEXT NOT NULL,    -- same format as progress.position_json
  UNIQUE (rendition_id, order_index)
);
CREATE TABLE person (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  sort_name TEXT NOT NULL
);
CREATE TABLE contributor (     -- author of a work; translator or narrator of an edition
  id INTEGER PRIMARY KEY,
  person_id INTEGER NOT NULL REFERENCES person(id) ON DELETE CASCADE,
  work_id INTEGER REFERENCES work(id) ON DELETE CASCADE,
  edition_id INTEGER REFERENCES edition(id) ON DELETE CASCADE,
  role TEXT NOT NULL,
  CHECK ((work_id IS NULL) <> (edition_id IS NULL))
);
CREATE TABLE identifier (      -- ISBN, ASIN etc.
  edition_id INTEGER NOT NULL REFERENCES edition(id) ON DELETE CASCADE,
  scheme TEXT NOT NULL,
  value TEXT NOT NULL,
  PRIMARY KEY (edition_id, scheme, value)
);
CREATE TABLE collection (      -- stage 4, unordered
  id INTEGER PRIMARY KEY,
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  is_shared INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE collection_item (
  id INTEGER PRIMARY KEY,
  collection_id INTEGER NOT NULL REFERENCES collection(id) ON DELETE CASCADE,
  series_id INTEGER REFERENCES series(id) ON DELETE CASCADE,
  work_id INTEGER REFERENCES work(id) ON DELETE CASCADE,
  UNIQUE (collection_id, series_id),
  UNIQUE (collection_id, work_id),
  CHECK ((series_id IS NULL) <> (work_id IS NULL))
);
CREATE TABLE reading_list (    -- stage 4, ordered
  id INTEGER PRIMARY KEY,
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  is_shared INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE reading_list_item (
  reading_list_id INTEGER NOT NULL REFERENCES reading_list(id) ON DELETE CASCADE,
  work_id INTEGER NOT NULL REFERENCES work(id) ON DELETE CASCADE,
  position REAL NOT NULL,
  PRIMARY KEY (reading_list_id, work_id)
);
CREATE TABLE reader_setting (  -- stage 4; no series and library = profile default
  id INTEGER PRIMARY KEY,
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  series_id INTEGER REFERENCES series(id) ON DELETE CASCADE,
  library_id INTEGER REFERENCES library(id) ON DELETE CASCADE,
  device_name TEXT,
  settings_json TEXT NOT NULL,
  CHECK (series_id IS NULL OR library_id IS NULL)
);
CREATE TABLE universe (        -- stage 4; connects series of different kinds
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  sort_name TEXT NOT NULL
);
CREATE TABLE universe_item (
  id INTEGER PRIMARY KEY,
  universe_id INTEGER NOT NULL REFERENCES universe(id) ON DELETE CASCADE,
  series_id INTEGER REFERENCES series(id) ON DELETE CASCADE,
  work_id INTEGER REFERENCES work(id) ON DELETE CASCADE,
  UNIQUE (universe_id, series_id),
  UNIQUE (universe_id, work_id),
  CHECK ((series_id IS NULL) <> (work_id IS NULL))
);
CREATE TABLE series_relation ( -- stage 5
  from_series_id INTEGER NOT NULL REFERENCES series(id) ON DELETE CASCADE,
  to_series_id INTEGER NOT NULL REFERENCES series(id) ON DELETE CASCADE,
  kind TEXT NOT NULL,
  PRIMARY KEY (from_series_id, to_series_id, kind),
  CHECK (from_series_id <> to_series_id)
);
CREATE TABLE saved_filter (    -- stage 5; ADR-0040 will set the definition format
  id INTEGER PRIMARY KEY,
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  definition TEXT NOT NULL,
  is_pinned INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE podcast_feed (    -- stage 10
  id INTEGER PRIMARY KEY,
  series_id INTEGER NOT NULL UNIQUE REFERENCES series(id) ON DELETE CASCADE,
  library_id INTEGER NOT NULL REFERENCES library(id) ON DELETE CASCADE,
  url TEXT NOT NULL,
  auto_download INTEGER NOT NULL DEFAULT 0,
  keep_last INTEGER,
  checked_at INTEGER
);
CREATE TABLE podcast_episode ( -- an episode can exist without a file
  work_id INTEGER PRIMARY KEY REFERENCES work(id) ON DELETE CASCADE,
  feed_id INTEGER NOT NULL REFERENCES podcast_feed(id) ON DELETE CASCADE,
  guid TEXT NOT NULL,
  media_url TEXT NOT NULL,
  published_at INTEGER,
  duration_ms INTEGER,
  UNIQUE (feed_id, guid)
);
CREATE TABLE annotation (      -- bookmarks, highlights, notes
  id INTEGER PRIMARY KEY,
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  rendition_id INTEGER NOT NULL REFERENCES rendition(id),
  start_json TEXT NOT NULL,
  end_json TEXT,
  note TEXT,
  created_at INTEGER NOT NULL
);
```

## 7. API sketch

| Method | Path | Description |
|---|---|---|
| POST | `/api/v1/tokens` | login and password, or a one-time code, for a device token |
| POST | `/api/v1/pairing-codes` | one-time link for a device such as Mihon; the code is exchanged for a token at `/tokens` |
| DELETE | `/api/v1/tokens/{id}` | revoke |
| GET, POST, PATCH, DELETE | `/api/v1/profiles/...` | account profiles, library scope, PIN |
| GET, POST, PATCH, DELETE | `/api/v1/users/...` | accounts, invitations, roles and scope (admin) |
| POST | `/api/v1/libraries/{id}/scans` | start a scan (admin) |
| GET | `/api/v1/series?q=&cursor=` | list and search series |
| GET | `/api/v1/works?q=&kind=&series_id=&library_id=&cursor=` | works, also without a series |
| GET | `/api/v1/works/{id}` | a work with its editions and their renditions |
| PATCH | `/api/v1/editions/{id}` | correct the edition, line and coverage (admin) |
| GET | `/api/v1/renditions/{id}` | details, `kind`, `format`, `capabilities` |
| GET | `/api/v1/renditions/{id}/pages/{n}` | page image, `n` from 0 (`pages` capability) |
| GET | `/api/v1/renditions/{id}/files/{part}` | the original with HTTP Range (`file` capability), from stage 4 |
| GET | `/api/v1/renditions/{id}/thumbnail` | thumbnail |
| GET, PUT | `/api/v1/renditions/{id}/progress` | position, `fraction`, event time |
| GET, PUT | `/api/v1/shelf/...` | status, rating, dates, from stage 5 |
| PUT, DELETE | `/api/v1/trackers/{provider}/account` | connect and disconnect, from stage 5 |
| GET, PUT | `/api/v1/trackers/{provider}/links/...` | suggest and confirm links, from stage 5 |

Profile: the `X-Profile-Id` header or the profile assigned to the token. Errors: `application/problem+json`. Pagination: cursor. The client picks a reader by `format` and `capabilities`, and shows an unknown format as unsupported.

## 8. Stages and acceptance criteria

Every stage also has to meet ADR-0062 (code) and, from stage 4, ADR-0063 (accessibility).

### Stage 0: foundation
- Both repositories, CI (`fmt`, `clippy`, tests, `cargo-deny`), migrations, `PROVENANCE.md`.
- **Model test:** save and read in the database a work with two editions, one of which has an EPUB and a PDF, a multi-file audiobook in another library, a comic in two series, a Deluxe volume covering three regular volumes, a magazine issue, a podcast episode without a file, a reread, progress in every format, and two profiles of one account with separate progress and library scope.
- **Done when** CI and the model test are green, and ADRs 0006–0009, 0011–0013, 0015–0018, 0021, 0026, 0032, 0033, 0037, 0038, 0041 and 0062 are settled.

### Stage 1: scanner
- CBZ, natural page sorting, ComicInfo.xml, incremental scan.
- Folder watching and periodic scan (ADR-0042).
- **Done when** a second scan without changes doesn't open archives, a moved file keeps its rendition and progress, browsing the catalogue doesn't read files from the library, a manually corrected edition survives a rescan, a damaged ZIP doesn't stop the scan, and an unmounted disk doesn't mark the whole library as missing.

### Stage 2: comics API
- Endpoints from section 7, `openapi.json` checked in CI.
- Saving reading history (ADR-0041), backups (ADR-0043), list of duplicates by hash.
- **Done when** integration tests pass the full path: token, series, page, saving and reading progress. Two profiles don't see each other's progress, someone else's profile is rejected, and content outside a profile's scope returns 404, also for thumbnails and files.

### Stage 3: Mihon
- **First a technical trial:** can the extension alone send progress back? It may need a tracker in the Mihon app. Record the result in ADR-0014.
- **Done when** you can browse, search and read in Mihon. Progress synchronization depends on the trial result.

### Stage 4: Flutter app
- **First a Flutter Web accessibility trial** (ADR-0005, ADR-0063).
- Client generated from OpenAPI, library, comic reader, offline mode, choosing and correcting editions.
- Source texts in English, first translation Polish (ADR-0054).
- `packages/design` based on Material 3 Expressive (ADR-0035). First check the `material_ui` changelog again.
- Reader: webtoon, double page, page thumbnails, moving to the next volume, settings per series (ADR-0044).
- Collections and reading lists (ADR-0039), universes (ADR-0059).
- **Done when** manga opens right to left without changing comic settings, progress saved offline reaches the server after the network returns, and the main paths pass the ADR-0063 checks.

### Stage 5: shelf and trackers
- Profile shelf, send queue, MangaBaka adapter (ADR-0027, 0028, 0029).
- Relations between series (ADR-0039), saved filters (ADR-0040), statistics, bulk editing and a table view for the administrator.
- First check the points listed in ADR-0028 in MangaBaka's `/api.json`.
- **Done when** finishing a volume reaches MangaBaka, a Deluxe volume covering volumes 1–3 sends 3, higher remote progress isn't moved back, a MangaBaka outage doesn't block reading, and the token doesn't appear in the API or logs.

### Stage 6: audiobooks
- Migration: table of contents, authors, identifiers.
- Streaming with HTTP Range, chapters, background playback, offline. Then Android Auto and CarPlay.
- Bookmarks with a note (ADR-0047) and a chapter editor that saves to the database.
- Online metadata (ADR-0045) and the review queue (ADR-0046).
- **Done when** a manual correction survives fetching metadata, and a bookmark returns to the right second after switching devices.

### Stage 7: PDF
- Cover, metadata and table of contents on the server, reader in the app (ADR-0022).
- **Done when** a PDF can be read and searched offline, progress returns to the same page on another device, changing the kind to comic keeps progress, and a damaged PDF doesn't stop the server.

### Stage 8: EPUB and shared progress
- **First an engine trial** by the criteria in ADR-0024.
- OPF metadata, cover, table of contents, reader, highlights with search and export (ADR-0023, ADR-0047), line spacing, text width and columns. Finally, shared progress with an audiobook (ADR-0010).
- **Done when** progress returns to the same fragment despite a different font, line spacing and screen, ten font changes without reading don't move the position, replacing a file with a corrected one under another name keeps the place and history, scripts in the EPUB don't run, and switching to the audiobook opens the right chapter.

### Stage 9: integrations
- More trackers, such as Hardcover for books. Each has its own ADR.
- OPDS, KOReader, Kobo, sending to Kindle by email, importing CBL lists.
- Import from other servers only through their documented API (ADR-0052).

### Stage 10: extensions
- Magazines and podcasts (ADR-0037, ADR-0038).
- Text in time with a recording (ADR-0048), full-text search (ADR-0053), MOBI, AZW3 and FB2 (ADR-0049).
- Age limits (ADR-0050) and OIDC (ADR-0051). They can come earlier if needed.

### Screen prototype

Clickable prototype: <https://claude.ai/artifact/764FQ3rpoaCx1gvRqkkMx5> (private until the owner shares it, still in Polish). It shows layout, content and transitions. It is written in HTML, so it is a pattern, not code to port. ADR-0030 and ADR-0031 describe the decisions. It hasn't been tested against ADR-0063.

| Screen | Stage |
|---|---|
| Sign-in, choosing and editing a profile, account, server users, library, search, series and editions, correcting an edition | 4 |
| Comic reader, downloads, settings, server libraries | 4 |
| Shelf, trackers | 5 |
| Audiobook player | 6 |
| PDF reader | 7 |
| Ebook reader, switching between text and audiobook | 8 |

The prototype shows the full scope. In stage 4, hide features that don't exist yet.

Prototype data that the schema doesn't have yet: the limit and state of downloaded files (only local to the app).

## 9. Risks

| Risk | What we do |
|---|---|
| The Mihon extension can't save progress | a trial at the start of stage 3; if needed, stage 4 right after it |
| Hashing strains an HDD | hash in the background, limited concurrency |
| Malicious archives | limits on size and number of entries, no unpacking to disk |
| Malicious PDFs and EPUBs | PDFium in a separate process, EPUB scripts disabled |
| A weak EPUB reader | engine trial before stage 8; the position doesn't depend on the engine |
| Flutter Web is too heavy or not accessible enough | trial before stage 4; if needed, a different choice in ADR-0005 |
| A tracker overwrites a user's history | read before write, never move back, import only on request |
| Files don't state the edition | manual and bulk editing, fields locked against overwriting |
| Too large a scope | nothing outside the MVP before the end of stage 3 |

## 10. Decisions for the owner

1. Accept or change ADRs with the status "Proposed".

## 11. First task

Carry out stage 0. Start by reading the README in the `adr` repository. Don't write the scanner before the model test passes.
