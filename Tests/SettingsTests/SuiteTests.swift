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
    func makeSession(in context: ZenModuleContext) -> any ZenSession {
        XCTAssertFalse(context.standalone)
        XCTAssertTrue(context.storageID.hasSuffix(".modules." + id))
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
    @MainActor private func fixture(_ modules: [any ZenModule]) throws -> Suite {
        let id = "test.zen." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: id) }
        let services = ZenServices(previewLogin: .off, trusted: false, updates: .unavailable, version: "0.1.0")
        let host = try ZenModuleHost(modules: modules, services: services, namespace: id)
        let probe = modules.first as? Probe
        return Suite(host: host, defaults: defaults, moduleID: { probe?.id ?? $0.id })
    }

    @MainActor func testRealModulesAreInertOnFirstLaunch() async throws {
        let suite = try fixture(Suite.modules())
        XCTAssertEqual(suite.host.modules.map(\.id), Utility.allCases.map(\.id))
        suite.start()
        XCTAssertFalse(suite.hideSuite)
        XCTAssertTrue(suite.shortcuts.isEmpty)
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
        suite.enable(.switcher)
        XCTAssertTrue(suite.active.contains(.switcher))
        other.enable(.switcher)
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
        let suite = try fixture([probe])
        suite.defaults.set(true, forKey: Utility.switcher.id)
        suite.start()
        suite.enable(.switcher)
        suite.present(.switcher)
        suite.selected = .switcher
        XCTAssertNotNil(suite.host.settingsView(for: probe.id))
        await suite.disable(.switcher)
        suite.present(.switcher)
        XCTAssertNil(suite.selected)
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

    @MainActor func testSnapshots() async throws {
        let suite = try fixture(Suite.modules())
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("References")
        let checkouts = dir.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/checkouts")
        for (utility, slug) in [(Utility.switcher, "alt-tab-zen"), (.bar, "bar-zen"), (.clipboard, "cmd-v-zen")] {
            let url = checkouts.appendingPathComponent(slug + "/Resources/AppIcon.png")
            let image = try XCTUnwrap(NSImage(contentsOf: url))
            XCTAssertTrue(image.setName(utility.rawValue))
        }
        let record = ProcessInfo.processInfo.environment["ZEN_RECORD_SNAPSHOTS"] == "1"
        for section in [ZenSection.primary, .secondary, .system] {
            try ZenSnapshot.verify(SuiteSettings(suite: suite, initial: section),
                name: section.rawValue, directory: dir, record: record)
        }
        try ZenSnapshot.verify(QuickPanel(suite: suite, open: { _ in }, settings: { _ in }),
                               name: "panel", directory: dir, record: record)
        await suite.shutdown()
    }
}
