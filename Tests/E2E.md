# Zen Suite desktop checks

Use an isolated test account on a Mac with synthetic app windows and an empty clipboard.
Record the build SHA, macOS version, architecture, display arrangement, initial permissions and case IDs.
Do not use personal clipboard history, grant access on another account or capture unrelated windows.

Run Smoke with ZS-01 through ZS-03 or Full with all cases. For an individual case, start from a fresh preview
with all utilities off unless the case specifies otherwise. Run `open "dist/Zen Suite.app"` to launch or reopen.

| ID | Procedure | Expected result |
| --- | --- | --- |
| ZS-01 | Launch fresh. Close Settings, click the Zen Suite icon, press Escape and right-click the Zen Suite icon. | Discover appears, no Dock tile, no utilities or recording enabled. The empty Zen Suite menu offers Add Apps… and no switches. The panel dismisses. The menu offers Settings and Quit. |
| ZS-02 | Start standalone SwitchZen first. Add SwitchZen in Discover. Quit the standalone and retry. Then disable the module. | The first attempt explains the conflict and leaves the owner intact. Retry works. The module stops and releases its shortcut. |
| ZS-03 | Add SwitchZen. Show its shortcut and hide the Zen Suite icon. Reopen from Finder, show the Zen Suite icon and relaunch. | Only selected icons appear. Settings remains reachable. The enabled utility and icon preferences survive a restart. |
| ZS-04 | With SwitchZen and ClipboardZen added and Accessibility denied, try window switching and direct paste with synthetic content. Review System. | No unauthorized input. Settings remains usable, with an access control. Retry on the authorized test account and check focus with two test windows. |
| ZS-05 | Add ClipboardZen. Copy a test string with recording off, then opt in and copy a different test string. Disable recording and clear the test history. | Only the second test string appears. Standalone preferences and history stay separate. |
| ZS-06 | With authorized access, add BarZen and hide a disposable item. Open BarZen from the Suite panel, then enable its extra icon in Menu Bar. Restart, toggle it off and disable BarZen. | No extra icon by default. Both entry points open the same hidden items. Exactly one BarZen button survives restart when selected. Turning it off preserves hiding. Disabling BarZen restores the item. |
| ZS-06a | Hide both icons. Reopen from Spotlight, enable the Suite icon and use the recovery shortcut. Repeat with a legacy BarZen plugin. | Settings remain reachable, recovery works and no duplicate icon appears. The older plugin shows its required button and an update hint. Restore original settings. |
| ZS-06b | With BarZen 0.6.9 or later hiding a probe, turn both icons off. Enable only BarZen, enable both, then disable BarZen. Hide and restore Zen Suite again. | The visible icon count follows 0, 1, 2, 1, 0, 1 with no blank slot. The Suite icon returns on the visible side of the divider and opens the panel. The probe stays hidden. |
| ZS-07 | On two displays open the panel from each menu bar. Press Command-comma and visit each enabled utility. Quit and reopen. | Panel stays on the chosen display. Settings shows one shared System tab. All enabled utilities resume once. |
| ZS-08 | Add just ClipboardZen. Change a non-sensitive setting. Switch it off and relaunch. Remove it from My Apps via the ellipsis menu, then add it again. | Only ClipboardZen appears in the sidebar and the Zen Suite menu. Off persists. Remove clears its shortcut and returns to Discover. Adding it again restores the setting. |
| ZS-09 | Upgrade a test account with one enabled and one previously disabled utility. | Both appear in My Apps, only the enabled app starts, and any untouched utility stays in Discover. |

After each case restore icon visibility, turn off recording, disable utilities, restore the original test permission state and quit.
Record pass or failure and any regression against the lifecycle and snapshot tests. Save only synthetic evidence.
