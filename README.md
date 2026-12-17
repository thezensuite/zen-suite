# Zen Suite

One macOS menu bar app for [AltTabZen](https://github.com/thezensuite/alt-tab-zen),
[BarZen](https://github.com/thezensuite/bar-zen) and
[CmdVZen](https://github.com/thezensuite/cmd-v-zen).
The app loads each utility in the same process using [ZenKit](https://github.com/thezensuite/zen-kit).

<!-- zen-downloads -->

<img src="Tests/References/panel-dark.png" width="310" alt="Zen Suite menu with all utilities off">

## Getting started

1. Open Zen Suite. The first launch opens Settings and adds the moon icon to the menu bar. All utilities start off.
2. Quit the standalone version of the utility you want to try. Turn it on in Overview or in the moon menu.
3. Select the utility in the sidebar to configure it. Click its row in the moon menu to use it. Right-click the moon for quick actions, Settings and Quit.

Under Menu Bar you can add AltTabZen and CmdVZen shortcuts or hide the moon.
BarZen keeps its own handle to position and restore hidden items while it runs.
Reopen Zen Suite from Finder or Spotlight to return to Settings when the moon is hidden.

The suite remembers enabled utilities across launches. Disable a utility before switching back to its standalone app.
Older standalone builds may lack the shared lock. Avoid launching them while the corresponding module is active.

## Privacy and permissions

Zen Suite has its own bundle ID, preferences and clipboard storage. It does not import standalone history or permission grants.
Clipboard recording requires a separate opt-in inside CmdVZen.
Use System to review Accessibility access for window control, menu bar management and direct paste.
If access is denied, you can still use Settings and disable individual utilities.
Zen Suite does not register a login item on first launch.

## Build a local preview

Use a Mac with macOS 14 or later and a Swift 5.10 or newer toolchain.

```sh
swift package resolve
python3 -B Tools/verify.py
export ZEN_SNAPSHOT_OUTPUT="$(mktemp -d)"
swift test -j 4
swift test -j 4 -c release
./build.sh
./Tools/check-package.sh
```

The build creates an ad hoc signed `dist/Zen Suite.app`, a host-architecture DMG and its SHA-256 checksum.
This preview has no notarization or configured update key. Sparkle stays inactive.
The package check mounts the image read-only and runs the executable in an offscreen check mode with synthetic services.
See [manual test cases](Tests/E2E.md) for the separate desktop checks.

All four Swift packages are pinned by revision. Keep the same ZenKit revision across the three utilities.
Run `swift Tools/icons.swift` to regenerate the app icon and menu bar templates from the Suite mark.
Snapshots compare against fixtures for the running macOS major. With ZEN_SNAPSHOT_OUTPUT set,
a new major renders images for review until references are added.

## License

GPL-3.0-only. See [LICENSE](LICENSE) and [NOTICE](NOTICE). The build includes notices for the embedded utilities, ZenKit and Sparkle.
