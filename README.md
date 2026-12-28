<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo/png/logo-engraving-on-dark.png">
    <img src="assets/logo/png/logo-engraving-on-light.png" alt="Bayun" width="420">
  </picture>
</p>

Bayun is a self-hosted library server for comics, manga, ebooks and audiobooks, with one app for mobile and web.

> **Status: early development.** The server scans libraries of comics, has accounts and profiles, and sends pages and covers. You can read them in Mihon with [our extension](https://github.com/getbayun/mihon), but our own app isn't ready yet. The [roadmap](https://github.com/orgs/getbayun/projects/1) shows what comes next.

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

`admin pair tavi https://bayun.example.org` prints a link that connects Mihon to the server at this address. It works once, within 10 minutes. When the account has more than one profile, add the name of the one that will read at the end.

| Variable | Meaning | Default |
|---|---|---|
| `BAYUN_DATA_DIR` | folder for the database, has to exist | none, required |
| `BAYUN_CACHE_DIR` | folder for thumbnails, which can be deleted | `cache` in the data folder |
| `BAYUN_BACKUP_DIR` | folder for backups, has to exist when you set it | `backups` in the data folder |
| `BAYUN_WEB_DIR` | folder with the web app, the Docker image has it already | none, only the API |
| `BAYUN_LISTEN` | IP address and port | `127.0.0.1:7296` |
| `BAYUN_TRUSTED_PROXIES` | IP addresses of proxies in front of the server, with commas between them | none |
| `BAYUN_LOG` | `error`, `warn`, `info`, `debug` or `trace` | `info` |

On Linux without Docker, also set `GLIBC_TUNABLES=glibc.malloc.mmap_threshold=131072`. Otherwise the server keeps hundreds of megabytes of memory after it makes thumbnails. The Docker image has it already.

### Docker

The image isn't published yet, so build it from the source code. It is made for amd64, the only platform we test:

```sh
docker build --tag bayun .
docker run --detach --name bayun --publish 127.0.0.1:7296:7296 --env TZ=Europe/Warsaw --volume bayun-data:/data --volume bayun-cache:/cache --volume /path/to/comics:/library:ro bayun
docker exec --interactive --tty bayun bayun admin create tavi
```

- `/library` is the path to give when you add the library. `:ro` mounts it read-only.
- Without `127.0.0.1:`, every device in your network can reach the server.
- The image has the web app: open the address of the server in a browser.
- Give the server a host name of its own, such as `bayun.example.org`. A browser sends the cookie of the web app also to other services on the same host name, only on another port (ADR-0083).
- The server runs as the user 65532, not as root. That user has to be able to read the library. If `/data` or `/cache` is a folder of yours instead of a volume, it also has to be able to write there. With such a folder, `--user` can pick another user.
- `BAYUN_TRUSTED_PROXIES` needs the address that the container sees. A proxy on the same computer, outside Docker, comes from the gateway of the Docker network, often `172.17.0.1`, and not from `127.0.0.1`. `docker network inspect bridge` shows it. A proxy in another container needs a fixed address.

### Backups

The server copies its database every day while it works, and keeps the last 7 copies. It also makes a copy before a new version changes the database, and keeps the last 3 of these. If that copy fails, the server doesn't start and the database stays as it was. The list of jobs shows the daily copies and why one failed.

A disk can fail as a whole, so set `BAYUN_BACKUP_DIR` to a folder on another disk. In Docker, add `--volume /path/to/backups:/backups --env BAYUN_BACKUP_DIR=/backups`. The user of the server has to be able to write there.

```sh
bayun backup create            # also while the server works, never deleted by the server
bayun backup list
bayun backup restore <name>    # only when the server is stopped
```

The commands need the same variables as the server. In Docker, create and list with `docker exec bayun bayun backup list`, and restore with a container that lives only for that command:

```sh
docker stop bayun
docker run --rm --volumes-from bayun bayun backup restore <name>
docker start bayun
```

Add `--env` and `--user` if the server's container has its own. The replaced database stays in the data folder as `bayun-replaced-<time>.db`. Delete it when you don't need it.

A backup has everything from the database: accounts, libraries, details of comics and reading history. Passwords and tokens are in it only as hashes, but logins, titles and history can be read, so keep it private. It doesn't have your comics or thumbnails. The server makes thumbnails again.

### Time zone and HTTPS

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
