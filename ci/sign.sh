#!/bin/bash
# Runs only on the fresh signing runner, after checking the unsigned artifact.
set -euo pipefail
umask 077
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]
[[ "${GITHUB_REF:-}" == refs/heads/main ]]
case "${GITHUB_REPOSITORY:-}:${1:-host}:${ZEN_PRODUCT:-}" in
    thezensuite/zen-suite:host:|thezensuite/switch-zen:plugin:SwitchZen|thezensuite/bar-zen:plugin:BarZen|thezensuite/clipboard-zen:plugin:ClipboardZen|thezensuite/layout-zen:plugin:LayoutZen|thezensuite/shelf-zen:plugin:ShelfZen) ;;
    *) exit 1 ;;
esac
export LC_ALL=C
: "${APPLE_P12_BASE64:?}" "${APPLE_P12_PASSWORD:?}" "${APPLE_TEAM_ID:?}"
: "${ASC_KEY_BASE64:?}" "${ASC_KEY_ID:?}" "${ASC_ISSUER_ID:?}" "${RUNNER_TEMP:?}"
[[ "$APPLE_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]]
private=$(mktemp -d "$RUNNER_TEMP/sign.XXXXXXXX")
chain="$private/signing.keychain-db"
password=$(openssl rand -hex 32)
cleanup() {
    security delete-keychain "$chain" >/dev/null 2>&1 || true
    rm -f "$private/signing.p12" "$private/key.p8"
}
trap cleanup EXIT
printf '%s' "$APPLE_P12_BASE64" | base64 -D > "$private/signing.p12"
printf '%s' "$ASC_KEY_BASE64" | base64 -D > "$private/key.p8"
unset APPLE_P12_BASE64 ASC_KEY_BASE64
security create-keychain -p "$password" "$chain"
security set-keychain-settings -lut 21600 "$chain"
security unlock-keychain -p "$password" "$chain"
# Populate the temporary keychain before the leaf, without changing trust settings.
security import "$RUNNER_TEMP/DeveloperIDG2CA.cer" -k "$chain" >/dev/null
security import "$private/signing.p12" -k "$chain" -P "$APPLE_P12_PASSWORD" -T /usr/bin/codesign >/dev/null
unset APPLE_P12_PASSWORD
rm -f "$private/signing.p12"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$chain" >/dev/null
security list-keychains -d user -s "$chain"
identity=$(security find-identity -v -p codesigning "$chain" | awk -F'"' '$2 ~ /^Developer ID Application:/ {print $2}')
[[ "$identity" != *$'\n'* && "$identity" == *" ($APPLE_TEAM_ID)" ]] || {
    echo "Expected one valid Developer ID Application identity for the configured team" >&2
    exit 1
}
export SIGN_IDENTITY="$identity" ASC_KEY_FILE="$private/key.p8"
ci/notarize.sh check
if [[ ${1:-host} == plugin ]]; then
    [[ "$ZEN_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
    test "$ZEN_ASSET" = "$ZEN_PRODUCT-$ZEN_VERSION-plugin-v1-arm64.dylib"
    binary="$RUNNER_TEMP/$ZEN_ASSET"
    cp "$RUNNER_TEMP/candidate.dylib" "$binary"
    identifier="com.thezensuite.ZenSuite.plugin.$ZEN_PRODUCT.api1.v$ZEN_VERSION"
    codesign --force --options runtime --timestamp --sign "$identity" --identifier "$identifier" "$binary"
    for arch in arm64 x86_64; do
        lipo "$binary" -verify_arch "$arch"
    done
    codesign --verify --all-architectures --strict "$binary"
    ditto -c -k --keepParent "$binary" "$RUNNER_TEMP/plugin.zip"
    receipt="$RUNNER_TEMP/plugin.plist"
    xcrun notarytool submit "$RUNNER_TEMP/plugin.zip" --key "$ASC_KEY_FILE" --key-id "$ASC_KEY_ID" \
        --issuer "$ASC_ISSUER_ID" --wait --output-format plist > "$receipt"
    plutil -p "$receipt"
    test "$(plutil -extract status raw -o - "$receipt")" = Accepted
    exit 0
fi
out="$RUNNER_TEMP/final"
mkdir "$out"
app="$RUNNER_TEMP/image/Zen Suite.app"
dmg=$(python3 -B ci/release.py filename)
bash Tools/check-slices.sh "$app"
ci/notarize.sh sign-app "$app"
ln -s /Applications "$RUNNER_TEMP/image/Applications"
hdiutil create -quiet -format UDZO -fs HFS+ -volname "Zen Suite" -srcfolder "$RUNNER_TEMP/image" "$out/$dmg"
ci/notarize.sh submit "$out/$dmg"
