#!/usr/bin/env bash
# Checks that Gradle, the Android plugin and Kotlin have the versions from the
# template of our Flutter, which are tested together. Dependabot leaves them out.
set -euo pipefail

flutter=$(dirname "$(dirname "$(command -v flutter)")")
template=$flutter/packages/flutter_tools/lib/src/android/gradle_utils.dart
android=apps/client/android
failed=0

compare() {
  local name=$1 constant=$2 ours=$3 theirs
  theirs=$(sed -n "s/^const $constant = '\(.*\)';/\1/p" "$template")
  if [ -z "$theirs" ]; then
    echo "$name: Flutter no longer has $constant. Update this script."
    failed=1
  elif [ "$ours" != "$theirs" ]; then
    echo "$name: we have '$ours', the template of Flutter has '$theirs'"
    failed=1
  else
    echo "$name: $ours"
  fi
}

plugin() {
  sed -n "s/.*id(\"$1\") version \"\([^\"]*\)\".*/\1/p" "$android/settings.gradle.kts"
}

compare Gradle templateDefaultGradleVersion \
  "$(sed -n 's/^distributionUrl=.*gradle-\(.*\)-[a-z]*\.zip$/\1/p' "$android/gradle/wrapper/gradle-wrapper.properties")"
compare 'Android plugin' templateAndroidGradlePluginVersion "$(plugin com.android.application)"
compare Kotlin templateKotlinGradlePluginVersion "$(plugin org.jetbrains.kotlin.android)"
exit "$failed"
