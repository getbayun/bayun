#!/usr/bin/env bash
# Signs the packages from a folder and adds their size and checksum to app.json.
# It runs away from Gradle and its plugins (ADR-0088), and comes from the repository,
# so that they can't change it (ADR-0094).
# Usage: sign.sh <folder> <keystore> <SHA-256 of its certificate>, with the password in KEYSTORE_PASSWORD
# The folder "signed" gets the files of the release.
set -euo pipefail

unsigned=$1
keystore=$2
# As keytool prints it, but apksigner writes it without colons and in small letters.
certificate=$(tr -d : <<< "$3" | tr '[:upper:]' '[:lower:]')
tools=$(find "$ANDROID_HOME/build-tools" -mindepth 1 -maxdepth 1 | sort --version-sort | tail -1)

rm -rf signed
mkdir signed
cp "$unsigned/app.json" signed/

while read -r abi url; do
  apk=${url##*/}
  "$tools/apksigner" sign --ks "$keystore" --ks-pass env:KEYSTORE_PASSWORD \
    --in "$unsigned/$apk" --out "signed/$apk"
  rm -f "signed/$apk.idsig"
  signature=$("$tools/apksigner" verify --print-certs "signed/$apk")
  echo "$signature"
  # Installed apps refuse an update with another key, and a release can't be changed.
  if ! grep --quiet --fixed-strings "certificate SHA-256 digest: $certificate" <<< "$signature"; then
    echo "$apk is signed with another key" >&2
    exit 1
  fi
  jq --arg abi "$abi" --argjson size "$(stat --format %s "signed/$apk")" \
    --arg sha256 "$(sha256sum "signed/$apk" | cut -d ' ' -f 1)" \
    '.android[$abi] += {size: $size, sha256: $sha256}' signed/app.json > app.json.new
  mv app.json.new signed/app.json
done < <(jq --raw-output '.android | to_entries[] | "\(.key) \(.value.url)"' "$unsigned/app.json")
