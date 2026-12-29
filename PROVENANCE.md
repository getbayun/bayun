# Where the requirements come from

Rules: ADR-0002. We record a need in our own words, the address and the date. We don't use code, issues or PRs of the projects described here.

## The author's experience

The project owner maintains a fork of the Kavita extension for Mihon and fixes it when a change in Mihon breaks it: https://github.com/0x1e-dev/tach-extension-reignited. He used the API documentation, not the server code. He didn't take part in creating Komga, Kavita or Audiobookshelf. Period of that work: since September 2026 (first release of the fork: v1.4.24, 2026-09-15), still ongoing as of 2026-12-26 (latest release: v1.6.35, 2026-12-20).

## Feature review, 2026-12-26

Done by Claude at the owner's request. Result: `IDEAS.md`.

| Project | Pages opened |
|---|---|
| Komga | https://komga.org, https://komga.org/docs/category/guides, https://komga.org/docs/guides/webreader |
| Kavita | https://www.kavitareader.com, https://wiki.kavitareader.com/guides/, https://wiki.kavitareader.com/guides/features/relationships, https://wiki.kavitareader.com/guides/user-settings/reading-profiles, https://wiki.kavitareader.com/kavita+/ |
| Audiobookshelf | https://www.audiobookshelf.org, https://www.audiobookshelf.org/docs/documentation/introduction, https://www.audiobookshelf.org/docs/category/libraries |

Short descriptions from search results were also used: feature lists from READMEs, a description of sharing from audiobookshelf.org and descriptions of client apps in the App Store.

**Event worth noting:** without opening the page, search results showed a snippet from deepwiki.com with a general description of how Komga is built, and changelog headings with PR numbers. They contained no code and weren't used in `IDEAS.md` or the project.

## BookOrbit, 2026-12-26

The owner pointed to this source, and Claude reviewed it. Result: `IDEAS.md`. The project is under AGPL-3.0.

Pages opened: https://bookorbit.app, and under that address `/what-is-bookorbit`, `/mobile-apps`, `/book-editions/`, `/storyteller-read-aloud/`, `/reader/`, `/comics/troubleshooting/`, `/hardcover/`, `/annotations/`.

**Event worth noting:** without opening the page, search results showed a snippet from instagit.com with type names and the way BookOrbit stores filters. It wasn't used. Saved filters have to be designed from our own specification.

## MangaBaka, 2026-12-26

https://mangabaka.org/api, https://mangabaka.org/developers, https://mangabaka.org/developers/guides/bulk-library-writes and descriptions of external integrations in search results. Result: ADR-0028.

## Connecting Mihon to Kavita, 2026-12-26

The owner asked the question, and Claude reviewed the documentation: https://mihon.app/docs/guides/tracking and fragments in search results from https://wiki.kavitareader.com/guides/3rdparty/tachi-like/, https://wiki.kavitareader.com/guides/features/opds/ and https://wiki.kavitareader.com/guides/api/. Result: ADR-0012 and ADR-0014.

**Event worth noting:** without opening the pages, search results showed a snippet from deepwiki.com about how sign-in is built in Kavita, and one Komga method signature on a page comparing projects. They weren't used.

## Flutter Web accessibility, 2026-12-26

https://docs.flutter.dev/ui/accessibility/web-accessibility in search results. Result: ADR-0005 and ADR-0063.

## Name and logo, 2026-12-26

The name comes from East Slavic folklore (Kot Bayun). Its meaning was checked at https://manticore.press/all-cats-are-grey-in-russian-folklore/ and https://www.gw2ru.com/arts/921-fantastic-beasts-of-slavic-mythology. Claude drew the mark from scratch with a script. The inspiration was the engraving style itself, which the owner pointed to using the ArtCraft icons as an example. None of those icons or their parts were used.

## ComicInfo.xml, 2026-12-26

Format description: https://anansi-project.github.io/docs/comicinfo/documentation and the schema at https://github.com/anansi-project/comicinfo (`schema/v2.0/ComicInfo.xsd`). Result: the `bayun-formats` crate and ADR-0065.

**Event worth noting:** without opening the pages, search results listed the titles and addresses of a Komga issue and a Kavita discussion, and a sentence from the Kavita guide about the `Format` field. They weren't used.

## Plan of stage 2, 2026-12-27

- https://github.com/mihonapp/mihon/blob/main/CHANGELOG.md: since which version Mihon reads JPEG XL.
- The READMEs of https://github.com/libjxl/jxl-rs and jxl-oxide, and the crate documentation of `image`, `imagesize`, `jpeg-decoder` and `jxl`: what they decode and which limits they have.
- https://www.sqlite.org/fts5.html: whether search needs a full-text index.
- The ComicInfo schemas 2.0 and 2.1 at https://github.com/anansi-project/comicinfo: fields for other titles of a series.
- The owner's experience as a user of Kavita: it never uses an ID again, because of problems with synchronization.

Result: the plan of stage 2, ADR-0069 and ADR-0070.

## Rules of the API, 2026-12-27

- https://jsonapi.org: the owner asked about this standard, and we chose simpler answers.
- https://www.rfc-editor.org/rfc/rfc9457: the shape of errors.
- https://quobix.com/vacuum and https://github.com/oasdiff/oasdiff: tools that check a description of an API.
- https://www.iana.org/assignments/service-names-port-numbers: a port that nobody has registered.

Result: ADR-0071, ADR-0072 and `lint/openapi-rules.yaml`.

## Scans and the list of jobs, 2026-12-27

- The owner's experience as a user of Kavita, and a screenshot of its running app: an administrator sees in one place what the server did, how long it took, what needs attention and what comes next. We took only this need, not the look, the texts or the code.

Result: ADR-0073.

## Titles and search, 2026-12-27

- The owner's need: a manga has an English, a Japanese and a romanised title, and search has to find it by any of them.
- https://www.rfc-editor.org/info/bcp47: how a tag names a language and its script.
- https://www.sqlite.org/fts5.html: its index for fragments doesn't help with one or two characters.

Result: ADR-0076.

## Community files, 2026-12-27

- https://www.contributor-covenant.org/version/3/0/: the text of the code of conduct, under CC BY-SA 4.0.
- https://docs.github.com/en/communities: how issue forms, an accessibility page and reports of content work on GitHub.

Result: `CODE_OF_CONDUCT.md`, `ACCESSIBILITY.md` and `.github/ISSUE_TEMPLATE/`.

## Mihon extension, 2026-12-27

- https://github.com/mihonapp/tachiyomix: the public library for extensions, its README and changelog. We use it as a dependency.
- https://github.com/mihonapp/mihon/blob/main/CHANGELOG.md and https://mihon.app/docs, the guides about tracking and backups: what trackers send, since which version JPEG XL works and what a backup holds.
- `CONTRIBUTING.md` of https://github.com/keiyoushi/extensions-source: when Mihon calls an extension and what it expects. We didn't open the code of any extension, and of Mihon we read only the documentation and the changelog.

Result: ADR-0014 and ADR-0078.

## Trial of Flutter Web, 2026-12-28

- https://docs.flutter.dev/ui/accessibility/web-accessibility and the changelog of `material_ui`: what Flutter does by itself.
- The open issues of https://github.com/flutter/flutter about accessibility on the web: what the trial had to check.
- The documentation of https://github.com/guidepup/guidepup: how to run NVDA in a test.

Result: ADR-0005.

## Foundation of the app, 2026-12-28

- https://github.com/google/fonts, commit 908abf8, folders `ofl/sofiasans` and `ofl/sofiasanscondensed`: the variable fonts Sofia Sans and Sofia Sans Condensed under the SIL OFL 1.1. We use them unchanged, under shorter file names.
- https://pub.dev/packages/material_ui/changelog and https://pub.dev/packages/material_3_expressive: which expressive components exist.
- https://docs.flutter.dev/app-architecture: how Flutter advises to divide an app.
- `flutter create --empty`: the files for Android and the web.
- The owner's list of packages from other projects.

Result: ADR-0030, ADR-0031, ADR-0035, ADR-0080 and ADR-0081.

## Generator of the API client, 2026-12-28

- https://pub.dev/packages/swagger_parser 2.5.1 and https://pub.dev/packages/openapi_generator_cli: both ran on our `openapi.json`. The second one sends `null` for every field that was left out, which the server reads as clearing it (ADR-0071). The first one can tell the two apart.

Result: `packages/api_client`, made with `swagger_parser` as ADR-0080 describes.

## Navigation rail, 2026-12-28

This is a port, not clean room. We read the code of Compose Material 3, which is under Apache 2.0 and isn't a project similar to Bayun (ADR-0034).

- https://github.com/androidx/androidx, commit f937bb8, folder `compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3`: `WideNavigationRail.kt`, `NavigationItem.kt`, and in `tokens` the files `NavigationRail*Tokens.kt` and `MeasurementTokens.kt`.
- https://m3.material.io/components/navigation-rail: the specs, guidelines and accessibility pages.
- The code of `NavigationRail` in `material_ui` 1.14.0, under the BSD license: how it describes itself to a screen reader and draws its ripple.

Result: `packages/m3e` and ADR-0082. The differences from the original are in `packages/m3e/README.md`.

## Text field, 2026-12-28

This is a port, not clean room, like the navigation rail.

- https://github.com/androidx/androidx, commit aa25a16, folder `compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3`: `TextFieldDefaults.kt`, `TextFieldImpl.kt`, and in `tokens` the file `FilledTextFieldTokens.kt`. To compare the buttons, we also read `Button.kt` and the `Button*Tokens.kt` files, but ported nothing from them.
- https://m3.material.io/components/text-fields and https://m3.material.io/components/buttons: the specs, guidelines and accessibility pages.
- The code of the text field and the buttons in `material_ui` 1.14.0 and of the text field in `material_3_expressive` 1.2.5, to see what they already do.

Result: the text field in `packages/m3e`. The differences from the original are in `packages/m3e/README.md`.

## Search field, 2026-12-28

This is a port, not clean room, like the navigation rail.

- https://github.com/androidx/androidx, commit 35e68c9, folder `compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3`: `SearchBar.kt` and in `tokens` the file `SearchBarTokens.kt`.
- The code of `SearchBar` in `material_ui` 1.14.0 and of `M3ESearchBar` in `material_3_expressive` 1.2.5, to see what they already do.

Result: the search field in `packages/m3e`. The differences from the original are in `packages/m3e/README.md`.

## Connected buttons, 2026-12-29

This is a port, not clean room, like the navigation rail.

- https://github.com/androidx/androidx, commit 3dba9d2, folder `compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3`: `ButtonGroup.kt`, `ToggleButton.kt`, and in `tokens` the files `ConnectedButtonGroupSmallTokens.kt`, `ButtonSmallTokens.kt` and `FilledButtonTokens.kt`.
- The code of the radio buttons in Flutter 3.50.4, to use them for the keyboard and the screen reader.
- The code of the button groups in `material_3_expressive` 1.2.5, to see what they already do.

Result: the connected buttons in `packages/m3e`. The differences from the original are in `packages/m3e/README.md`.

## Fonts for other scripts, 2026-12-28

- `font_fallback_data.dart` in https://github.com/flutter/flutter, the version from `pubspec.yaml`: which files of the Noto fonts Flutter asks for. `.github/fetch-fonts.sh` fetches them unchanged from https://fonts.gstatic.com while the image is built.
- https://github.com/google/fonts, the file `OFL.txt` of each of these 144 fonts: the copyright lines in `apps/client/web/fonts/OFL.txt`. The fonts are under the SIL OFL 1.1.

Result: ADR-0087.
