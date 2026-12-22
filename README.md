# Zen Suite

One macOS menu bar app for [SwitchZen](https://github.com/thezensuite/switch-zen),
[BarZen](https://github.com/thezensuite/bar-zen),
[ClipboardZen](https://github.com/thezensuite/clipboard-zen), [LayoutZen](https://github.com/thezensuite/layout-zen)
and [ShelfZen](https://github.com/thezensuite/shelf-zen).
The app loads each utility in the same process using [ZenKit](https://github.com/thezensuite/zen-kit).

<!-- zen-downloads -->

<img src="Tests/References/panel-dark.png" width="310" alt="Zen Suite menu showing two added apps">

## Getting started

On first launch, watch two short examples for each app and choose **Turn On** or **Not Now**.
Select a progress bar to revisit a scene. Click the preview to pause or replay it.
With Reduce Motion on, use the bars to switch between stills. The examples run locally with sample data.
Choose **Set Up Later** to go straight to Settings. Existing installations keep their choices.

Review your choices before downloading. If you defer Accessibility, enable LayoutZen and BarZen
later in Settings. SwitchZen can still switch apps and ClipboardZen can copy for manual paste.
If a download or activation fails, **Retry** only retries the affected apps.

### Managing apps after setup

1. Select **Zen Suite** at the top of the sidebar to browse every available app. A cloud marks apps that will download on first use.
2. Quit the corresponding standalone app, then turn on the switch to download, verify and start the plugin. Turning it off stops the plugin and keeps its preferences and data.
3. Select **Show Icon** for an enabled app to show its shortcut. The preview reflects your selections. Click an app icon in the preview to hide it again. macOS controls the actual icon order and positioning.
4. Use the gear or the sidebar to open an app’s settings. Turn apps on or off from the Zen Suite overview or menu bar panel. When an app is off, its feature tabs offer an **Enable** button and **System** remains available. **System → Remove App…** deletes its downloaded module and shortcut. Its settings and data stay on this Mac.
5. Click the Zen Suite menu bar icon for your installed apps. Choose **Manage Apps…** to see the full catalog.

Zen Suite loads the [Plugin Registry](https://thezensuite.com/api/plugins) and downloads plugins directly from their GitHub releases. BarZen supports macOS 15 or 26. On other versions its switch shows a requirement before installation. Existing installs remain manageable.

Earlier previews keep previously enabled apps, apps you switched off and apps with a saved menu shortcut. Their on/off states are preserved.

If you used AltTabZen or CmdVZen inside Zen Suite, look for SwitchZen or ClipboardZen under **Apps**. The host carries over your app selections and menu shortcuts. The new plugins have separate settings and data. Clipboard history stays in its original location. Review **Privacy** in ClipboardZen before turning recording on.

Select an added app in the sidebar to configure it. Right-click the Zen Suite icon for quick actions, Settings and Quit.

Use **Show Icon** on the Zen Suite overview to change an app’s shortcut. Zen Suite tightens icon spacing near the camera housing when needed.

Use **General** below the app list to show or hide the Zen Suite icon. Click the Zen Suite logo in the menu bar preview to scroll to this section.
BarZen opens from the Zen Suite panel even with its extra icon off. Select **Show Icon** next to BarZen for direct access. Older BarZen plugins keep their recovery button until updated and restarted.
Reopen Zen Suite from Finder or Spotlight to return to Settings when the Zen Suite icon is hidden.

The suite remembers enabled utilities across launches. Disable a utility before switching back to its standalone app.
Older standalone builds may lack the shared lock. Avoid launching them while the corresponding module is active.

## App updates

Zen Suite checks for updates to installed apps at launch, every six hours, when you open Settings and when your Mac wakes. Automatic checks within five minutes of the last check are skipped. Choose **System → Check for Updates** in an installed app’s settings to check that app immediately.

- **System → Automatic Updates** applies to the individual app. Existing installations keep their previous shared preference until you change it for an app. New installations start with automatic plugin downloads off.
- A dot on **System** marks an available update or a pending restart. Click the arrow beside an app name or choose **Update to …** under **System** to download and verify one update. **Update All** at the bottom of the sidebar includes only installed plugins.
- Choose **Restart & Update** to reopen Zen Suite and apply downloaded updates, or wait until the next launch. Apps that have not run in this session pick up their updates the next time you enable them.
- Zen Suite itself uses Sparkle. In **General**, turn on **Automatically check for Zen Suite updates** for daily checks or use **Check Now**. Sparkle prompts separately before installing a new version of the host.

## Privacy and permissions

Zen Suite has its own bundle ID, preferences and clipboard storage. It does not import standalone history or permission grants.
Clipboard recording requires a separate opt-in during setup or inside ClipboardZen. Turning it off in ClipboardZen prevents recording when you add the app again.
Use **Open System Settings…** below the menu bar preview to allow window control, menu bar management and direct paste. The app list describes which features need access. Review the grant under **General**.
If access is denied, you can still use Settings and disable individual utilities.
Launch at login stays off unless you turn it on.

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
