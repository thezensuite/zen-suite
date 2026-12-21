# Zen Suite desktop checks

Use an isolated test account on a Mac with synthetic app windows and an empty clipboard.
Record the build SHA, macOS version, architecture, display arrangement, initial permissions and case IDs.
Do not use personal clipboard history, grant access on another account or capture unrelated windows.

Run Smoke with ZS-01 through ZS-03 or Full with all cases. For an individual case, start from a fresh preview
with all utilities off unless the case specifies otherwise. Run `open "dist/Zen Suite.app"` to launch or reopen.

| ID | Procedure | Expected result |
| --- | --- | --- |
| ZS-01 | Launch fresh. Close Settings, click the Zen Suite icon, press Escape and right-click the Zen Suite icon. | Zen Suite shows the full catalog, no Dock tile, no utilities or recording enabled. The empty Zen Suite menu offers Manage Apps… and no switches. The panel dismisses. The menu offers Settings and Quit. |
| ZS-02 | Start standalone SwitchZen first. Turn on SwitchZen in the app list. Quit the standalone and retry. Then disable the module. | The first attempt explains the conflict and leaves the owner intact. Retry works. The module stops and releases its shortcut. |
| ZS-03 | Add SwitchZen. Show its shortcut and hide the Zen Suite icon. Reopen from Finder, show the Zen Suite icon and relaunch. | Only selected icons appear. Settings remains reachable. The enabled utility and icon preferences survive a restart. |
| ZS-04 | With SwitchZen and ClipboardZen added and Accessibility denied, try window switching and direct paste with synthetic content. Review the permission notice below the menu bar preview. | No unauthorized input. Settings remains usable, with an access control. Retry on the authorized test account and check focus with two test windows. |
| ZS-05 | Add ClipboardZen. Copy a test string with recording off, then opt in and copy a different test string. Disable recording and clear the test history. | Only the second test string appears. Standalone preferences and history stay separate. |
| ZS-06 | With authorized access, add BarZen and hide a disposable item. Open BarZen from the Suite panel, then select Show Icon next to BarZen. Restart, toggle it off and disable BarZen. | No extra icon by default. Both entry points open the same hidden items. Exactly one BarZen button survives restart when selected. Turning it off preserves hiding. Disabling BarZen restores the item. |
| ZS-06a | Hide both icons. Reopen from Spotlight, enable the Suite icon and use the recovery shortcut. Repeat with a legacy BarZen plugin. | Settings remain reachable, recovery works and no duplicate icon appears. The older plugin shows its required button and an update hint. Restore original settings. |
| ZS-06b | With BarZen 0.6.9 or later hiding a probe, turn both icons off. Enable only BarZen, enable both, then disable BarZen. Hide and restore Zen Suite again. | The visible icon count follows 0, 1, 2, 1, 0, 1 with no blank slot. The Suite icon returns on the visible side of the divider and opens the panel. The probe stays hidden. |
| ZS-07 | On two displays open the panel from each menu bar. Press Command-comma and visit each enabled utility. Quit and reopen. | Panel stays on the chosen display. The sidebar shows the logo and version together, including during updates. General appears below Apps on the Zen Suite overview. Click the logo in the preview to scroll to General. BarZen has no single-tab picker. All enabled utilities resume once. |
| ZS-08 | Add just ClipboardZen. Change a non-sensitive setting. Switch it off and relaunch. Choose Remove App in its settings and enable it again. | All apps remain in the sidebar. Only ClipboardZen appears in the quick panel. Off persists. Remove clears its shortcut and returns to the Zen Suite overview. Adding it again restores the setting. |
| ZS-09 | Upgrade a test account with one enabled and one previously disabled utility. | Both appear in the app list, only the enabled app starts, and untouched utilities stay off and show a cloud. |
| ZS-10 | Show two shortcuts. Hide one from the preview and toggle the other off and on. | The enabled icons match the preview. A disabled app keeps its shortcut preference. The preview does not change the system clock, battery or icon order. |
| ZS-11 | With automatic downloads off and two updates available, use one sidebar arrow and inspect both settings pages. Download the other from its page. Cancel the restart, then confirm it. | Only the requested plugin downloads each time. Both ready updates appear in the confirmation. Cancel keeps sessions active. Restart restores enabled apps with both updates applied. |
| ZS-12 | In an isolated test account with pending plugin updates, choose Update All. Separately use Check Now under General with a signed host update available. | Update All stages only the plugins. The host version remains unchanged. Sparkle shows the host prompt separately. Defer the host and verify the plugin selections remain intact. |
| ZS-13 | Enable automatic downloads for one of two plugins. Reopen the app, then revoke and restore Accessibility on the test account. | Only the selected plugin downloads automatically. The notice and affected summaries follow permission changes without enabling clipboard recording. |
| ZS-14 | With all four plugins installed, relaunch offline and open the Zen Suite panel twice. Inspect the sidebar and menu bar preview with the LayoutZen shortcut enabled. | LayoutZen shows its own icon on the first frame alongside the other three apps, with no placeholder or network delay. The shortcut uses its own template. |

After each case restore icon visibility, turn off recording, disable utilities, restore the original test permission state and quit.
Record pass or failure and any regression against the lifecycle and snapshot tests. Save only synthetic evidence.
