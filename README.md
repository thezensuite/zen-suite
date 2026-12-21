# Zen Suite

One macOS menu bar app for [SwitchZen](https://github.com/thezensuite/switch-zen),
[BarZen](https://github.com/thezensuite/bar-zen) and
[ClipboardZen](https://github.com/thezensuite/clipboard-zen).
The app loads each utility in the same process using [ZenKit](https://github.com/thezensuite/zen-kit).

<!-- zen-downloads -->

<img src="Tests/References/panel-dark.png" width="310" alt="Zen Suite menu showing two added apps">

## Getting started

1. Open Zen Suite. **Discover** lists the available apps. Nothing starts until you choose **Add**.
2. Quit the corresponding standalone app, then click **Add** to download, verify and start it. If it was already running, quit the standalone and click **Retry**.
3. Click the Zen Suite icon to use your apps. Turn a switch off to stop an app and keep it in **My Apps**. Choose **Add Apps…** to return to Discover.
4. Open **Zen Suite → My Apps** and choose **… → Remove from My Apps** to stop an app and remove its downloaded module. Its preferences and data stay on this Mac. Add it again to resume with those settings.

Discover loads apps from the [Plugin Registry](https://thezensuite.com/api/plugins). Downloads come directly from each app’s GitHub release. BarZen manages menu bar items on macOS 15 or 26. On other versions, Discover shows the requirement in place of Add. If you already have BarZen, you can still open its settings, update it or remove it.

Earlier previews keep previously enabled apps, apps you switched off and apps with a saved menu shortcut. Their on/off states are preserved.

If you used AltTabZen or CmdVZen inside Zen Suite, look for SwitchZen or ClipboardZen in **My Apps**. The host carries over your app selections and menu shortcuts. The new plugins have separate settings and data. Clipboard history stays in its original location. Review **Privacy** in ClipboardZen before turning recording on.

Select an added app in the sidebar to configure it. Right-click the Zen Suite icon for quick actions, Settings and Quit.

Under **Menu Bar**, choose which enabled apps get extra icons or hide the Zen Suite icon.
BarZen opens from the Zen Suite panel even with its extra icon off. Turn on **BarZen** under **Extra icons for enabled apps** for direct access. Older BarZen plugins keep their recovery button until updated and restarted.
Reopen Zen Suite from Finder or Spotlight to return to Settings when the Zen Suite icon is hidden.

The suite remembers enabled utilities across launches. Disable a utility before switching back to its standalone app.
Older standalone builds may lack the shared lock. Avoid launching them while the corresponding module is active.

## App updates

Zen Suite checks for updates to installed apps at launch, every six hours, when you open Settings and when your Mac wakes. Automatic checks within five minutes of the last check are skipped. **Check for Updates** in My Apps checks immediately.

- With **Automatically update apps** on, Zen Suite downloads and verifies updates in the background. With it off, use the update button below the Zen Suite version in the sidebar to download all available app updates.
- Choose **Restart & Update** to reopen Zen Suite and apply downloaded updates, or wait until the next launch. Apps that haven’t run in this session pick up their updates the next time you enable them.
- The Zen Suite host itself uses Sparkle. Its update controls are in **System**.

## Privacy and permissions

Zen Suite has its own bundle ID, preferences and clipboard storage. It does not import standalone history or permission grants.
Clipboard recording requires a separate opt-in inside ClipboardZen. Turning it off in ClipboardZen prevents recording when you add the app again.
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

The host depends only on a pinned ZenKit revision. Each utility publishes its own plugin alongside its standalone DMG. See the [CI/CD diagram and dependency guide](ci/README.md).
Run `swift Tools/icons.swift` to regenerate the app icon and menu bar templates from the Suite mark.
Snapshots compare against fixtures for the running macOS major. With ZEN_SNAPSHOT_OUTPUT set,
a new major renders images for review until references are added.

## Plugin experiment

The [SwitchZen plugin lab](Tools/PluginLab/README.md) tests independent module downloads, Accessibility
and restart-based updates in a separate host. It is excluded from the regular app build.

## License

GPL-3.0-only. See [LICENSE](LICENSE) and [NOTICE](NOTICE). The build includes notices for utility artwork, ZenKit and Sparkle.
