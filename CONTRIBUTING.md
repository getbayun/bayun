# Contributing to Bayun

Bayun is in early development. Feedback on the plan and code contributions are welcome. Everyone who takes part follows the [code of conduct](CODE_OF_CONDUCT.md).

## Clean room rules

Bayun is written from scratch. These rules cover every server or app with a similar purpose, whatever its license. Examples are Komga, Kavita, Audiobookshelf, BookOrbit, Stump and Grimmory.

**You may use:**

- public websites and user documentation
- public API documentation
- file format specifications
- the behaviour of a running app, such as your own installation or a demo

**You may not use:**

- source code of those projects, including snippets in issues, pull requests and posts
- descriptions of how they are implemented, including automatic repository summaries
- their icons, texts, screen layouts or API names

If you have read or written code for one of those projects, say so in an issue before you work on a related area. We will find a part of Bayun where it doesn't matter.

Libraries that we use as dependencies are different: you may read their code.

## AI tools

The same rules apply. Give the tool our own specification, never a request to do something "like project X". You are responsible for what you submit.

## Before you write code

1. Describe the need in your own words in an issue.
2. If the need came from outside, add the source to `PROVENANCE.md`.
3. If it involves a design decision, propose an ADR in [adr](https://github.com/getbayun/adr) first. Implementation starts after the ADR is accepted.
4. Mention the ADR number in the pull request.

## Code

- Write clear, readable code. Simple beats clever.
- Keep rules separate from I/O so that they can be tested.
- Every bug fix comes with a test that fails without it.
- Don't commit books, comics or recordings as test files. Generate them or use public domain works.

## Build and test

[rustup](https://rustup.rs) installs the right Rust version from `rust-toolchain.toml` by itself.

```sh
cargo test
cargo fmt
cargo clippy --all-targets
```

Debug builds hold only file names and line numbers, which keeps the build folder small. To see variables in a debugger, set `CARGO_PROFILE_DEV_DEBUG=full` before the build.

CI treats warnings as errors. It also runs [cargo-deny](https://github.com/EmbarkStudios/cargo-deny) (licenses and advisories), [cargo-shear](https://github.com/Boshen/cargo-shear) (unused dependencies), [typos](https://github.com/crate-ci/typos) (spelling), [vacuum](https://github.com/daveshanley/vacuum) (description of the API), [zizmor](https://github.com/zizmorcore/zizmor) (workflow security), [hadolint](https://github.com/hadolint/hadolint) (Dockerfile) and [ShellCheck](https://github.com/koalaman/shellcheck) (shell scripts). Then it builds the Docker image and scans a small library with it.

### The app

The app is in `apps/client`, its look in `packages/design`, components ported from Compose in `packages/m3e` (ADR-0082), the installer of new versions on Android in `packages/app_installer` (ADR-0088) and the client of the API in `packages/api_client` (ADR-0081). It needs the exact version of [Flutter](https://docs.flutter.dev/install) from `pubspec.yaml`.

```sh
flutter pub get
dart format apps packages
flutter analyze
cd apps/client
flutter test
flutter run
```

Texts are in `lib/l10n/app_en.arb`, with a description for translators, and `app_pl.arb`. `flutter pub get` makes the code from them.

`e2e` tests the web build in a real browser with a real server: signing in, addresses, the keyboard and [axe](https://github.com/dequelabs/axe-core). It needs Node.js, and starts the server that you built, with a new, temporary database:

```sh
cargo build --package bayun-server
flutter build web --release --no-web-resources-cdn
cd e2e
npm ci
npx playwright install chromium
npm run browser
```

`npm run nvda` checks what the screen reader NVDA says. It works only on Windows and takes over the keyboard, so leave it to CI.

CI also checks the licenses of packages with [very_good_cli](https://github.com/VeryGoodOpenSource/very_good_cli), and builds the app for the web and Android. A pull request runs only the checks for the folders it changes.

Every week a workflow looks for a newer stable Flutter and opens an issue with the steps of the update. Gradle, the Android plugin and Kotlin change together with Flutter, and CI compares them with its template.

### Releases

The server and the app have one version and one release (ADR-0088).

1. In a pull request, change the version in `Cargo.toml` and `apps/client/pubspec.yaml`, where the number after `+` has to grow. Write what is new in `apps/client/release.json`, in English and Polish, and the oldest server that the app works with.
2. After the merge, push a tag with the same version, such as `git tag v0.1.0 && git push origin v0.1.0`.
3. The project owner approves the `Sign` job. It signs the app and prepares a draft of the release.
4. The project owner checks the draft and publishes it. A published release can't be changed.

Every package is signed with a certificate that has this SHA-256 fingerprint. The release stops when the key is another one:

```
A5:CB:28:AE:CB:44:55:3B:56:74:C5:5C:37:15:8A:C4:ED:44:3F:79:4E:3E:A6:74:2E:5F:68:92:E3:60:2A:7C
```

The scripts are in `.github/release`. Every pull request that changes the app runs them with a test key.

Bayun Dev is a second Android app from the same code, with early versions (ADR-0094). It comes out by itself after changes in `main`, from [getbayun/bayun-dev](https://github.com/getbayun/bayun-dev). `flutter run --flavor dev` starts it on a device. Without a flavor it is the stable app.

### The database and the API

SQL queries are checked at compile time against the `.sqlx` folder. After changing a query or adding a migration, refresh it with [sqlx-cli](https://crates.io/crates/sqlx-cli) and commit the result:

```sh
export DATABASE_URL="sqlite://$PWD/dev.db"    # PowerShell: $env:DATABASE_URL = "sqlite:///$PWD/dev.db"
cargo sqlx database reset -y --source crates/storage/migrations
cargo sqlx prepare --workspace
```

Never edit a migration that is on `main`. Add a new one.

`openapi.json` is made from the code, and a test compares them. After changing the API, refresh the file and commit it:

```sh
UPDATE_OPENAPI=1 cargo test -p bayun-api    # PowerShell: $env:UPDATE_OPENAPI = 1
```

The app's client in `packages/api_client/lib/src/generated` is made from `openapi.json`. Never edit it by hand. After a change of `openapi.json`, make it again and commit it:

```sh
cd packages/api_client
dart run swagger_parser
```

The app keeps what waits for the server in a small database, described in `apps/client/lib/data/database/database.dart`. After changing a table, raise `schemaVersion`, make the code again and commit it:

```sh
cd apps/client
dart run build_runner build
dart run drift_dev make-migrations
```

Our own rules for the API are in `lint/openapi-rules.yaml` (ADR-0071). A new rule also needs a mistake in `lint/broken-openapi.json`, which shows that the rule works.

The repository uses the SHA-256 object format, so you need Git 2.29 or later.

## Accessibility

Accessibility is a requirement. A feature is finished when it works with a screen reader, with a keyboard only and at 200% text size, and when colour isn't the only carrier of information. [ACCESSIBILITY.md](ACCESSIBILITY.md) says where we are now and how to report a barrier.

## Language

Code, comments, commits, issues and pull requests are in English. Plain English is best, and it doesn't have to be perfect.

## Licenses

Your contribution is licensed under the license of the files you change. See [LICENSING.md](LICENSING.md). There is no contributor license agreement.
