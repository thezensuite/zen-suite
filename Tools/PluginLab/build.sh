#!/bin/bash
set -euo pipefail
export LC_ALL=C
umask 077
cd "$(dirname "$0")/../.."
lab="$PWD/Tools/PluginLab"
out="${1:?Specify a new output directory}"
mkdir "$out"
out=$(cd "$out" && pwd)
app="$out/Zen Plugin Lab.app"
fw="$app/Contents/Frameworks"
mod="$out/modules"
mkdir -p "$app/Contents/"{MacOS,Resources} "$fw" "$mod" "$out/feed"
target="$(uname -m)-apple-macosx14.0"
v1=9ecab47992a750da97ab78aad7a7acd95b06619d
v2=538c54a28e222d8baa1facd29f092573a2517aa6
kit=ecd4b0d5fe8db76eda55b4eb88c61ca8e301ee9b
sign() {
    codesign --force --timestamp=none --options runtime --sign "${SIGN_IDENTITY:?Set the local Developer ID Application signing identity}" "$1"
    codesign --verify --strict "$1"
}
swift package resolve
sparkle=$(find .build/artifacts -type d -name Sparkle.xcframework -print -quit)
test -n "$sparkle"
ditto "$sparkle/macos-arm64_x86_64/Sparkle.framework" "$fw/Sparkle.framework"
sign "$fw/Sparkle.framework"
git -C .build/checkouts/zen-kit archive "$kit" Sources | tar xf - -C "$out"
# Build one set of shared Swift types for the host and both independent payloads.
flags=(-target "$target" -I "$mod" -F "$fw" -L "$fw")
libs=(-framework AppKit)
shared() {
    local name="$1"
    shift
    swiftc "${flags[@]}" "${libs[@]}" -emit-library -emit-module -module-name "$name" \
        -emit-module-path "$mod/$name.swiftmodule" -Xlinker -install_name -Xlinker "@rpath/lib$name.dylib" \
        "$out/Sources/$name/"*.swift "$@" -o "$fw/lib$name.dylib"
    sign "$fw/lib$name.dylib"
    libs+=("-l$name")
}
shared ZenCompatibility
shared ZenSystem -framework Sparkle
shared ZenUI
shared ZenModule "$lab/Bridge.swift"
repo="${SWITCHZEN_SOURCE:-.build/checkouts/switch-zen}"
if ! git -C "$repo" cat-file -e "$v2^{commit}" 2>/dev/null; then
    repo="$out/source.git"
    git clone --bare --quiet https://github.com/thezensuite/switch-zen.git "$repo"
fi
for n in 1 2; do
    opt=(-D BASELINE)
    if [[ $n == 1 ]]; then rev=$v1; else rev=$v2; opt=(-D WINDOW_LIST); fi
    work="$out/v$n"
    mkdir "$work"
    git -C "$repo" archive "$rev" Sources Package.swift ZenApp.json | tar xf - -C "$work"
    grep -q "$kit" "$work/Package.swift"
    src="$work/Sources"
    # Normalize only the archived fixture's identity, leaving both revisions intact.
    product=$(plutil -extract product raw "$work/ZenApp.json")
    module=$(plutil -extract module raw "$work/ZenApp.json")
    [[ "$product" =~ ^[A-Za-z]+Zen$ && "$module" =~ ^[A-Za-z]+Module$ ]]
    sed -i '' "s/$product/SwitchZen/g; s/$module/SwitchZenModule/g" "$src/App/Module.swift" "$src/App/BundleMigration.swift"
    grep -Fq 'static let current = "com.thezensuite.SwitchZen"' "$src/App/BundleMigration.swift"
    swiftc -target "$target" -parse-as-library -whole-module-optimization -emit-object \
        -module-name DeckCore -emit-module -emit-module-path "$work/DeckCore.swiftmodule" \
        "$src/Core/"*.swift -o "$work/DeckCore.o"
    payload="$out/feed/$n.dylib"
    swiftc "${flags[@]}" "${libs[@]}" -I "$work" -emit-library -module-name SwitchZenModule \
        "${opt[@]}" "$work/DeckCore.o" "$src/"{App,Features,Platform}/*.swift "$lab/Entry.swift" \
        -Xlinker -install_name -Xlinker "@rpath/SwitchZen.dylib" -o "$payload"
    codesign --force --timestamp=none --options runtime --identifier com.thezensuite.PluginLab.SwitchZen \
        --sign "$SIGN_IDENTITY" "$payload"
done
# Negative fixture with the right identifier but no signing team.
cp "$out/feed/2.dylib" "$out/feed/4.dylib"
codesign --force --sign - --identifier com.thezensuite.PluginLab.SwitchZen "$out/feed/4.dylib"
swift "$lab/Publish.swift" "$out"
swiftc "${flags[@]}" "${libs[@]}" "$lab/Host.swift" "$lab/Store.swift" \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$app/Contents/MacOS/PluginLab"
team=$(codesign -dv --verbose=2 "$fw/libZenModule.dylib" 2>&1 | sed -n 's/^TeamIdentifier=//p')
[[ "$team" =~ ^[A-Z0-9]{10}$ ]]
python3 - "$app" "$team" <<'PY'
import plistlib, sys
from pathlib import Path
(Path(sys.argv[1]) / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(
    CFBundleExecutable="PluginLab", CFBundleName="Zen Plugin Lab",
    CFBundleIdentifier="com.thezensuite.PluginLab", CFBundlePackageType="APPL",
    CFBundleVersion="1", CFBundleShortVersionString="1.0", LSUIElement=True, LabTeam=sys.argv[2])))
PY
sign "$app"
codesign --verify --deep --strict "$app"
echo "Built local test host and two plugin revisions."
