#!/usr/bin/env bash
# Installs the version of Flutter from pubspec.yaml on a runner.
set -euo pipefail

version=$(sed -n 's/^  flutter: //p' pubspec.yaml)
archive=flutter_linux_$version-stable.tar.xz
# From https://docs.flutter.dev/install/archive. Changes together with the version.
sha256=42e2c5ae1fb14b1653570b17d5f7b30d11cc3fb412d03e695ef8150bb8abf468

cd "$RUNNER_TEMP"
curl --fail --silent --show-error --location --retry 3 --remote-name \
  "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/$archive"
echo "$sha256  $archive" | sha256sum --check
# In a Docker build root unpacks it, and git refuses files that belong to someone else.
tar --extract --no-same-owner --file "$archive"
rm "$archive"

echo "$RUNNER_TEMP/flutter/bin" >> "$GITHUB_PATH"
echo "$HOME/.pub-cache/bin" >> "$GITHUB_PATH"
"$RUNNER_TEMP/flutter/bin/flutter" config --no-analytics
