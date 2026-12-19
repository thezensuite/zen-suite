import AppKit
import DeckCore
import ZenCompatibility
import ZenModule

@_cdecl("zen_lab_plugin_v1")
@MainActor
public func makePlugin() -> UnsafeMutableRawPointer {
    #if WINDOW_LIST
    let build = 2
    #else
    let build = 1
    #endif
    let plugin = LabPlugin(SwitchZenModule(), build: build) { target in
        let trusted = ZenPermissions.live.isTrusted
        var read = false
        if trusted {
            let app = AXUIElementCreateApplication(target)
            ZenAX.setTimeout(0.5, on: app)
            read = ZenAX.attribute(app, kAXRoleAttribute) as? String == kAXApplicationRole
        }
        var slots = 0
        let start = Selection.start(active: 0, backwards: false, count: 3)
        guard start == 1 else { return (getpid(), trusted, read, -1) }
        #if WINDOW_LIST
        // Only the second pinned SwitchZen revision implements this layout.
        let strip = StripLayout(count: 3, screenWidth: 1440, searching: false)
        let layout = WindowListLayout(strip: strip, screen: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                      visible: 0..<3, selected: start, count: 12)
        slots = layout.visible(count: 12, anchor: 10).count
        #endif
        return (getpid(), trusted, read, slots)
    }
    return Unmanaged.passRetained(plugin).toOpaque()
}
