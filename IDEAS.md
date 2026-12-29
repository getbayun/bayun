# Needs from a review of similar projects

As of 2026-12-26. This describes needs in our own words. It isn't a specification of other people's solutions. Sources are in `PROVENANCE.md`.

Letters: **K** Komga, **V** Kavita, **A** Audiobookshelf, **B** BookOrbit. The list covers what the reviewed pages describe, so a missing letter doesn't prove that the feature isn't there.

**Status:** the owner accepted all of section 2, plus podcasts and magazines (ADR-0036, ADR-0037). The stages in `HANDOFF.md` take priority over the "Stage" column here.

## 1. Already in the plan

| Need | Where | In Bayun |
|---|---|---|
| Separate progress for each person | K V A B | ADR-0032 |
| Limiting access to libraries | K V B | ADR-0033 |
| Correcting metadata | K V A B | ADR-0026, stages 2 and 4 |
| Comic, PDF and EPUB readers | K V A B | stages 4, 7, 8 |
| Single volumes without a series | K | ADR-0007 |
| Sending progress and ratings to trackers | V (paid add-on) | ADR-0027, 0028 |
| A "want to read" list | V | shelf, "Planned" status |
| Listening and reading offline in the app | A B | stages 4 and 6 |
| Sleep timer, speed, chapters | A | stage 6 |
| Highlights and notes | V B | `annotation` table, stage 8 |
| OPDS, Kobo, KOReader | K V B | stage 9 |
| Own API | K V | ADR-0011 |

## 2. Accepted into the plan

| No. | Need | Where | Proposal | Stage |
|---|---|---|---|---|
| 1 | A set of related series | K V B | collections, private or shared | 4 |
| 2 | Reading in a set order, also across series | K V | reading lists, CBL import later | 4 |
| 3 | Seeing that a series has a sequel or spin-off | V | relations between series and works | 5 |
| 4 | Different reader settings for manga and comics | V | settings per series, library and device | 4 |
| 5 | Webtoon mode and two pages side by side | K V B | reader modes | 4 |
| 6 | Page thumbnails for quick jumps | K | page overview in the reader | 4 |
| 7 | A saved filter on the home screen | V B | saved filters | 5 |
| 8 | New files appear on their own | V | folder watching, with a periodic scan as a safeguard | 1 or 2 |
| 9 | Bookmarks with a note in an audiobook | A (client apps) | use `annotation` | 6 |
| 10 | Correcting audiobook chapters | A | an editor that saves to the database, not the file | 6 |
| 11 | Scheduled backups | A | database backup without stopping the server | 2 |
| 12 | Detecting duplicate files | K | a list by hash, without deleting | 2 |
| 13 | Metadata and covers from the internet | V A B | a separate ADR: sources and their licenses | 5 or 6 |
| 14 | Reading history and statistics | A B | see section 5 | recorded from 2, screen later |
| 15 | Sending a book to an e-reader | V A B | email to Kindle | 9 |
| 16 | Age limits | K V | an addition to library access | later |
| 17 | Signing in with an external account | V B | OIDC | later |
| 18 | Searching the full text of books | – | our idea, SQLite FTS | after 8 |
| 19 | Review queue: new files wait for their data to be confirmed | B | review in the database, files stay in place | 5 or 6 |
| 20 | Overwrite rules for each metadata field | B | an extension of `locked_fields` | with 13 |
| 21 | Text highlighted in time with a recording | B | EPUB with an audio overlay (Media Overlays), after ADR-0024 | after 8 |
| 22 | Precise switching between text and recording | B | sentence map from such an EPUB as a second method in ADR-0010 | after 8 |
| 23 | Searching and exporting highlights | B | one highlights screen, export to Markdown | 8 |
| 24 | Line spacing, text width and columns | B | EPUB reader settings | 8 |
| 25 | Moving to the next volume automatically | B | comic reader, can be turned off | 4 |
| 26 | Bulk editing, table view | B | administrator panel | 5 |
| 27 | Date of first publication next to the edition date | B | a new field in `work` | **0** |
| 28 | Moving data from another server | B | import, needs an ADR | 9 |
| 29 | Rereading as a separate read | B | follows from reading history, section 5 | recorded from 2 |
| 30 | Syncing books with Hardcover | B, V | a candidate from ADR-0028 | 9 |
| 31 | MOBI, AZW3, FB2 | B | conversion or separate parsers, needs an ADR | after 8 |
| 32 | Faster thumbnails and pages, also of very large images | – | see below | later |

About no. 32: the server makes no thumbnail of an image that is too large for its memory. For a PNG or JPEG XL that is over 40 million pixels, for a WebP over about 35 million, and about 23 million when it is transparent. A JPEG gets further, because the server unpacks it at a smaller size (ADR-0096), but a progressive one in full colour still ends at about 42 million. A PNG could be read row by row. The time it takes to make and load images needs another look too.

## 3. Left out

| Need | Where | Reason |
|---|---|---|
| Merging audio files and writing tags to them | A | breaks the rule that files are read-only |
| Removing unwanted pages from archives | K | same; we can hide them in the reader |
| Importing files into series folders | K | same |
| Public listening links | A | legal and security risk |
| Community reviews and recommendations | V | need an external service |
| AI features, achievements and streaks | B | outside the project's goal |
| Book requests | B | outside the project's goal |
| Theme gallery | V | first a good light and dark theme |

## 4. What sets us apart

BookOrbit is the closest match to our plan. It already has comics, ebooks, PDF, audiobooks, mobile apps and editions. So "one server for everything" alone doesn't set us apart.

| Area | What already exists | What is left for us |
|---|---|---|
| Editions | B connects editions of one book, each with its own progress. V describes an edition as a relation between series | edition number, publication lines and volume coverage. B itself says it can't show which chapters a collected volume contains |
| Manga trackers | V sends to MangaBaka, AniList and MAL in a paid add-on. The reviewed pages of B describe only Hardcover | MangaBaka for free and correct counting of Deluxe volumes |
| Ebook and audiobook | B connects positions when there is a special EPUB with a recording and a sentence map | switching by chapter for ordinary files |
| Manga | B can't set the reading direction for a whole series | direction from metadata and settings per series |
| Households | B has accounts and permissions | several profiles on one account |
| Mobile app | B has iOS, Android and Apple Watch | having an app isn't enough |

Conclusion: the strongest direction is **manga and comics with proper support for editions and trackers**, with books and audio alongside.

## 5. Effect on the data model

- Collections, lists, relations and saved filters are new tables. They don't change the first migration.
- **Reading history is the exception.** The `progress` table keeps only the latest state, and the past can't be reconstructed. If statistics are ever to exist, events have to be recorded from stage 2, with an option to turn this off for a profile.
- **The date of first publication** belongs to the work, and the edition date to the edition. The field is worth adding right away, because it affects sorting and matching editions.
- Podcasts and magazines fit the model as new kinds. An episode can exist without a file, and the server manages files only in a podcast library (ADR-0038).
