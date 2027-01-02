# HANDOFF: Bayun, a library server for comics, ebooks and audiobooks

Date: 2027-01-02. Name: Bayun (ADR-0055). Domain: getbayun.com, GitHub: <https://github.com/getbayun> (ADR-0058). State: the data model, migrations and CI from stage 0 are in the code. The CBZ reader, the incremental scan and the series from ADR-0065 are ready, and so are the periodic scan and folder watching. That completes stage 1. In stage 2, the server starts, devices can sign in and be disconnected, and administrators manage accounts and libraries. The server scans the libraries and lists its jobs and the files that need attention, also from a Docker image that isn't published yet. Clients can browse and search series and works, get the pages and thumbnails of comics, and save progress and reading history. The server backs up its database, and administrators can correct editions and list identical files. That completes stage 2. In stage 3, a command on the server creates a link that connects a device, and the Mihon extension is published in our own store. That completes stage 3. In stage 4, the app connects to a server, shows the library, reads comics and, on Android, downloads them and reads them without the server. Its new versions come from GitHub, and early ones come out by themselves as a second app, Bayun Dev. The newest stable version, 0.1.1, can't open comics yet.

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
| `website` | getbayun.com: the home page, the page that adds the Mihon extension, and the files that Mihon and the app read |
| `mihon` | Mihon extension (Kotlin), from stage 3 |
| `bayun-dev` | the workflow that releases Bayun Dev, without code of the app (ADR-0094) |
| `purr` | package for Flutter: long downloads with one notification, for any app (ADR-0101) |
| `.github` | profile page of the organization and the security policy |

```text
bayun/
  crates/
    domain/     # types and rules, no I/O
    storage/    # SQLx, migrations
    scanner/    # scan, file matching
    formats/    # CBZ, ComicInfo; later EPUB, PDF, audio
    api/        # Axum, auth, OpenAPI
    server/     # executable, configuration
                # a crate is created with its first code; so far: all of these
  apps/client/  # Flutter: mobile and web
  packages/design/      # M3 Expressive and bookshelf widgets
  packages/m3e/         # M3 Expressive components ported from Compose, Apache-2.0
  packages/app_installer/ # installs a new version on Android
  packages/api_client/  # Dart client generated from OpenAPI
```

## 4. Decisions

| ADR | Decision | Status |
|---|---|---|
| 0001 | ADRs in a separate repository | Accepted |
| 0002 | Clean room | Accepted |
| 0003 | Server in Rust with Axum | Accepted |
| 0004 | Mobile app in Flutter | Accepted |
| 0005 | Web app in Flutter Web | Accepted |
| 0006 | SQLite with SQLx | Accepted |
| 0007 | Data model | Accepted |
| 0008 | File identity | Accepted |
| 0009 | Progress position | Accepted |
| 0010 | Shared progress for ebooks and audiobooks | Proposed |
| 0011 | REST and OpenAPI | Accepted |
| 0012 | Device tokens | Accepted |
| 0013 | CBZ-only MVP | Accepted |
| 0014 | Mihon as the first client | Accepted |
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
| 0030 | Visual language of the app | Accepted |
| 0031 | Navigation and layout on different screens | Accepted |
| 0032 | Accounts and profiles | Accepted |
| 0033 | Roles and library access | Accepted |
| 0034 | The clean room covers every similar project | Accepted |
| 0035 | Theme based on Material 3 Expressive | Accepted |
| 0036 | Accepting the list of ideas | Accepted |
| 0037 | Podcasts and magazines in the model, support later | Accepted |
| 0038 | Podcast and magazine model | Accepted |
| 0039 | Collections, reading lists and relations | Proposed |
| 0040 | Saved filters | Open |
| 0041 | Reading history | Accepted |
| 0042 | Detecting file changes | Accepted |
| 0043 | Backups | Accepted |
| 0044 | Reader settings | Accepted |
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
| 0063 | Accessibility is a requirement | Accepted |
| 0064 | Strict tables and time in milliseconds | Accepted |
| 0065 | How a CBZ file gets into the catalogue | Accepted |
| 0066 | CC0-1.0 and BSL-1.0 for folder watching | Accepted |
| 0067 | Volumes and chapters in one series | Accepted |
| 0068 | Brackets, volumes and ranges in names | Accepted |
| 0069 | A CBZ is recognised by its list of contents | Accepted |
| 0070 | A table of pages and permanent IDs | Accepted |
| 0071 | Rules of the API | Accepted |
| 0072 | Running the server | Accepted |
| 0073 | Scan queue, quiet hours and the list of jobs | Accepted |
| 0074 | Creating thumbnails | Accepted |
| 0075 | Pages for devices without JPEG XL | Accepted |
| 0076 | More titles of a series, and search | Accepted |
| 0077 | How progress becomes a reading | Accepted |
| 0078 | How the Mihon extension works | Accepted |
| 0079 | Publishing the Mihon extension | Accepted |
| 0080 | What the app is built from | Accepted |
| 0081 | Layout of the app's code | Accepted |
| 0082 | Our own Material 3 Expressive components | Accepted |
| 0083 | Signing in in a browser | Accepted |
| 0084 | The web app comes from the server | Accepted |
| 0085 | Connecting with a link or a QR code | Accepted |
| 0086 | Progress in lists, and what to read next | Accepted |
| 0087 | Fonts for other scripts in a browser | Accepted |
| 0088 | Releases and updates of the app | Accepted |
| 0089 | Moving through long lists | Accepted |
| 0090 | The comic reader | Accepted |
| 0091 | A new version of the web app | Accepted |
| 0092 | Full screen in a browser | Accepted |
| 0093 | Thumbnails of pages | Accepted |
| 0094 | Bayun Dev, a second app with early versions | Accepted |
| 0095 | The client says which image formats it can show | Accepted |
| 0096 | Thumbnails of large JPEG pages | Accepted |
| 0097 | Downloads in the app | Accepted |
| 0098 | The app's database and progress without a network | Accepted |
| 0099 | Thumbnails come after the pages of a download | Accepted |
| 0100 | What starts an early version | Accepted |
| 0101 | Downloads that a person starts go through purr | Accepted |
| 0102 | The app keeps covers on the device | Accepted |

## 5. MVP scope

**In:** CBZ scanner with ComicInfo.xml, SQLite, accounts, profiles, library access and tokens, series list, search, pages, thumbnails, saving progress and history, folder watching, duplicates, backups, edition data with manual correction, Mihon extension, Docker image.

**Later, but the model and API are ready from stage 0:** trackers (ADR-0025), audio, PDF, EPUB (ADR-0020).

**Out:** CBR (for good, the scan only counts the skipped files), MOBI, AZW3, FB2, online metadata, OPDS, Kobo, KOReader, an extensive web app.

## 6. Database schema

The main schema and the reading history are in the first migration: [`crates/storage/migrations/0001_initial_schema.sql`](crates/storage/migrations/0001_initial_schema.sql). The second one connects folders with series and saves what the scanner recognised, the third one adds how often a library is scanned, the fourth one whether a number is a volume or a chapter, the fifth one quiet hours, finished scans and files that need attention, and the sixth one more titles of a series and titles for search. The migrations are the only source of truth for tables that exist.

- Tables are `STRICT`, so SQLite checks column types (ADR-0064).
- `*_at` and `missing_since` are Unix time in milliseconds, UTC. `mtime_ns` is in nanoseconds.
- The reading history tables came with stage 0, because the model test covers a reread. The API uses them from stage 2 (ADR-0041). `reading_rules.rs` in `bayun-storage` decides when a reading begins and ends (ADR-0077), and nothing else writes readings.

### Model rules

- Hierarchy: `work` → `edition` → `rendition` → `file`.
- An edition is an edition in the publishing sense, such as "1st edition". A rendition is that edition in one format, with one position space and its own progress.
- A Deluxe or omnibus volume is a separate work in the same series. `edition_coverage` says which volumes or chapters it contains (ADR-0026).
- An edition that contains volumes makes its work a collected volume, which has no number in the series of its folder. Coverage in chapters doesn't (ADR-0067).
- Volumes covered by a finished collected volume have the computed state "read in …". Don't save progress or history for them (ADR-0026).
- An account is for signing in, and a profile is a person who reads. Progress, shelf, trackers and annotations belong to the profile (ADR-0032).
- Library access must be granted. No entry means no access (ADR-0033).
- A magazine is a series of issues, and a podcast is a series of episodes. Both kinds are in the model, but their support comes in stage 10 (ADR-0037, ADR-0038).
- An empty edition means "unknown", not "first". The scanner doesn't overwrite manual corrections.
- `kind` says what the content is, and `format` how to open it (ADR-0021).
- Only files belong to a library. A work can have files in several libraries.
- The scanner never deletes a rendition with progress, history or annotations. When merging renditions, move these to the target (ADR-0008).
- A folder is a series, and `series_folder` remembers which one. In `series_work`, `from_folder = 1` marks the place that the scanner chose and may change (ADR-0065).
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
CREATE TABLE page_setting (  -- ADR-0044; for exactly one series, work or library
  id INTEGER PRIMARY KEY,
  profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
  series_id INTEGER REFERENCES series(id) ON DELETE CASCADE,
  work_id INTEGER REFERENCES work(id) ON DELETE CASCADE,  -- counts only for a work without a series
  library_id INTEGER REFERENCES library(id) ON DELETE CASCADE,
  mode TEXT CHECK (mode IN ('left_to_right','right_to_left','vertical_strip')),
  first_page_alone INTEGER CHECK (first_page_alone IN (0, 1))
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
| GET, POST | `/api/v1/tokens` | connected devices; login and password for a device token |
| POST | `/api/v1/tokens/pair` | a one-time code for a device token |
| POST | `/api/v1/pairing-codes` | one-time link for a device such as Mihon; the code is exchanged for a token at `/tokens/pair` |
| DELETE | `/api/v1/tokens/{id}` | revoke |
| GET | `/api/v1/account` | the account of the device and the libraries it can share |
| GET, POST, PATCH, DELETE | `/api/v1/profiles/...` | account profiles and their library scope; PIN from stage 4 |
| GET | `/api/v1/server` | the version of the server, for connected devices (ADR-0088) |
| GET | `/api/v1/libraries` | libraries of the profile in `X-Profile-Id` |
| GET, PUT | `/api/v1/libraries/{id}/page-settings`, `/api/v1/series/{id}/page-settings`, `/api/v1/works/{id}/page-settings` | how the profile reads comics there, such as the direction (ADR-0044) |
| GET, POST, PATCH, DELETE | `/api/v1/admin/accounts/...` | accounts, roles and scope (admin); invitations from stage 4 |
| GET, POST, PATCH, DELETE | `/api/v1/admin/libraries/...` | libraries and their folders (admin) |
| POST | `/api/v1/admin/libraries/{id}/scans` | ask for a full scan; it joins one that already waits (admin) |
| GET | `/api/v1/admin/libraries/{id}/problems` | files that need attention (admin) |
| GET | `/api/v1/admin/jobs?state=&library_id=&needs_attention=&cursor=` | what the server does in the background (admin) |
| GET | `/api/v1/admin/server` | the time zone of the server and the size of the cache (admin) |
| GET | `/api/v1/series?q=&library_id=&cursor=` | list and search series, with the number of read works |
| GET | `/api/v1/series/letters?q=&library_id=` | the first letters of the series, with their number and the cursor of the place where each one starts (ADR-0089) |
| GET | `/api/v1/series/{id}` | a series with all its titles |
| GET | `/api/v1/series/{id}/ranges?library_id=` | the same for ranges of numbers in a series |
| POST | `/api/v1/admin/series/{id}/titles` | add a title to a series (admin) |
| DELETE | `/api/v1/admin/titles/{id}` | delete an added title (admin) |
| GET | `/api/v1/works?q=&kind=&series_id=&without_series=&library_id=&cursor=` | works, also without a series, with the place of the profile |
| GET | `/api/v1/continue-reading?cursor=` | the started or the next work of each series, the last read first (ADR-0086) |
| GET | `/api/v1/works/{id}` | a work with its editions and their renditions |
| PATCH | `/api/v1/admin/editions/{id}` | correct the edition, line and coverage (admin); a scan leaves the sent fields alone |
| GET | `/api/v1/admin/duplicates?library_id=&cursor=` | groups of identical files, the largest first (admin) |
| GET | `/api/v1/renditions/{id}` | details, `kind`, `format`, `capabilities`, `right_to_left`, and `pages` with their dimensions (`null` until known) |
| GET | `/api/v1/renditions/{id}/pages/{n}` | the original page image, `n` from 0, with an `ETag` (`pages` capability); as a JPEG when the client can't show the format (ADR-0095) |
| GET | `/api/v1/renditions/{id}/pages/{n}/thumbnail` | a small JPEG of a page, made when asked (ADR-0093) |
| GET | `/api/v1/renditions/{id}/files/{part}` | the original with HTTP Range (`file` capability), from stage 4 |
| GET | `/api/v1/renditions/{id}/thumbnail?size=&version=` | a thumbnail, `small` or `large`; series, works and renditions give its address in `cover` |
| GET, PUT | `/api/v1/renditions/{id}/progress` | position, `fraction`, whether it is read, how many times; `PUT` sends the position and its time; also in `progress` of a rendition |
| DELETE | `/api/v1/renditions/{id}/progress?marked_at=` | mark as not read |
| GET, POST | `/api/v1/renditions/{id}/readings` | the readings of a profile, or begin a new one |
| POST | `/api/v1/renditions/{id}/sessions` | save one sitting |
| DELETE | `/api/v1/readings/{id}`, `/api/v1/readings` | delete one reading, or the whole history of a profile |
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
- Saving reading history (ADR-0041), backups (ADR-0043), list of duplicates by fingerprint (ADR-0069).
- `Scans` runs one scan at a time on the whole server, keeps the last finished ones and lists the files that need attention (ADR-0073). The limit on watched folders is only in the log.
- JPEG XL pages: thumbnails need a decoder, and older devices may need the page in another format. The second one changes the rule of sending the original, so it needs an ADR first.
- Works in a series are sorted like this: volumes, then chapters together with numbers of an unknown unit, then works without a number. Inside each group, by `number_sort` with empty values last, then by `sort_name` (ADR-0067). Different titles can have equal sorting keys, such as "Übung" and "Ubung", so every list also needs the identifier at the end.
- The years of a series are computed from the dates of its editions.
- Quiet hours of a library limit only the periodic scan. The first scan after a start, watching and a manual scan work at any time (ADR-0073).
- **Done when** integration tests pass the full path: token, series, page, saving and reading progress. Two profiles don't see each other's progress, someone else's profile is rejected, and content outside a profile's scope returns 404, also for thumbnails and files.

### Stage 3: Mihon
- The trial showed that an extension can't send progress back, so it is only for reading (ADR-0014). ADR-0078 describes how it works.
- `bayun admin pair` creates the link that connects a device. Since stage 4 the app does it too.
- People install the extension from our store, `https://getbayun.com/mihon/index.json`. A version tag in the `mihon` repository builds a release, and the owner approves its signature and publishes it (ADR-0079).
- Everything on the list of ADR-0078 works on a tablet and a phone, in Mihon 0.21.3. Known limits:
  - When a series has volumes and chapters, Mihon can show a wrong number of missing chapters, because it also counts works without a number.
  - A comic with pages in AVIF can be read, but has no cover (ADR-0074).
  - Mihon keeps the connection after the extension is removed. Only deleting the device on the server disconnects it.
- **Done when** you can browse, search and read in Mihon.

### Stage 4: Flutter app
- The accessibility trial of Flutter Web passed, so one codebase serves mobile and web (ADR-0005, ADR-0063).
- Client generated from OpenAPI, library, comic reader, offline mode, choosing and correcting editions.
- Source texts in English, first translation Polish (ADR-0054).
- `packages/design` based on Material 3 Expressive (ADR-0035). First check the `material_ui` changelog again.
- Reader: webtoon, double page, page thumbnails, moving to the next volume, settings per series (ADR-0044).
- Volumes covered by a finished collected volume show "read in Deluxe 1" and don't return as next to read (ADR-0026). The server computes it for each profile from the saved coverage.
- Collections and reading lists (ADR-0039), universes (ADR-0059).
- **Done when** manga opens right to left without changing comic settings, progress saved offline reaches the server after the network returns, volumes 1–3 show as read in a finished Deluxe volume that covers them, and the main paths pass the ADR-0063 checks.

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

The owner has a private clickable prototype in Polish. It shows layout, content and transitions. It is written in HTML, so it is a pattern, not code to port. ADR-0030 and ADR-0031 describe the decisions. It hasn't been tested against ADR-0063.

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
| The Mihon extension can't save progress (confirmed) | stage 4 right after stage 3 |
| Reading strains an HDD | files recognised by the list in the ZIP (ADR-0069), one file read at a time in the background |
| Malicious archives | limits on size and number of entries, no unpacking to disk |
| Malicious PDFs and EPUBs | PDFium in a separate process, EPUB scripts disabled |
| A weak EPUB reader | engine trial before stage 8; the position doesn't depend on the engine |
| Flutter Web is too heavy or not accessible enough | the trial passed; every new version of Flutter goes through the test with NVDA (ADR-0005) |
| A tracker overwrites a user's history | read before write, never move back, import only on request |
| Files don't state the edition | manual and bulk editing, fields locked against overwriting |
| Too large a scope | nothing outside the MVP before the end of stage 3 |

## 10. Decisions for the owner

1. Accept or change ADRs with the status "Proposed".

## 11. Next task

Finish reading offline ([issue 65](https://github.com/getbayun/bayun/issues/65)). The app already downloads comics on Android, also in the background, reads them without the server and sends the progress later. What is left is checking and fixing long downloads on real devices. Next comes choosing and correcting editions ([issue 66](https://github.com/getbayun/bayun/issues/66)). CI tests the app with a real server and NVDA. The stages are in the [roadmap](https://github.com/orgs/getbayun/projects/1).
