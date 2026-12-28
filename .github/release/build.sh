#!/usr/bin/env bash
# Builds the app without a signature and describes it (ADR-0088).
# Usage: build.sh <tag> [<app.json of the latest release>]
# The folder "release" gets everything that signing needs.
set -euo pipefail

tag=$1
latest=${2:-}
here=.github/release
apks=apps/client/build/app/outputs/flutter-apk
analyzer=$ANDROID_HOME/cmdline-tools/latest/bin/apkanalyzer

# A quick check before the long build.
python3 "$here/describe.py" versions "$tag"

(cd apps/client && BAYUN_UNSIGNED=1 flutter build apk --release --split-per-abi)

rm -rf release
mkdir release
for abi in arm64-v8a armeabi-v7a x86_64; do
  apk=release/bayun-${tag#v}-$abi.apk
  cp "$apks/app-$abi-release.apk" "$apk"
  # One line for each package: processor type, name of the app, version, version code.
  echo "$abi $("$analyzer" manifest application-id "$apk") $("$analyzer" manifest version-name "$apk") $("$analyzer" manifest version-code "$apk")"
done | tee "$RUNNER_TEMP/packages.txt"

python3 "$here/describe.py" describe "$tag" "$RUNNER_TEMP/packages.txt" ${latest:+"$latest"} > release/app.json
cp "$here/sign.sh" release/
