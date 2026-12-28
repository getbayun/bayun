#!/usr/bin/env bash
# Signs the packages from the folder of this script and adds their size and checksum to app.json.
# It runs without the repository, away from Gradle and its plugins (ADR-0088).
# Usage: sign.sh <keystore>, with the password in KEYSTORE_PASSWORD
# The folder "signed" gets the files of the release.
set -euo pipefail

keystore=$1
unsigned=$(dirname "$0")
tools=$(find "$ANDROID_HOME/build-tools" -mindepth 1 -maxdepth 1 | sort --version-sort | tail -1)

rm -rf signed
mkdir signed
cp "$unsigned/app.json" signed/

while read -r abi url; do
  apk=${url##*/}
  "$tools/apksigner" sign --ks "$keystore" --ks-pass env:KEYSTORE_PASSWORD \
    --in "$unsigned/$apk" --out "signed/$apk"
  rm -f "signed/$apk.idsig"
  "$tools/apksigner" verify --print-certs "signed/$apk"
  jq --arg abi "$abi" --argjson size "$(stat --format %s "signed/$apk")" \
    --arg sha256 "$(sha256sum "signed/$apk" | cut -d ' ' -f 1)" \
    '.android[$abi] += {size: $size, sha256: $sha256}' signed/app.json > app.json.new
  mv app.json.new signed/app.json
done < <(jq --raw-output '.android | to_entries[] | "\(.key) \(.value.url)"' "$unsigned/app.json")
