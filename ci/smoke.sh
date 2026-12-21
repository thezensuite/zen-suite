#!/bin/bash
# Run signed code only on a separate runner without production secrets.
set -euo pipefail
export LC_ALL=C
out="$RUNNER_TEMP/final"
mount="$RUNNER_TEMP/mount"
mkdir "$mount"
team=QV4XXX873U
export ZEN_TEAM="$team"
verify() {
    ci/notarize.sh verify-image "$1"
    hdiutil attach -readonly -quiet -nobrowse -noautoopen -mountpoint "$mount" "$1"
    trap 'hdiutil detach -quiet "$mount"' EXIT
    local app="$mount/Zen Suite.app"
    bash Tools/check-slices.sh "$app"
    codesign --verify --all-architectures --strict --deep "$app"
    test "$(plutil -extract ZenPluginTeam raw "$app/Contents/Info.plist")" = "$team"
    ! test -e "$app/Contents/Resources/PreviewCatalog.json" || exit 1
    "$app/Contents/MacOS/ZenSuite" --check-bundle
    hdiutil detach -quiet "$mount"
    trap - EXIT
}
name=$(python3 -B ci/release.py filename)
(cd "$out" && shasum -a 256 -c "$name.sha256")
swift ci/verify.swift Info.plist "$out/appcast.xml" "$out/$name"
verify "$out/$name"
