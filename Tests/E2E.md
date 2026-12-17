# Zen Suite desktop checks

Use an isolated test account on a Mac with synthetic app windows and an empty clipboard.
Record the build SHA, macOS version, architecture, display arrangement, initial permissions and case IDs.
Do not use personal clipboard history, grant access on another account or capture unrelated windows.

Run Smoke with ZS-01 through ZS-03 or Full with all cases. For an individual case, start from a fresh preview
with all utilities off unless the case specifies otherwise. Run `open "dist/Zen Suite.app"` to launch or reopen.

| ID | Procedure | Expected result |
| --- | --- | --- |
| ZS-01 | Launch fresh. Close Settings, click the moon, press Escape and right-click the moon. | Settings appears once, no Dock tile, no utilities or recording enabled. The panel dismisses. The menu offers Settings and Quit. |
| ZS-02 | Start standalone AltTabZen first. Toggle AltTabZen in Overview. Quit the standalone and retry. Then disable the module. | The first attempt explains the conflict and leaves the owner intact. Retry works. The module stops and releases its shortcut. |
| ZS-03 | Enable AltTabZen. Show its shortcut and hide the moon. Reopen from Finder, show the moon and relaunch. | Only selected icons appear. Settings remains reachable. The enabled utility and icon preferences survive a restart. |
| ZS-04 | With Accessibility denied, try window switching and direct paste with synthetic content. Review System. | No unauthorized input. Settings remains usable, with an access control. Retry on the authorized test account and check focus with two test windows. |
| ZS-05 | Enable CmdVZen. Copy a test string with recording off, then opt in and copy a different test string. Disable recording and clear the test history. | Only the second test string appears. Standalone preferences and history stay separate. |
| ZS-06 | With authorized access, enable BarZen, hide a disposable item and use the handle to recover it. Disable BarZen. | The handle stays available while enabled. The hidden item returns before shutdown completes. |
| ZS-07 | On two displays open the panel from each menu bar. Press Command-comma and visit each enabled utility. Quit and reopen. | Panel stays on the chosen display. Settings shows one shared System tab. All enabled utilities resume once. |

After each case restore icon visibility, turn off recording, disable utilities, restore the original test permission state and quit.
Record pass or failure and any regression against the lifecycle and snapshot tests. Save only synthetic evidence.
