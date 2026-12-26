<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo/png/logo-engraving-on-dark.png">
    <img src="assets/logo/png/logo-engraving-on-light.png" alt="Bayun" width="420">
  </picture>
</p>

Bayun is a self-hosted library server for comics, manga, ebooks and audiobooks, with one app for mobile and web.

> **Status: early development.** The data model is in place, but there is no server to run yet. The library scanner comes next.

## What we are building

- One server and one app instead of a separate setup for each format.
- Real editions: a first edition, a revised edition and a deluxe volume that collects volumes 1–3 can sit side by side.
- Built-in tracker sync, starting with MangaBaka.
- Switching between an ebook and its audiobook at the matching chapter.
- Accounts with several reader profiles, each with its own progress.

Comics in CBZ come first. PDF, EPUB and audiobooks follow in later stages.

## Principles

- **Self-hosted only.** No central service and no telemetry.
- **No paywall.** Every feature is available to everyone.
- **Your files stay untouched.** The server never edits, moves or deletes files in your library.
- **Accessible.** Accessibility is a requirement, not an extra. Our target is WCAG 2.2 AA.
- **Clean room.** We don't read or copy code from similar projects. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Tech

Rust (Axum, SQLite) on the server and Flutter for the mobile and web app.

## Documents

- [HANDOFF.md](HANDOFF.md): the full plan, data model and stages
- [IDEAS.md](IDEAS.md): needs collected from public pages
- [PROVENANCE.md](PROVENANCE.md): where the requirements come from
- [adr](https://github.com/getbayun/adr): every design decision

## License

The server is licensed under AGPL-3.0, and the app and API client under MPL-2.0. See [LICENSING.md](LICENSING.md).

## The name

Bayun is the storytelling cat of East Slavic folklore.
