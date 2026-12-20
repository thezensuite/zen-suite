import XCTest
import SwiftUI
import ZenModule
import ZenSystem
import ZenUI
import ZenSnapshots
@testable import ZenSuiteModule

@MainActor
private final class Probe: ZenModule {
    let id = "test.zen.probe." + UUID().uuidString
    var name: String { id }
    var events = [String]()
    var store: UserDefaults?
    func makeSession(in context: ZenModuleContext) -> any ZenSession {
        XCTAssertFalse(context.standalone)
        XCTAssertTrue(context.storageID.hasSuffix(".modules." + id))
        store = context.defaults
        events.append("created")
        return Session(probe: self)
    }
    private final class Session: ZenSession {
        let probe: Probe
        init(probe: Probe) { self.probe = probe }
        func start() { probe.events.append("started") }
        func stop() async { await Task.yield(); probe.events.append("stopped") }
        func presentFeature() { probe.events.append("presented") }
        func settingsView() -> AnyView { AnyView(Text("Fixture")) }
    }
}

final class SuiteTests: XCTestCase {
    @MainActor private func fixture(_ modules: [any ZenModule], saved: [String: Any] = [:]) throws -> Suite {
        let id = "test.zen." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: id) }
        for (key, value) in saved { defaults.set(value, forKey: key) }
        let services = ZenServices(previewLogin: .off, trusted: false, updates: .unavailable, version: "0.1.0")
        let host = try ZenModuleHost(modules: modules, services: services, namespace: id)
        let probes = modules.compactMap { $0 as? Probe }
        let ids = Dictionary(uniqueKeysWithValues: zip(Utility.allCases, probes.map(\.id)))
        for probe in probes {
            let domain = id + ".modules." + probe.id
            addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: domain) }
        }
        return Suite(host: host, defaults: defaults, moduleID: { ids[$0] ?? $0.id })
    }

    @MainActor func testRealModulesAreInertOnFirstLaunch() async throws {
        let suite = try fixture(Suite.modules())
        XCTAssertEqual(suite.host.modules.map(\.id), Utility.allCases.map(\.id))
        suite.start()
        XCTAssertFalse(suite.hideSuite)
        XCTAssertTrue(suite.shortcuts.isEmpty)
        XCTAssertTrue(suite.myApps.isEmpty)
        XCTAssertTrue(suite.active.isEmpty)
        for utility in Utility.allCases {
            XCTAssertNil(suite.host.settingsView(for: utility.id))
            XCTAssertFalse(suite.defaults.bool(forKey: utility.id))
        }
        await suite.shutdown()
    }

    @MainActor func testInUseIsRecoverableWithoutStoppingTheOwner() async throws {
        let probe = Probe()
        // Avoid any dependency on a real standalone app running on this Mac.
        let suite = try fixture([probe])
        let other = try fixture([probe])
        suite.add(.switcher)
        XCTAssertTrue(suite.active.contains(.switcher))
        other.add(.switcher)
        XCTAssertEqual(other.myApps, [.switcher])
        XCTAssertTrue(other.active.isEmpty)
        XCTAssertNotNil(other.errors[.switcher])
        XCTAssertFalse(other.defaults.bool(forKey: Utility.switcher.id))
        XCTAssertEqual(probe.events, ["created", "started"])
        await suite.disable(.switcher)
        other.enable(.switcher)
        XCTAssertTrue(other.active.contains(.switcher))
        XCTAssertNil(other.errors[.switcher])
        await other.shutdown()
    }

    @MainActor func testSessionLifecycleAndPreferences() async throws {
        let probe = Probe()
        let suite = try fixture([probe], saved: [Utility.switcher.id: true])
        suite.start()
        suite.enable(.switcher)
        suite.present(.switcher)
        suite.destination = .app(.switcher)
        XCTAssertNotNil(suite.host.settingsView(for: probe.id))
        await suite.disable(.switcher)
        suite.present(.switcher)
        XCTAssertEqual(suite.destination, .suite)
        XCTAssertNil(suite.host.settingsView(for: probe.id))
        XCTAssertFalse(suite.defaults.bool(forKey: Utility.switcher.id))
        XCTAssertEqual(probe.events, ["created", "started", "presented", "stopped"])
        suite.shortcuts.insert(.switcher)
        suite.hideSuite = true
        suite.enable(.switcher)
        await suite.shutdown()
        suite.enable(.switcher)
        XCTAssertTrue(suite.active.isEmpty)
        XCTAssertEqual(probe.events.suffix(3), ["created", "started", "stopped"])
        XCTAssertTrue(suite.defaults.bool(forKey: Utility.switcher.id))
        let restored = Suite(host: suite.host, defaults: suite.defaults)
        XCTAssertEqual(restored.shortcuts, [.switcher])
        XCTAssertTrue(restored.hideSuite)
    }

    @MainActor func testAddOffRemoveAndReAdd() async throws {
        let probe = Probe()
        let suite = try fixture([probe])
        suite.enable(.switcher)
        XCTAssertTrue(probe.events.isEmpty)
        suite.add(.switcher)
        suite.add(.switcher)
        XCTAssertEqual(suite.myApps, [.switcher])
        XCTAssertEqual(probe.events, ["created", "started"])
        await suite.disable(.switcher)
        XCTAssertEqual(suite.myApps, [.switcher])
        let off = Suite(host: suite.host, defaults: suite.defaults)
        off.start()
        XCTAssertEqual(off.myApps, [.switcher])
        XCTAssertTrue(off.active.isEmpty)
        suite.enable(.switcher)
        suite.shortcuts.insert(.switcher)
        suite.destination = .app(.switcher)
        await suite.remove(.switcher)
        XCTAssertEqual(probe.events.suffix(3), ["created", "started", "stopped"])
        XCTAssertEqual(suite.destination, .discover)
        XCTAssertTrue(suite.myApps.isEmpty)
        XCTAssertTrue(suite.shortcuts.isEmpty)
        XCTAssertFalse(suite.host.isEnabled(probe.id))
        let empty = Suite(host: suite.host, defaults: suite.defaults)
        XCTAssertTrue(empty.myApps.isEmpty)
        suite.add(.switcher)
        XCTAssertEqual(suite.active, [.switcher])
        await suite.shutdown()
    }

    @MainActor func testRemovingOneAppPreservesItsSettingsAndOtherSessions() async throws {
        let first = Probe(), second = Probe()
        let suite = try fixture([first, second])
        suite.add(.bar)
        suite.add(.switcher)
        XCTAssertEqual(suite.myApps, [.switcher, .bar])
        let saved = try XCTUnwrap(first.store)
        saved.set("compact", forKey: "layout")
        suite.destination = .app(.bar)
        await suite.remove(.switcher)
        XCTAssertEqual(suite.destination, .app(.bar))
        XCTAssertEqual(suite.myApps, [.bar])
        XCTAssertEqual(suite.active, [.bar])
        suite.present(.bar)
        XCTAssertEqual(second.events, ["created", "started", "presented"])
        XCTAssertNil(second.store?.string(forKey: "layout"))
        suite.add(.switcher)
        XCTAssertEqual(first.store?.string(forKey: "layout"), "compact")
        await suite.shutdown()
    }

    @MainActor func testLegacyOffAndShortcutPreferencesBecomeMembers() async throws {
        let suite = try fixture(Suite.modules(), saved: [
            Utility.clipboard.id: false, "menuItems": [Utility.switcher.id]
        ])
        suite.start()
        XCTAssertEqual(suite.myApps, [.switcher, .clipboard])
        XCTAssertTrue(suite.active.isEmpty)
        await suite.remove(.clipboard)
        XCTAssertEqual(suite.myApps, [.switcher])
        XCTAssertEqual(suite.defaults.stringArray(forKey: "myApps"), [Utility.switcher.id])
        await suite.shutdown()
    }

    @MainActor func testRemovedAppCannotRestartWithStaleFlags() async throws {
        let probe = Probe()
        let suite = try fixture([probe], saved: [
            "myApps": [String](), Utility.switcher.id: true, "menuItems": [Utility.switcher.id]
        ])
        suite.start()
        XCTAssertTrue(suite.myApps.isEmpty)
        XCTAssertTrue(suite.shortcuts.isEmpty)
        XCTAssertTrue(probe.events.isEmpty)
        await suite.shutdown()
    }

    @MainActor func testOptionalBarShortcutAndLegacyFallback() async throws {
        let bar = Probe()
        let suite = try fixture([Probe(), bar])
        let center = NotificationCenter()
        suite.add(.bar)
        XCTAssertFalse(suite.shortcuts.contains(.bar))
        suite.updateBarIcon(anchor: nil, center: center)
        XCTAssertTrue(suite.legacyBarIcon)
        let token = center.addObserver(forName: Notification.Name("com.thezensuite.BarZen.menuIcon.v1"),
                                       object: nil, queue: nil) { note in
            guard let request = note.object as? NSMutableDictionary else { return XCTFail() }
            XCTAssertEqual(request["visible"] as? Bool, false)
            request["handled"] = true
        }
        suite.updateBarIcon(anchor: nil, center: center)
        center.removeObserver(token)
        XCTAssertFalse(suite.legacyBarIcon)
        suite.present(.bar)
        XCTAssertEqual(bar.events, ["created", "started", "presented"])
        suite.shortcuts.insert(.bar)
        let visible = center.addObserver(forName: Notification.Name("com.thezensuite.BarZen.menuIcon.v1"),
                                         object: nil, queue: nil) { note in
            let request = note.object as? NSMutableDictionary
            XCTAssertEqual(request?["visible"] as? Bool, true)
            request?["handled"] = true
        }
        suite.updateBarIcon(anchor: nil, center: center)
        center.removeObserver(visible)
        XCTAssertFalse(suite.legacyBarIcon)
        await suite.disable(.bar)
        suite.updateBarIcon(anchor: nil, center: center)
        XCTAssertFalse(suite.legacyBarIcon)
        XCTAssertEqual(suite.shortcuts, [.bar])
        let restored = Suite(host: suite.host, defaults: suite.defaults, moduleID: suite.moduleID)
        XCTAssertEqual(restored.shortcuts, [.bar])
        await restored.remove(.bar)
        XCTAssertTrue(restored.shortcuts.isEmpty)
        await suite.shutdown()
    }

    @MainActor func testOptionalBarIconSettingsRender() throws {
        let suite = try fixture([], saved: ["myApps": Utility.allCases.map(\.id)])
        for visible in [false, true] {
            suite.shortcuts = visible ? [.bar] : []
            for dark in [false, true] {
                let data = try ZenSnapshot.render(SuiteSettings(suite: suite, initial: .secondary), dark: dark)
                XCTAssertNotNil(NSImage(data: data))
                if let path = ProcessInfo.processInfo.environment["SUITE_PREVIEW_OUTPUT"] {
                    try data.write(to: URL(fileURLWithPath:path)
                        .appendingPathComponent("bar-\(visible)-dark-\(dark).png"))
                }
            }
        }
    }

    @MainActor func testSnapshots() async throws {
        let suite = try fixture([Probe()], saved: ["myApps": [Utility.switcher.id, Utility.clipboard.id]])
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("References")
        let icons = dir.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Utilities")
        for utility in Utility.allCases {
            let url = icons.appendingPathComponent(utility.displayName + ".png")
            let image = try XCTUnwrap(NSImage(contentsOf: url))
            XCTAssertTrue(image.setName(utility.displayName))
        }
        let record = ProcessInfo.processInfo.environment["ZEN_RECORD_SNAPSHOTS"] == "1"
        suite.enable(.switcher)
        for section in [ZenSection.primary, .secondary, .system] {
            try ZenSnapshot.verify(SuiteSettings(suite: suite, initial: section),
                name: section.rawValue, directory: dir, record: record)
        }
        try ZenSnapshot.verify(QuickPanel(suite: suite, open: { _ in }, settings: { _ in }),
                               name: "panel", directory: dir, record: record)
        await suite.shutdown()

        let fresh = try fixture(Suite.modules())
        fresh.destination = .discover
        try ZenSnapshot.verify(SuiteSettings(suite: fresh), name: "discover", directory: dir, record: record)
        try ZenSnapshot.verify(QuickPanel(suite: fresh, open: { _ in }, settings: { _ in }),
                               name: "empty", directory: dir, record: record)
        await fresh.shutdown()
    }
}
