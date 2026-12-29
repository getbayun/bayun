#!/usr/bin/env bash
# Prints the tag of the next early version, such as v0.1.2-dev.7 (ADR-0094).
# Prints nothing when the app hasn't changed since the latest one.
# Usage: early.sh [<app.json of the latest early version>]
# It needs the whole history and the tags of stable versions.
set -euo pipefail

if [ -n "${1:-}" ]; then
  commit=$(jq --raw-output .commit "$1")
  if git diff --quiet "$commit" HEAD -- apps packages 'pubspec.*' \
    ':!*.md' ':!**/test/**' ':!apps/client/e2e' ':!apps/client/web'; then
    exit
  fi
fi

stable=$(git describe --tags --abbrev=0 --match 'v[0-9]*')
version=$(sed -n 's/^version: \(.*\)+.*/\1/p' apps/client/pubspec.yaml)
if [ "$stable" = "v$version" ]; then
  # This version is already out, so the changes belong to the next one.
  version=${version%.*}.$((${version##*.} + 1))
fi
echo "v$version-dev.$(git rev-list --count "$stable..HEAD")"
