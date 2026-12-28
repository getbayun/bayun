# Licensing

| Path | License |
|---|---|
| `apps/` and `packages/`, except `packages/m3e/` (app, design package, API client) | [MPL-2.0](LICENSES/MPL-2.0.txt) |
| `packages/m3e/` (components ported from Compose Material 3) | [Apache-2.0](packages/m3e/LICENSE) |
| everything else, including the server in `crates/` | [AGPL-3.0-only](LICENSE) |
| `CODE_OF_CONDUCT.md` | [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |
| `packages/design/fonts/` | [SIL OFL 1.1](packages/design/fonts/OFL.txt) |
| `assets/logo/`, its copies among the icons of the app and the name Bayun | not covered by the code licenses |

The logo is in the repository so that Bayun can be built and documented. Usage rules for the name and logo will be published in a brand book. The wordmark was made with Sofia Sans Condensed, licensed under the [SIL OFL 1.1](assets/logo/OFL-Sofia-Sans.txt).

New source files start with an SPDX header, for example:

```rust
// SPDX-License-Identifier: AGPL-3.0-only
```

```dart
// SPDX-License-Identifier: MPL-2.0
```

Don't move code from the server to the app without permission from its authors, because the licenses differ.
