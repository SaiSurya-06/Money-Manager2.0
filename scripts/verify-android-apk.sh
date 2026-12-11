#!/usr/bin/env bash
set -euo pipefail

apk="$1"
package="$2"
version="$3"
code="$4"
tools="$ANDROID_HOME/build-tools/$ANDROID_BUILD_TOOLS"

badging="$("$tools/aapt" dump badging "$apk")"
package_info="${badging%%$'\n'*}"
expected="package: name='$package' versionCode='$code' versionName='$version'"
[[ "$package_info" == "$expected" || "$package_info" == "$expected "* ]] || {
  printf 'Unexpected APK package metadata\n%s\n' "$package_info" >&2
  exit 1
}

report="$("$tools/apksigner" verify --verbose --print-certs "$apk")"
digest="$(awk -F ': ' '/certificate SHA-256 digest:/ {print tolower($2)}' <<< "$report")"
[[ "$digest" =~ ^[a-f0-9]{64}$ ]]
printf '%s\n%s\n' "$package_info" "$report" | tee "$apk.metadata.txt"
(cd "$(dirname "$apk")" && sha256sum "$(basename "$apk")") > "$apk.sha256"
