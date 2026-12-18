#!/bin/bash
# Apple distribution only. Use the same full Keychain identity for all stages.
set -euo pipefail
export LC_ALL=C

fail() { echo "$*" >&2; exit 1; }
identity=${SIGN_IDENTITY:-}
if [[ "$1" == verify-image && -z "$identity" ]]; then
    identity="Developer ID Application: CI ($ZEN_TEAM)"
fi
pattern='^Developer ID Application: .+ \(([A-Z0-9]{10})\)$'
[[ "$identity" =~ $pattern ]] || fail "Expected Developer ID Application: Name (TEAMID1234)"
team=${BASH_REMATCH[1]}
requirement="=anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$team\""

verify_signature() {
    codesign --verify --strict --all-architectures -R "$requirement" "$1"
    local details
    details=$(codesign --display --verbose=4 "$1" 2>&1)
    grep -q '^Timestamp=' <<< "$details" || fail "Missing secure timestamp on $1"
    if [[ "$1" != *.dmg ]]; then
        grep -Eq 'flags=.*\(.*runtime.*\)' <<< "$details" || fail "Missing hardened runtime on $1"
    fi
}

verify_app() {
    verify_signature "$1"
    codesign --verify --deep --all-architectures --strict "$1"
    local dr
    dr=$(codesign -dr - "$1" 2>&1)
    [[ "$dr" == *"designated => "* && "$dr" != *cdhash* ]] || fail "Unstable designated requirement"
}

sign_app() {
    local framework="$1/Contents/Frameworks/Sparkle.framework"
    local version="$framework/Versions/Current"
    local item
    local flags=(--force --options runtime --timestamp --sign "$identity")
    # Sparkle ships ad hoc nested code. Sign from the inside out, never with --deep.
    for item in "$version/XPCServices/Installer.xpc" "$version/XPCServices/Downloader.xpc" \
                "$version/Autoupdate" "$version/Updater.app" "$framework"; do
        if [[ "$item" == */Downloader.xpc ]]; then
            codesign "${flags[@]}" --preserve-metadata=entitlements "$item"
        else
            codesign "${flags[@]}" "$item"
        fi
        verify_signature "$item"
    done
    for item in "$1"/Contents/Frameworks/libZen*.dylib; do
        codesign "${flags[@]}" "$item"
        verify_signature "$item"
    done
    codesign "${flags[@]}" "$1"
    verify_app "$1"
}

verify_image() {
    verify_signature "$1"
    xcrun stapler validate "$1"
    spctl --assess --type open --context context:primary-signature -v "$1"
}

submit() {
    : "${ASC_KEY_FILE:?}"
    hdiutil verify -quiet "$1"
    codesign --timestamp --sign "$identity" "$1"
    verify_signature "$1"
    local receipt="$RUNNER_TEMP/receipt.plist"
    if ! xcrun notarytool submit "$1" --key "$ASC_KEY_FILE" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" \
            --wait --output-format plist > "$receipt"; then
        cat "$receipt" >&2
        fail "Submission failed. Check notarytool history before retrying."
    fi
    plutil -p "$receipt"
    [[ "$(plutil -extract status raw -o - "$receipt")" == Accepted ]] ||
        fail "Notarization failed. Inspect the submission ID with xcrun notarytool log."
    xcrun stapler staple "$1"
    verify_image "$1"
}

case "${1:-}" in
    check)
        : "${ASC_KEY_FILE:?}"
        security find-identity -v -p codesigning | grep -F "\"$identity\"" >/dev/null ||
            fail "No matching Developer ID Application identity with a private key"
        ;;
    sign-app) sign_app "$2" ;;
    submit) submit "$2" ;;
    verify-image) verify_image "$2" ;;
    verify-app) verify_app "$2"; spctl --assess --type execute -v "$2" ;;
    *) fail "Usage: $0 check | sign-app APP | submit DMG | verify-image DMG | verify-app APP" ;;
esac
