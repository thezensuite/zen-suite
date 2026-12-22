#!/bin/bash
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")/../dist"
version=$(plutil -extract CFBundleShortVersionString raw ../Info.plist)
image="ZenSuite-$version.dmg"
shasum -a 256 -c "$image.sha256"
hdiutil verify -quiet "$image"
stage=$(mktemp -d)
mkdir "$stage/mount"
mounted=false
cleanup() {
    if "$mounted"; then
        hdiutil detach "$stage/mount" -quiet || return 1
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$stage/mount" "$image"
mounted=true
bash ../Tools/check-slices.sh "$stage/mount/Zen Suite.app"
app="$stage/mount/Zen Suite.app"
codesign --verify --all-architectures --deep --strict "$app"
ditto "$app" "$stage/Zen Suite.app"
codesign --verify --all-architectures --deep --strict "$stage/Zen Suite.app"
for name in LICENSE NOTICE ZenKit-LICENSE Sparkle-LICENSE SwitchZen-NOTICE BarZen-NOTICE ClipboardZen-NOTICE LayoutZen-NOTICE ShelfZen-NOTICE; do
    test -s "$app/Contents/Resources/$name.txt"
done
"$stage/Zen Suite.app/Contents/MacOS/ZenSuite" --check-bundle

if [[ -n "${ZEN_PLUGIN_SOURCE:-}" ]]; then
    "$stage/Zen Suite.app/Contents/MacOS/ZenSuite" --check-plugins "$PWD/PluginFeed"
fi
