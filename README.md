<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo/png/logo-engraving-on-dark.png">
    <img src="assets/logo/png/logo-engraving-on-light.png" alt="Bayun" width="420">
  </picture>
</p>

Bayun is a self-hosted library server for comics, manga, ebooks and audiobooks, with one app for mobile and web.

> **Status: early development.** The server scans libraries of comics and has accounts and profiles, but it doesn't send any comics to read yet. The [roadmap](https://github.com/orgs/getbayun/projects/1) shows what comes next.

## What we are building

- One server and one app instead of a separate setup for each format.
- Real editions: a first edition, a revised edition and a deluxe volume that collects volumes 1–3 can sit side by side.
- Built-in tracker sync, starting with MangaBaka.
- Switching between an ebook and its audiobook at the matching chapter.
- Accounts with several reader profiles, each with its own progress.

Comics in CBZ come first. PDF, EPUB and audiobooks follow in later stages.

## Running the server

There are no releases yet, only the source code. With [rustup](https://rustup.rs) installed and an existing folder for the database:

```sh
BAYUN_DATA_DIR=./data cargo run --release    # PowerShell: $env:BAYUN_DATA_DIR = "./data"; cargo run --release
```

The server then answers at <http://127.0.0.1:7296/health>. Ctrl+C stops it.

Create an account in a second terminal. The command asks for a password:

```sh
BAYUN_DATA_DIR=./data cargo run --release -- admin create tavi    # PowerShell: $env:BAYUN_DATA_DIR = "./data"; cargo run --release -- admin create tavi
```

`admin reset-password tavi` sets a new password. It doesn't disconnect devices.

| Variable | Meaning | Default |
|---|---|---|
| `BAYUN_DATA_DIR` | folder for the database, has to exist | none, required |
| `BAYUN_LISTEN` | IP address and port | `127.0.0.1:7296` |
| `BAYUN_TRUSTED_PROXIES` | IP addresses of proxies in front of the server, with commas between them | none |
| `BAYUN_LOG` | `error`, `warn`, `info`, `debug` or `trace` | `info` |

Quiet hours of a library, when its periodic scan may start, are in the time zone of the system. In a container, set it with `TZ`, for example `TZ=Europe/Warsaw`.

The server speaks plain HTTP. Put a proxy with HTTPS in front of it before you open it to the internet, and add its address to `BAYUN_TRUSTED_PROXIES`. Otherwise all clients share one limit of sign-in attempts.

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
