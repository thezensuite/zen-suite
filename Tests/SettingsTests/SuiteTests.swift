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
        return Session(probe: self, context: context)
    }
    private final class Session: ZenSession {
        let probe: Probe
        let context: ZenModuleContext
        init(probe: Probe, context: ZenModuleContext) {
            self.probe = probe
            self.context = context
        }
        func start() { probe.events.append("started") }
        func stop() async { await Task.yield(); probe.events.append("stopped") }
        func presentFeature() { probe.events.append("presented") }
        func settingsView() -> AnyView {
            context.settings(ZenSettings(tabs: ZenTabs("Feature", "Shortcuts"), services: context.services,
                                        height: 510) { section in
                Text(section == .primary ? "Feature settings" : "Shortcut settings")
            } footer: { Text("Feature footer") })
        }
    }
}

final class SuiteTests: XCTestCase {
    @MainActor private func fixture(_ modules: [any ZenModule], saved: [String: Any] = [:],
                                    systemMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                                    store: PluginStore? = nil, services: ZenServices? = nil) throws -> Suite {
        let id = "test.zen." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: id) }
        for (key, value) in saved { defaults.set(value, forKey: key) }
        let services = services ?? ZenServices(previewLogin: .off, trusted: false, updates: .unavailable, version: "0.1.0")
        let host = try ZenModuleHost(modules: modules, services: services, namespace: id)
        let probes = modules.compactMap { $0 as? Probe }
        let ids = Dictionary(uniqueKeysWithValues: zip(Utility.allCases, probes.map(\.id)))
        for probe in probes {
            let domain = id + ".modules." + probe.id
            addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: domain) }
        }
        return Suite(host: host, defaults: defaults, store: store, systemMajor: systemMajor, moduleID: { ids[$0] ?? $0.id })
    }

    @MainActor func testSuiteIconReturnsToItsMostRecentPositionAfterRemoval() throws {
        let defaults = try fixture([]).defaults
        let key = "NSStatusItem Preferred Position Zen Suite"
        defaults.set(498, forKey: "NSStatusItem Preferred Position Boundary")
        for position in [409.0, 327.5] {
            defaults.set(position, forKey: key)
            SuiteIconPosition.remember(in: defaults)
            defaults.removeObject(forKey: key)
            SuiteIconPosition.prepare(in: defaults, barActive: true)
            XCTAssertEqual(defaults.double(forKey: key), position)
        }
        defaults.set(381, forKey: key)
        SuiteIconPosition.prepare(in: defaults, barActive: true)
        XCTAssertEqual(defaults.double(forKey: key), 381)
        XCTAssertEqual(defaults.double(forKey: "NSStatusItem Preferred Position Boundary"), 498)
    }

    @MainActor func testMissingSuitePositionOnlyGetsAFallbackWithBarZenActive() throws {
        let defaults = try fixture([]).defaults
        let key = SuiteIconPosition.preferred
        SuiteIconPosition.prepare(in: defaults, barActive: false)
        XCTAssertNil(defaults.object(forKey: key))
        SuiteIconPosition.prepare(in: defaults, barActive: true)
        XCTAssertGreaterThan(defaults.double(forKey: key), 0)
        XCTAssertLessThan(defaults.double(forKey: key), 240)
        XCTAssertNil(defaults.object(forKey: "NSStatusItem Preferred Position BarZen"))
    }

    @MainActor func testNotchSpacingRestoresOnlyWhenExpandedButtonsFit() {
        let area = CGRect(x: 848, y: 0, width: 664, height: 32)
        func compact(_ x: CGFloat, count: Int, y: CGFloat = 0) -> Bool {
            let frame = CGRect(x: x, y: y, width: count > 0 ? 26 : 38, height: 37)
            return MenuBarSpacing.needsCompactSpacing(frames: [frame], safeArea: area, compactCount: count)
        }
        XCTAssertTrue(compact(794, count: 0))
        XCTAssertTrue(compact(831, count: 0))
        XCTAssertTrue(compact(879, count: 4))
        XCTAssertFalse(compact(1050, count: 1))
        XCTAssertFalse(compact(-2410, count: 0))
        XCTAssertFalse(compact(831, count: 0, y: 982))
    }

    @MainActor func testShowIconPlacesShortcutsOnVisibleSideOfBarZen() throws {
        let defaults = try fixture([]).defaults
        let boundary = "NSStatusItem Preferred Position Boundary"
        defaults.set(450, forKey: boundary)
        defaults.set(412, forKey: SuiteIconPosition.preferred)
        defaults.set(240, forKey: "NSStatusItem Preferred Position BarZen")
        let names = ["SwitchZen", "ClipboardZen", "LayoutZen"]
        for (index, name) in names.enumerated() {
            let key = "NSStatusItem Preferred Position " + name
            if index > 0 { defaults.set(450 + index, forKey: key) }
            SuiteIconPosition.prepare(in: defaults, barActive: true, name: name)
            let position = defaults.double(forKey: key)
            XCTAssertGreaterThan(position, 0)
            XCTAssertLessThan(position, 412)
        }
        XCTAssertEqual(defaults.double(forKey: boundary), 450)
        XCTAssertEqual(defaults.double(forKey: SuiteIconPosition.preferred), 412)
        XCTAssertEqual(defaults.double(forKey: "NSStatusItem Preferred Position BarZen"), 240)
    }

    @MainActor func testShortcutPreservesCustomPositionUnlessDividerMovesPastIt() throws {
        let defaults = try fixture([]).defaults
        let key = "NSStatusItem Preferred Position SwitchZen"
        let boundary = "NSStatusItem Preferred Position Boundary"
        func prepare(_ bar: Bool) {
            SuiteIconPosition.prepare(in: defaults, barActive: bar, name: "SwitchZen")
        }
        prepare(false)
        XCTAssertNil(defaults.object(forKey: key))
        defaults.set(480, forKey: boundary)
        defaults.set(365.5, forKey: key)
        prepare(true)
        XCTAssertEqual(defaults.double(forKey: key), 365.5)
        SuiteIconPosition.remember(in: defaults, name: "SwitchZen")
        defaults.removeObject(forKey: key)
        prepare(true)
        XCTAssertEqual(defaults.double(forKey: key), 365.5)
        defaults.set(310, forKey: boundary)
        prepare(true)
        XCTAssertLessThan(defaults.double(forKey: key), 310)
        XCTAssertGreaterThan(defaults.double(forKey: key), 0)
        XCTAssertNil(defaults.object(forKey: SuiteIconPosition.preferred))
    }

    @MainActor func testBarRequirementsApplyToAddAndRetryButKeepExistingInstalls() async throws {
        for major in [14, 15, 16, 26, 27, 28] {
            let permitted = major == 15 || major == 26
            let bar = Probe()
            let suite = try fixture([Probe(), bar], systemMajor: major)
            XCTAssertEqual(suite.requirement(for: .bar), permitted ? nil : "macOS 15 or 26")
            XCTAssertNil(suite.requirement(for: .switcher))
            suite.add(.bar)
            suite.retry(.bar)
            XCTAssertEqual(suite.added.contains(.bar), permitted)
            XCTAssertEqual(suite.active.contains(.bar), permitted)
            XCTAssertEqual(bar.events.isEmpty, !permitted)
            XCTAssertTrue(suite.busy.isEmpty)
            await suite.shutdown()
        }

        let old = try fixture([Probe(), Probe()], saved: [
            "myApps": [Utility.bar.id], Utility.bar.id: true
        ], systemMajor: 27)
        old.start()
        XCTAssertTrue(old.active.contains(.bar))
        XCTAssertNotNil(old.host.settingsView(for: old.moduleID(.bar)))
        await old.disable(.bar)
        old.retry(.bar)
        XCTAssertTrue(old.active.contains(.bar))
        await old.remove(.bar)
        old.add(.bar)
        XCTAssertTrue(old.added.isEmpty)
        await old.shutdown()
    }

    @MainActor func testLegacySelectionsMigrateOnlyHostStateOnce() async throws {
        let oldSwitch = "com.thezensuite.AltTabZen", oldClip = "com.thezensuite.CmdVZen"
        for explicit in [false, true] {
            var saved: [String: Any] = [oldSwitch: true, oldClip: false, "menuItems": [oldSwitch]]
            if explicit { saved["myApps"] = [oldSwitch, oldClip] }
            let suite = try fixture([Probe(), Probe(), Probe()], saved: saved)
            XCTAssertEqual(suite.renamed, [.switcher, .clipboard])
            XCTAssertEqual(suite.myApps, [.switcher, .clipboard])
            XCTAssertEqual(suite.shortcuts, [.switcher])
            XCTAssertEqual(suite.defaults.object(forKey: Utility.clipboard.id) as? Bool, false)
            XCTAssertNil(suite.defaults.object(forKey: "capture"))
            suite.start()
            XCTAssertEqual(suite.active, [.switcher])
            await suite.disable(.switcher)
            await suite.remove(.clipboard)
            let again = Suite(host: suite.host, defaults: suite.defaults, moduleID: suite.moduleID)
            XCTAssertEqual(again.renamed, [.switcher])
            again.dismissNameChanges()
            XCTAssertTrue(again.renamed.isEmpty)
            XCTAssertNil(again.defaults.object(forKey: "renamedApps"))
            again.start()
            XCTAssertEqual(again.myApps, [.switcher])
            XCTAssertTrue(again.active.isEmpty)
            XCTAssertEqual(again.shortcuts, [.switcher])
            await again.shutdown()
        }
    }

    @MainActor func testNewSelectionAndRemovalWinOverRetiredFlags() throws {
        let old = "com.thezensuite.AltTabZen"
        let current = Utility.switcher.id
        let both = try fixture([], saved: [
            "myApps": [old, current], "menuItems": [current, old], current: false, old: true
        ])
        XCTAssertEqual(both.myApps, [.switcher])
        XCTAssertEqual(both.defaults.stringArray(forKey: "myApps"), [current])
        XCTAssertEqual(both.defaults.stringArray(forKey: "menuItems"), [current])
        XCTAssertFalse(both.defaults.bool(forKey: current))
        XCTAssertTrue(both.renamed.isEmpty)
        let hidden = try fixture([], saved: [
            "myApps": [old, current], "menuItems": [old], current: false, old: true
        ])
        XCTAssertTrue(hidden.shortcuts.isEmpty)
        XCTAssertEqual(hidden.defaults.stringArray(forKey: "menuItems"), [])
        let flagsOnly = try fixture([], saved: ["menuItems": [old], old: true, current: false])
        XCTAssertTrue(flagsOnly.shortcuts.isEmpty)
        XCTAssertTrue(flagsOnly.renamed.isEmpty)
        let removed = try fixture([], saved: ["myApps": [String](), "menuItems": [old], old: true])
        XCTAssertTrue(removed.renamed.isEmpty)
        XCTAssertEqual(removed.defaults.stringArray(forKey: "menuItems"), [])
        XCTAssertTrue(removed.myApps.isEmpty)
        XCTAssertTrue(removed.shortcuts.isEmpty)
        XCTAssertNil(removed.defaults.object(forKey: current))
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
        XCTAssertEqual(suite.destination, .app(.switcher))
        XCTAssertNil(suite.host.settingsView(for: probe.id))
        XCTAssertFalse(suite.defaults.bool(forKey: Utility.switcher.id))
        XCTAssertEqual(probe.events, ["created", "started", "presented", "stopped"])
        suite.shortcuts.insert(.switcher)
        suite.hideSuite = true
        suite.enable(.switcher)
        XCTAssertEqual(suite.destination, .app(.switcher))
        XCTAssertNotNil(suite.host.settingsView(for: probe.id))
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
        XCTAssertEqual(suite.destination, .suite)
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
        let suite = try fixture([first, second], systemMajor: 26)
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
        let suite = try fixture([Probe(), bar], systemMajor: 26)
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

    @MainActor func testOptionalBarIconSettingsRender() async throws {
        let suite = try fixture([Probe(), Probe()], systemMajor: 26)
        suite.add(.bar)
        for visible in [false, true] {
            suite.shortcuts = visible ? [.bar] : []
            for dark in [false, true] {
                let data = try ZenSnapshot.render(SuiteSettings(suite: suite), dark: dark)
                XCTAssertNotNil(NSImage(data: data))
                if let path = ProcessInfo.processInfo.environment["SUITE_PREVIEW_OUTPUT"] {
                    try data.write(to: URL(fileURLWithPath:path)
                        .appendingPathComponent("bar-\(visible)-dark-\(dark).png"))
                }
            }
        }
        await suite.shutdown()
    }

    @MainActor func testSingleUpdateLeavesOtherAppsAndNavigationAlone() async throws {
        let (suite, _) = try updateFixture()
        suite.destination = .app(.bar)
        await suite.checkUpdates(manual: true)
        XCTAssertTrue(suite.canDownload(.clipboard))
        XCTAssertFalse(suite.canDownload(.bar))
        await suite.downloadUpdates(only: .clipboard)
        XCTAssertEqual(suite.ready, [.clipboard])
        XCTAssertEqual(Set(suite.candidates.keys), [.switcher])
        XCTAssertNil(suite.store?.receipt(.switcher).pending)
        XCTAssertEqual(suite.destination, .app(.bar))
        await suite.downloadUpdates(only: .clipboard)
        XCTAssertNil(suite.store?.receipt(.switcher).pending)
        await suite.downloadUpdates()
        XCTAssertEqual(suite.ready, [.clipboard, .switcher])
        await suite.shutdown()
    }

    @MainActor func testPreviewMirrorsEnabledShortcutsAndLegacyBarIcon() async throws {
        let suite = try fixture([Probe(), Probe(), Probe()], systemMajor: 26)
        var changes = 0
        suite.refreshIcons = { changes += 1 }
        suite.setMenuIcon(true, for: .switcher)
        XCTAssertEqual(changes, 0)
        XCTAssertTrue(suite.previewIcons.isEmpty)
        suite.retry(.switcher)
        suite.setMenuIcon(true, for: .switcher)
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(suite.previewIcons, [.switcher])
        await suite.disable(.switcher)
        XCTAssertTrue(suite.previewIcons.isEmpty)
        XCTAssertTrue(suite.shortcuts.contains(.switcher))
        suite.retry(.switcher)
        suite.retry(.bar)
        suite.updateBarIcon(anchor: nil, center: NotificationCenter())
        XCTAssertFalse(suite.canChangeIcon(.bar))
        suite.setMenuIcon(false, for: .bar)
        XCTAssertEqual(suite.previewIcons, [.switcher, .bar])
        suite.setMenuIcon(false, for: .switcher)
        XCTAssertEqual(suite.previewIcons, [.bar])
        XCTAssertTrue(suite.shortcuts.isEmpty)
        await suite.shutdown()
    }

    // Use a pinned, local catalog and synthetic receipts. No executable is loaded.
    @MainActor private func updateFixture(automatic: Bool = false) throws -> (Suite, URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: base) }
        let applications = Utility.allCases
        let data = Data("test payload".utf8)
        let entries = applications.map { app in
            PluginRelease(name: app.rawValue, version: app == .bar ? "1.0.0" : "1.1.0",
                          sha256: pluginHash(data), api: 1)
        }
        let catalog = try JSONEncoder().encode(PluginCatalog(plugins: entries))
        try catalog.write(to: base.appendingPathComponent("catalog.json"))
        let source = PluginSource(base: base, team: nil, localHash: pluginHash(catalog))
        let store = PluginStore(source: source, root: base.appendingPathComponent("plugins"))
        let suite = try fixture(applications.map { _ in Probe() }, saved: [
            "myApps": applications.map(\.id), "automaticPlugins": automatic
        ], store: store)
        for (app, entry) in zip(applications, entries) {
            try data.write(to: base.appendingPathComponent(entry.file))
            let installed = PluginRelease(name: app.rawValue, version: "1.0.0", sha256: pluginHash(data), api: 1)
            let directory = store.root.appendingPathComponent(app.rawValue)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(PluginReceipt(current: installed))
                .write(to: directory.appendingPathComponent("state.json"))
            suite.enable(app)
        }
        return (suite, base)
    }

    @MainActor func testPerAppDownloadsRespectExistingPreferencesAndManualBatch() async throws {
        let (suite, _) = try updateFixture(automatic: true)
        suite.setAutomaticUpdates(false, for: .clipboard)
        await suite.checkUpdates()
        XCTAssertEqual(suite.ready, [.switcher])
        XCTAssertEqual(Set(suite.candidates.keys), [.clipboard])
        XCTAssertNil(suite.store?.receipt(.clipboard).pending)
        XCTAssertEqual(suite.defaults.object(forKey: "automaticPlugins") as? Bool, true)
        let restored = Suite(host: suite.host, defaults: suite.defaults, store: suite.store)
        XCTAssertFalse(restored.automaticUpdates(for: .clipboard))
        XCTAssertTrue(restored.automaticUpdates(for: .switcher))
        await suite.downloadUpdates()
        XCTAssertEqual(suite.ready, [.switcher, .clipboard])
        XCTAssertFalse(suite.automaticUpdates(for: .clipboard))
        XCTAssertNil(suite.defaults.object(forKey: "SUEnableAutomaticChecks"))
        await suite.shutdown()
    }

    @MainActor func testSingleCheckPreservesOtherAppAndDoesNotThrottleScheduledScan() async throws {
        let (suite, _) = try updateFixture()
        let now = Date()
        await suite.checkUpdates(manual: true, only: .clipboard, now: now)
        XCTAssertEqual(Set(suite.candidates.keys), [.clipboard])
        await suite.checkUpdates(now: now)
        XCTAssertEqual(Set(suite.candidates.keys), [.clipboard, .switcher])
        suite.setAutomaticUpdates(true, for: .clipboard)
        await suite.checkUpdates(manual: true, only: .clipboard, now: now)
        XCTAssertEqual(suite.ready, [.clipboard])
        XCTAssertEqual(Set(suite.candidates.keys), [.switcher])
        XCTAssertNil(suite.store?.receipt(.switcher).pending)
        await suite.shutdown()
    }

    @MainActor func testFreshAndExistingDefaultsAndAuthorizationStates() async throws {
        let fresh = try fixture([Probe()])
        XCTAssertFalse(fresh.automaticUpdates(for: .switcher))
        fresh.add(.switcher)
        XCTAssertTrue(fresh.needsAccess(.switcher))
        XCTAssertEqual(fresh.appDescription(.switcher), "App switching only")
        XCTAssertFalse(fresh.needsAccess(.bar))
        XCTAssertFalse(fresh.checksForHostUpdates)
        await fresh.shutdown()
        let trusted = ZenServices(previewLogin: .off, trusted: true, updates: .automatic)
        let prior = try fixture([Probe()], saved: ["didWelcome": true], services: trusted)
        prior.add(.switcher)
        XCTAssertTrue(prior.automaticUpdates(for: .switcher))
        XCTAssertFalse(prior.needsAccess(.switcher))
        prior.setAutomaticUpdates(false, for: .switcher)
        XCTAssertTrue(prior.checksForHostUpdates)
        await prior.shutdown()
    }

    @MainActor func testOnlySuccessfulUpdateHelperSignalsBeforeShutdown() throws {
        let center = NotificationCenter()
        let notice = Notification.Name("com.thezensuite.ZenSuite.willRestartForUpdate.v1")
        let delivered = expectation(description: "Update restart signaled once")
        delivered.assertForOverFulfill = true
        let token = center.addObserver(forName: notice, object: nil, queue: nil) { _ in delivered.fulfill() }
        defer { center.removeObserver(token) }
        XCTAssertThrowsError(try SuiteApp.startUpdateHelper(center: center) { throw PluginError.restart })
        try SuiteApp.startUpdateHelper(center: center) {}
        wait(for: [delivered], timeout: 0)
    }

    @MainActor func testCheckDownloadAndExplicitRestart() async throws {
        let (suite, _) = try updateFixture()
        var restarts = 0
        suite.relaunch = { restarts += 1 }
        await suite.checkUpdates(manual: true)
        XCTAssertEqual(Set(suite.candidates.keys), [.switcher, .clipboard])
        XCTAssertNil(suite.store?.receipt(.clipboard).pending)
        suite.restartToUpdate()
        XCTAssertEqual(restarts, 0)
        await suite.downloadUpdates()
        XCTAssertTrue(suite.candidates.isEmpty)
        XCTAssertEqual(suite.ready, [.switcher, .clipboard])
        XCTAssertEqual(suite.store?.receipt(.switcher).current?.version, "1.0.0")
        XCTAssertEqual(suite.store?.receipt(.clipboard).pending?.version, "1.1.0")
        await suite.checkUpdates(manual: true)
        XCTAssertTrue(suite.candidates.isEmpty)
        XCTAssertEqual(restarts, 0)
        suite.restartToUpdate()
        XCTAssertEqual(restarts, 1)
        suite.relaunch = { throw PluginError.restart }
        suite.restartToUpdate()
        XCTAssertTrue(suite.restartFailed)
        await suite.shutdown()
        XCTAssertFalse(suite.canRestart)
    }

    @MainActor func testFailedDownloadKeepsSuccessfulUpdateAndRetriesOnlyFailedApp() async throws {
        let (suite, base) = try updateFixture(automatic: true)
        let source = try XCTUnwrap(suite.store?.source)
        let catalog = try await source.catalog()
        let url = base.appendingPathComponent(try catalog.release(for: .clipboard).file)
        let payload = try Data(contentsOf: url)
        try Data("invalid".utf8).write(to: url)
        await suite.checkUpdates()
        XCTAssertEqual(suite.ready, [.switcher])
        XCTAssertEqual(Set(suite.candidates.keys), [.clipboard])
        XCTAssertEqual(suite.failedDownloads, [.clipboard])
        XCTAssertNil(suite.store?.receipt(.clipboard).pending)
        XCTAssertTrue(suite.busy.isEmpty)
        try payload.write(to: url)
        await suite.downloadUpdates()
        XCTAssertEqual(suite.ready, [.clipboard, .switcher])
        XCTAssertTrue(suite.failedDownloads.isEmpty)
        await suite.remove(.switcher)
        XCTAssertEqual(suite.ready, [.clipboard])
        await suite.shutdown()
    }

    @MainActor func testThrottlingAndUnloadedAppsDoNotAskToRestart() async throws {
        let (suite, _) = try updateFixture()
        await suite.disable(.clipboard)
        let now = Date()
        await suite.checkUpdates(now: now)
        await suite.remove(.switcher)
        XCTAssertEqual(Set(suite.candidates.keys), [.clipboard])
        suite.setAutomaticUpdates(true, for: .clipboard)
        await suite.checkUpdates(now: now.addingTimeInterval(120))
        XCTAssertNil(suite.store?.receipt(.clipboard).pending)
        await suite.checkUpdates(now: now.addingTimeInterval(301))
        XCTAssertNotNil(suite.store?.receipt(.clipboard).pending)
        XCTAssertTrue(suite.ready.isEmpty)
        XCTAssertTrue(suite.candidates.isEmpty)
        XCTAssertFalse(suite.canRestart)
        await suite.shutdown()
    }

    @MainActor private func registerSettingsIcons() throws -> [NSImage] {
        let icons = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Utilities")
        var registered = [NSImage]()
        for app in Utility.allCases where NSImage(named: app.displayName) == nil {
            let image = try XCTUnwrap(NSImage(contentsOf: icons.appendingPathComponent(app.displayName + ".png")))
            XCTAssertTrue(image.setName(app.displayName))
            registered.append(image)
        }
        for name in ["SuiteTemplate"] + Utility.allCases.map({ $0.displayName + "Template" }) where NSImage(named: name) == nil {
            let folder = name == "SuiteTemplate" ? icons.deletingLastPathComponent() : icons
            let file = folder.appendingPathComponent(name + "@2x.png")
            let image = try XCTUnwrap(NSImage(contentsOf: file))
            XCTAssertTrue(image.setName(name))
            registered.append(image)
        }
        return registered
    }

    @MainActor func testAppUpdateRemainsOnSelectedPageUntilRestart() async throws {
        let (suite, _) = try updateFixture()
        suite.destination = .app(.clipboard)
        await suite.checkUpdates(manual: true)
        let available = try ZenSnapshot.render(SuiteSettings(suite: suite), dark: true)
        XCTAssertTrue(suite.canDownload(.clipboard))
        await suite.downloadUpdates(only: .clipboard)
        let ready = try ZenSnapshot.render(SuiteSettings(suite: suite), dark: true)
        XCTAssertNotEqual(available, ready)
        XCTAssertEqual(suite.destination, .app(.clipboard))
        XCTAssertTrue(suite.ready.contains(.clipboard))
        XCTAssertFalse(suite.canDownload(.clipboard))
        XCTAssertTrue(suite.canDownload(.switcher))
        XCTAssertTrue(suite.canRestart)
        await suite.shutdown()
    }

    @MainActor func testEmbeddedSystemControlsAndUpdateStates() async throws {
        let (suite, _) = try updateFixture()
        let registered = try registerSettingsIcons()
        defer { for image in registered { image.setName(nil) } }
        let app = Utility.switcher
        suite.destination = .app(app)
        @MainActor func render(_ name: String, _ section: ZenSection, dark: Bool) throws -> Data {
            let page = AppSettings(suite: suite, app: app, section: section).frame(width: 580, height: 628)
            let data = try ZenSnapshot.render(page, dark: dark)
            let image = try XCTUnwrap(NSBitmapImageRep(data: data))
            XCTAssertEqual(image.pixelsWide, 1160)
            XCTAssertEqual(image.pixelsHigh, 1256)
            if let path = ProcessInfo.processInfo.environment["ZEN_SNAPSHOT_OUTPUT"] {
                let root = URL(fileURLWithPath: path)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                let file = "plugin-" + name + (dark ? "-dark.png" : "-light.png")
                try data.write(to: root.appendingPathComponent(file))
            }
            return data
        }

        // Compare the update controls themselves. Most of the page is empty space.
        func topControls(_ data: Data) throws -> Data {
            let image = try XCTUnwrap(NSBitmapImageRep(data: data)?.cgImage)
            let crop = try XCTUnwrap(image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: 340)))
            return try XCTUnwrap(NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:]))
        }
        for dark in [false, true] {
            let primary = try render("feature", .primary, dark: dark)
            let system = try render("system", .system, dark: dark)
            let featureControls = try topControls(primary)
            let updateControls = try topControls(system)
            XCTAssertThrowsError(try ZenSnapshot.compare(featureControls, to: updateControls))
            suite.setMenuIcon(true, for: app)
            XCTAssertTrue(suite.menuIconEnabled(app))
            let changed = try render("system-icon-on", .system, dark: dark)
            XCTAssertEqual(system, changed, "Menu bar visibility belongs to the overview")
            suite.setMenuIcon(false, for: app)
        }
        await suite.checkUpdates(manual: true, only: app)
        XCTAssertEqual(Set(suite.candidates.keys), [app])
        for dark in [false, true] {
            _ = try render("badge", .primary, dark: dark)
            _ = try render("available", .system, dark: dark)
        }
        await suite.downloadUpdates(only: app)
        XCTAssertEqual(suite.ready, [app])
        for dark in [false, true] { _ = try render("restart", .system, dark: dark) }
        await suite.disable(app)
        let stopped = suite.active
        XCTAssertFalse(stopped.contains(app))
        for dark in [false, true] {
            let off = try render("off", .primary, dark: dark)
            let updates = try render("off-system", .system, dark: dark)
            XCTAssertNotEqual(off, updates)
        }
        XCTAssertEqual(suite.active, stopped)
        XCTAssertEqual(suite.destination, .app(app))
        suite.retry(app)
        XCTAssertTrue(suite.active.contains(app))
        XCTAssertEqual(suite.destination, .app(app))
        await suite.shutdown()
    }

    @MainActor func testUpdateFooterPreviews() async throws {
        let (suite, base) = try updateFixture()
        let registered = try registerSettingsIcons()
        defer { for image in registered { image.setName(nil) } }
        suite.setMenuIcon(true, for: .switcher)
        suite.setMenuIcon(true, for: .clipboard)
        var header = [Bool: Data]()
        var navigation = [Bool: Data]()
        var footer = [Bool: Data]()
        for state in ["idle", "available", "partial", "ready"] {
            if state == "available" { await suite.checkUpdates() }
            if state == "partial" {
                let entry = try XCTUnwrap(suite.candidates[.clipboard])
                let file = base.appendingPathComponent(entry.file)
                let original = try Data(contentsOf: file)
                try FileManager.default.removeItem(at: file)
                await suite.downloadUpdates()
                try original.write(to: file)
                XCTAssertEqual(suite.failedDownloads, [.clipboard])
                XCTAssertEqual(suite.ready, [.switcher])
            }
            if state == "ready" { await suite.downloadUpdates() }
            for dark in [false, true] {
                let data = try ZenSnapshot.render(SuiteSettings(suite: suite), dark: dark)
                // Compare the sidebar against the idle render on this OS and appearance.
                let image = try XCTUnwrap(NSBitmapImageRep(data: data)?.cgImage)
                let scale = CGFloat(image.height) / 628
                func sidebar(_ y: CGFloat, _ height: CGFloat, width: CGFloat = 200) throws -> Data {
                    let rect = CGRect(x: 0, y: y * scale, width: width * scale, height: height * scale)
                    let crop = try XCTUnwrap(image.cropping(to: rect))
                    return try XCTUnwrap(NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:]))
                }
                // Status controls can change, but names and locations must stay fixed.
                let title = try sidebar(0, 60)
                let list = try sidebar(60, 400, width: 152)
                let controls = try sidebar(584, 30)
                if state == "idle" {
                    header[dark] = title
                    navigation[dark] = list
                    footer[dark] = controls
                } else {
                    try ZenSnapshot.compare(title, to: XCTUnwrap(header[dark]))
                    try ZenSnapshot.compare(list, to: XCTUnwrap(navigation[dark]))
                    XCTAssertNotEqual(controls, footer[dark], "Expected the update action at the bottom of the sidebar")
                }
                if let path = ProcessInfo.processInfo.environment["ZEN_SNAPSHOT_OUTPUT"] {
                    let root = URL(fileURLWithPath: path)
                    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                    let mode = dark ? "dark" : "light"
                    try data.write(to: root.appendingPathComponent("updates-\(state)-\(mode).png"))
                }
            }
        }
        await suite.shutdown()
    }

    @MainActor func testSnapshots() async throws {
        let suite = try fixture([Probe()], saved: ["myApps": [Utility.switcher.id, Utility.clipboard.id]])
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("References")
        let registered = try registerSettingsIcons()
        defer { for image in registered { image.setName(nil) } }
        let record = ProcessInfo.processInfo.environment["ZEN_RECORD_SNAPSHOTS"] == "1"

        @MainActor func verify<V: View>(_ view: V, _ name: String) throws {
            do {
                try ZenSnapshot.verify(view, name: name, directory: dir, record: record)
            } catch {
                // A light mismatch stops verification before the dark render. Keep
                // both for CI review without updating the reference or masking failure.
                if let path = ProcessInfo.processInfo.environment["ZEN_SNAPSHOT_OUTPUT"], !path.isEmpty {
                    let file = URL(fileURLWithPath: path).appendingPathComponent(name + "-dark.png")
                    try? ZenSnapshot.render(view, dark: true).write(to: file, options: .atomic)
                }
                throw error
            }
        }
        suite.enable(.switcher)
        suite.setMenuIcon(true, for: .switcher)
        try verify(SuiteSettings(suite: suite), "primary")
        suite.destination = .app(.clipboard)
        try verify(SuiteSettings(suite: suite), "app")
        try verify(QuickPanel(suite: suite, open: { _ in }, settings: { _ in }), "panel")
        await suite.shutdown()

        let services = ZenServices(previewLogin: .approvalRequired, trusted: true, updates: .automatic, version: "0.1.5")
        let system = try fixture(Suite.modules(), services: services)
        system.hideSuite = true
        try verify(SuiteSettings(suite: system), "system")
        await system.shutdown()

        let fresh = try fixture(Suite.modules())
        try verify(SuiteSettings(suite: fresh), "fresh")
        try verify(QuickPanel(suite: fresh, open: { _ in }, settings: { _ in }), "empty")
        await fresh.shutdown()
    }
}

private actor UsageSink {
    private(set) var values: [Increment] = []
    func accept(_ value: Increment) -> Delivery {
        values.append(value)
        return .accepted
    }
}

extension SuiteTests {
    @MainActor func testUsageFollowsVerifiedActivePluginsWithoutSetup() async throws {
        let suite = try fixture([Probe(), Probe(), Probe()], systemMajor: 15)
        let center = NotificationCenter()
        let sink = UsageSink()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNil(Usage.live(for: suite))
        let usage = Usage(file: file, center: center) { await sink.accept($0) }
        suite.usage = usage
        usage.observe(suite)
        func signal(_ name: String) {
            let message: NSMutableDictionary = ["tool": name, "completed": true]
            center.post(name: Usage.signal, object: message)
        }
        suite.start()
        signal("SwitchZen")
        suite.add(.switcher)
        suite.add(.clipboard)
        XCTAssertEqual(suite.active, [.switcher, .clipboard])
        let probe: NSMutableDictionary = ["tool": "SwitchZen"]
        center.post(name: Usage.signal, object: probe)
        XCTAssertTrue(probe["enabled"] as? Bool == true)
        await usage.flush()
        let setupValues = await sink.values
        XCTAssertEqual(setupValues.map(\.metric), ["manual_attempt", "manual_attempt"])
        signal("Unknown")
        signal("BarZen")
        signal("SwitchZen")
        signal("SwitchZen")
        signal("ClipboardZen")
        await usage.flush()
        let values = await sink.values
        XCTAssertEqual(values.filter { $0.metric == "tool_active" }.compactMap(\.dimension),
                       ["SwitchZen", "ClipboardZen"])
        for metric in ["active", "first_action", "multi_d0_6"] {
            XCTAssertEqual(values.filter { $0.metric == metric }.count, 1, metric)
        }
        XCTAssertTrue(values.allSatisfy { !["onboarding_started", "tool_enabled", "setup_action", "fast_action"].contains($0.metric) })
        await suite.shutdown()
        signal("SwitchZen")
        await usage.flush()
        let afterStop = await sink.values
        XCTAssertEqual(afterStop.count, values.count)
    }

    @MainActor func testUsageExcludesStartupRestoreAndExistingProfiles() async throws {
        let suite = try fixture([Probe()], saved: ["myApps": [Utility.switcher.id], Utility.switcher.id: true])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let sink = UsageSink()
        let usage = Usage(file: file) { await sink.accept($0) }
        suite.usage = usage
        suite.start()
        XCTAssertTrue(suite.active.contains(.switcher))
        await usage.flush()
        let initial = await sink.values
        XCTAssertTrue(initial.isEmpty)
        await suite.disable(.switcher)
        suite.retry(.switcher)
        await usage.flush()
        let manual = await sink.values
        XCTAssertEqual(manual.map(\.metric), ["manual_attempt"])
        await suite.shutdown()
    }
}
