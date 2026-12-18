#!/bin/bash
# Only this step receives the product's existing Sparkle private key.
set -euo pipefail
umask 077
export LC_ALL=C
: "${SPARKLE_PRIVATE_KEY:?}" "${RUNNER_TEMP:?}"
tools="$RUNNER_TEMP/sparkle/bin"
key=$(mktemp "$RUNNER_TEMP/sparkle-key.XXXXXXXX")
trap 'rm -f "$key"' EXIT
printf '%s' "$SPARKLE_PRIVATE_KEY" > "$key"
unset SPARKLE_PRIVATE_KEY
out="$RUNNER_TEMP/final"
name=$(python3 -B ci/release.py filename)
version=$(plutil -extract version raw -o - "$RUNNER_TEMP/plan.json")
base="https://github.com/thezensuite/zen-suite/releases/download/v$version"
"$tools/generate_appcast" --ed-key-file "$key" --download-url-prefix "$base/" "$out"
grep -Fq "$base/$name" "$out/appcast.xml"
grep -Fq '<sparkle:bundleIdentifier>com.thezensuite.ZenSuite</sparkle:bundleIdentifier>' "$out/appcast.xml"
(cd "$out" && shasum -a 256 "$name" > "$name.sha256")
"$RUNNER_TEMP/verify" Info.plist "$out/appcast.xml" "$out/$name"
