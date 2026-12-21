"""Check the host's package graph, metadata and Zen mascot."""
import json
import plistlib
import struct
from pathlib import Path

root = Path(__file__).resolve().parents[1]
app = json.loads((root / "ZenApp.json").read_text())
info = plistlib.loads((root / "Info.plist").read_bytes())
assert app["bundleID"] == info["CFBundleIdentifier"] == "com.thezensuite.ZenSuite"
assert app["product"] == info["CFBundleExecutable"] == "ZenSuite"
assert app["minimumSystem"] == info["LSMinimumSystemVersion"]
assert info["LSUIElement"] and info["LSMultipleInstancesProhibited"]
# Scheduled checks use Sparkle's standard prompt, including on upgrades
# from a build with a saved automatic download preference.
assert info["SUEnableAutomaticChecks"] and info["SUScheduledCheckInterval"] == 86400
assert info["SUAutomaticallyUpdate"] is False and info["SUAllowsAutomaticUpdates"] is False
assert info["SURequireSignedFeed"] and info["SUVerifyUpdateBeforeExtraction"]
assert info["SURequireFeedBundleIdentifier"] and len(info["SUPublicEDKey"]) == 44
assert app["sparkleSigningAccount"] == app["bundleID"]
assert "GPL-3.0-only" in info["NSHumanReadableCopyright"]
assert "GPL-3.0-only" in (root / "NOTICE").read_text()
pins = {pin["identity"]: pin for pin in json.loads((root / "Package.resolved").read_text())["pins"]}
assert set(pins) == {"zen-kit"}
manifest = (root / "Package.swift").read_text()
for slug, pin in pins.items():
    url = f"https://github.com/thezensuite/{slug}.git"
    assert pin["location"] == url
    revision = pin["state"]["revision"]
    assert len(revision) == 40 and f'url: "{url}", revision: "{revision}"' in manifest
for name, size in (("AppIcon", 1024), ("SuiteTemplate", 18), ("SuiteTemplate@2x", 36)):
    data = (root / "Resources" / (name + ".png")).read_bytes()
    assert struct.unpack(">II", data[16:24]) == (size, size)
# Registry discovery and offline icon availability are independent. Include
# artwork for every supported plugin, even when it is not a built-in entry.
for name in json.loads((root / "Tools/Plugins/plugins.json").read_text()):
    icons = root / "Resources/Utilities"
    for suffix, size in (("", 128), ("Template", 18), ("Template@2x", 36)):
        path = icons / f"{name}{suffix}.png"
        data = path.read_bytes()
        assert data.startswith(b"\x89PNG\r\n\x1a\n") and struct.unpack(">II", data[16:24]) == (size, size), path
    assert (icons / f"{name}-NOTICE.txt").read_text().strip(), name
print("Verified the host metadata, shared ZenKit revision and icon sizes.")

references = root / "Tests" / "References"
for directory in (references, references / "macos-26", references / "macos-27"):
    for view in ("primary", "app", "system", "panel", "fresh", "empty"):
        for mode in ("light", "dark"):
            image = directory / f"{view}-{mode}.png"
            assert image.read_bytes().startswith(b"\x89PNG\r\n\x1a\n"), image
print("Verified snapshot coverage for macOS 15, 26 and 27.")
