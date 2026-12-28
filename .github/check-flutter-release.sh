#!/usr/bin/env bash
# Opens an issue when a newer stable Flutter is out. It keeps one open issue and
# doesn't come back to a version whose issue was closed.
set -euo pipefail

ours=$(sed -n 's/^  flutter: //p' pubspec.yaml)
read -r latest sha256 < <(
  curl --fail --silent --show-error --location --retry 3 \
    https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json |
    jq --raw-output '.current_release.stable as $hash
      | first(.releases[] | select(.hash == $hash and .channel == "stable"))
      | "\(.version) \(.sha256)"'
)
if [ "$(printf '%s\n' "$ours" "$latest" | sort --version-sort | tail -1)" = "$ours" ]; then
  echo "Flutter $ours is the latest"
  exit
fi

title="Update Flutter to $latest"
issues=$(gh issue list --state all --limit 100 --search '"Update Flutter to" in:title' --json number,title,state)
if jq --exit-status --arg title "$title" 'any(.title == $title)' <<< "$issues" > /dev/null; then
  echo "The issue for $latest is already there"
  exit
fi

body="Flutter $latest is out. We have $ours.

- [ ] Read the [release notes](https://docs.flutter.dev/release/release-notes)
- [ ] Change the version in \`pubspec.yaml\` and the checksum in \`.github/install-flutter.sh\` to \`$sha256\`
- [ ] Change Gradle, the Android plugin and Kotlin in \`apps/client/android\`. The \`App\` check says which versions this Flutter needs
- [ ] Change the checksum in \`.github/fetch-fonts.sh\` when the \`App\` check says that the fonts changed (ADR-0087)
- [ ] When \`targetSdk\` becomes 37, ask for \`ACCESS_LOCAL_NETWORK\`, or the app can't reach a server in the home network ([Android 17](https://developer.android.com/privacy-and-security/local-network-permission))
- [ ] Test with NVDA (ADR-0005)"

open=$(jq --raw-output 'first(.[] | select(.state == "OPEN" and (.title | startswith("Update Flutter to "))) | .number) // empty' <<< "$issues")
if [ -n "$open" ]; then
  gh issue edit "$open" --title "$title" --body "$body"
else
  gh issue create --title "$title" --body "$body" --label dependencies
fi
