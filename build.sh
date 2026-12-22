#!/bin/bash
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")"
name="Zen Suite"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/image/$name.app"
mkdir -p "$app/Contents/"{MacOS,Resources} "$stage/AppIcon.iconset" dist
cp Info.plist "$app/Contents"
swift package resolve
sparkle=$(find .build/artifacts -type d -name Sparkle.xcframework -print -quit)
test -n "$sparkle"
mkdir -p "$app/Contents/Frameworks"
ditto "$sparkle/macos-arm64_x86_64/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
cp "$(dirname "$sparkle")/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
# Copy only the text. A hidden checkout flag becomes FinderInfo on HFS+ images.
cat .build/checkouts/zen-kit/LICENSE > "$app/Contents/Resources/ZenKit-LICENSE.txt"
chmod 0644 "$app/Contents/Resources/ZenKit-LICENSE.txt"
install -m 0644 LICENSE "$app/Contents/Resources/LICENSE.txt"
install -m 0644 NOTICE "$app/Contents/Resources/NOTICE.txt"
res="$app/Contents/Resources"
cp Resources/SuiteTemplate*.png "$res/"
cp Resources/Utilities/* "$res/"
cp -R Resources/Onboarding "$res/"
for s in 16 32 128 256 512; do
    sips -z "$s" "$s" Resources/AppIcon.png --out "$stage/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
    sips -z "$((s*2))" "$((s*2))" Resources/AppIcon.png --out "$stage/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
chmod u+w "$res"/*.png "$res"/*.txt
xattr -cr "$app"
python3 -B Tools/Plugins/build.py "$stage"
codesign --verify --deep --strict "$app"
ln -s /Applications "$stage/image/Applications"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
name="ZenSuite-$version.dmg"
hdiutil create -quiet -volname "Zen Suite" -srcfolder "$stage/image" -format UDZO "$stage/$name"
hdiutil verify -quiet "$stage/$name"
mv "$stage/$name" dist/
if [[ -e "dist/Zen Suite.app" ]]; then mv "dist/Zen Suite.app" "$stage/old.app"; fi
if [[ -e "dist/PluginFeed" ]]; then mv dist/PluginFeed "$stage/old-feed"; fi
mv "$stage/PluginFeed" dist/
mv "$app" dist/
(cd dist && shasum -a 256 "$name" > "$name.sha256")
