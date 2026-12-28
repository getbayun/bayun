#!/usr/bin/env bash
# Puts the fonts that Flutter needs for other scripts in a folder (ADR-0087).
set -euo pipefail

folder=$1
# Changes when a new Flutter has other fonts. Then this script prints the new one.
sha256=1a83cef2ef29e9012977c4c7152a1b01bc9f7a85372760d7d783cb5b67e74d1c

flutter=$(dirname "$(dirname "$(command -v flutter)")")
list=$flutter/engine/src/flutter/lib/web_ui/lib/src/engine/font_fallback_data.dart
files=$(grep --only-matching --extended-regexp "[a-z0-9]+/v[0-9]+/[^']+" "$list" | LC_ALL=C sort)

mkdir -p "$folder"
cd "$folder"
while read -r file; do
  printf 'url = "https://fonts.gstatic.com/s/%s"\noutput = "%s"\n' "$file" "$file"
done <<< "$files" |
  curl --fail --silent --show-error --retry 3 --parallel --create-dirs --config -
found=$(xargs sha256sum <<< "$files" | sha256sum | cut -d ' ' -f 1)
if [ "$found" != "$sha256" ]; then
  echo "The fonts have the checksum $found, not $sha256" >&2
  exit 1
fi
# curl lets only the owner into new folders, and the server isn't the owner.
chmod -R a+rX .
