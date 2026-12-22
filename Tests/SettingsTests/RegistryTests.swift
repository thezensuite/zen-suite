import XCTest
import ZenModule
import ZenSystem
@testable import ZenSuiteModule

final class RegistryTests: XCTestCase {
    private func item(_ name: String = "SampleZen", _ repo: String = "sample-zen", version: String = "1.0.0") -> [String: Any] {
        ["id":repo, "name":name, "summary":"Sample feature", "action":"Show", "symbol":"moon",
         "version":version, "sha256":String(repeating:"a",count:64), "architecture":"arm64", "architectures":["arm64","x86_64"],
         "downloadURL":"https://github.com/thezensuite/\(repo)/releases/download/v\(version)/\(name)-\(version)-plugin-v1-arm64.dylib",
         "icon":"https://thezensuite.com/assets/\(repo)-icon.png", "minimumOS":name == "BarZen" ? 15 : 14,
         "api":1, "permissions":["accessibility"]]
    }

    private func registry(_ list: [[String:Any]]) throws -> PluginRegistry {
        try PluginRegistry.parse(JSONSerialization.data(withJSONObject:["schema":1,"plugins":list]))
    }

    func testLegacyCatalogIsUsableOnlyOnAppleSilicon() throws {
        var legacy = item()
        legacy["architectures"] = nil
        #if arch(arm64)
        XCTAssertEqual(try registry([legacy]).plugins.count, 1)
        #else
        XCTAssertThrowsError(try registry([legacy]))
        #endif
        legacy["architectures"] = ["arm64", "x86_64", "arm64"]
        XCTAssertThrowsError(try registry([legacy]))
        legacy["architectures"] = ["i386"]
        XCTAssertThrowsError(try registry([legacy]))
    }

    @MainActor func testWelcomeUsesSettingsOrderAndIgnoresMidTourReordering() async throws {
        let namespace = "test.zen.order." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: namespace))
        defer { defaults.removePersistentDomain(forName: namespace) }
        let services = ZenServices(previewLogin: .off, trusted: false, updates: .unavailable)
        let host = try ZenModuleHost(modules: Suite.modules(), services: services, namespace: namespace)
        let suite = Suite(host: host, defaults: defaults, systemMajor: 15)
        let model = Onboarding(suite: suite)
        let order: [SetupApp] = [.layout, .shelf, .switcher, .clipboard, .bar]
        let entries = order.map { item($0.rawValue, $0.repo) }
        try suite.apply(registry([item()] + entries))
        model.begin()
        XCTAssertEqual(model.steps, order)
        XCTAssertEqual(model.page, .app(.layout))
        model.choose(true)
        try suite.apply(registry(Array(entries.reversed())))
        for app in order.dropFirst() {
            XCTAssertEqual(model.page, .app(app))
            model.choose(true)
        }
        XCTAssertEqual(model.ordered, order)
        XCTAssertEqual(model.accessApps, [.layout, .switcher, .bar])
        model.back()
        XCTAssertEqual(model.page, .app(.bar))
        let next = Onboarding(suite: suite)
        next.begin()
        XCTAssertEqual(next.steps, Array(order.reversed()))
    }

    @MainActor func testShelfIsDiscoverableWithoutAutomaticInstallation() throws {
        var item = item("ShelfZen", "shelf-zen", version: "0.1.0")
        item["permissions"] = [String]()
        item["symbol"] = "tray.full.fill"
        let catalog = try registry([item])
        let shelf = try XCTUnwrap(catalog.plugins.first)
        XCTAssertEqual(shelf.release.identifier, "com.thezensuite.ZenSuite.plugin.ShelfZen.api1.v0.1.0")
        XCTAssertEqual(shelf.app.id, "com.thezensuite.ShelfZen")
        XCTAssertTrue(shelf.permissions.isEmpty)
        let namespace = "test.zen.shelf." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: namespace))
        defer { prefs.removePersistentDomain(forName: namespace) }
        let services = ZenServices(previewLogin: .off, trusted: false, updates: .unavailable)
        let host = try ZenModuleHost(modules: Suite.modules(), services: services, namespace: namespace)
        let suite = Suite(host: host, defaults: prefs, systemMajor: 14)
        XCTAssertFalse(suite.available.contains(shelf.app))
        try suite.apply(catalog)
        try suite.apply(catalog)
        XCTAssertEqual(suite.available.filter { $0 == shelf.app }.count, 1)
        XCTAssertNil(suite.requirement(for: shelf.app))
        XCTAssertFalse(suite.added.contains(shelf.app))
        XCTAssertFalse(suite.active.contains(shelf.app))
    }

    func testSwitchZenUsesOneSignedIdentity() throws {
        let entry = try XCTUnwrap(registry([item("SwitchZen", "switch-zen")]).entry(.switcher))
        XCTAssertEqual(entry.app.id, "com.thezensuite.SwitchZen")
        XCTAssertEqual(entry.release.asset, "SwitchZen-1.0.0-plugin-v1-arm64.dylib")
        XCTAssertTrue(entry.release.identifier.contains(".plugin.SwitchZen."))
        XCTAssertThrowsError(try registry([item("OtherZen", "switch-zen")]))
    }

    @MainActor func testRetiredCatalogDoesNotRegisterDuplicatePluginsAfterRefreshOrReload() throws {
        let old = [item("AltTabZen", "alt-tab-zen"), item("CmdVZen", "cmd-v-zen")]
        let current = Utility.allCases.map { item($0.rawValue, $0.repo) } + [item("LayoutZen", "layout-zen")]
        let both = try registry(old + current)
        XCTAssertEqual(both.plugins.map(\.name), ["SwitchZen", "BarZen", "ClipboardZen", "LayoutZen"])
        let namespace = "test.zen.registry." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: namespace))
        defer { prefs.removePersistentDomain(forName: namespace) }
        let source = PluginSource(base: URL(string: "https://github.com/thezensuite/")!, team: "TESTTEST01", localHash: nil)
        let store = PluginStore(source: source, root: FileManager.default.temporaryDirectory.appendingPathComponent(namespace))
        func reopen() throws -> Suite {
            let services = ZenServices(previewLogin: .off, trusted: false, updates: .unavailable)
            let host = try ZenModuleHost(modules: Suite.modules(), services: services, namespace: namespace)
            return Suite(host: host, defaults: prefs, store: store, systemMajor: 27)
        }
        let historical = old + [item("BarZen", "bar-zen")]
        let cached = try JSONSerialization.data(withJSONObject: ["schema": 1, "plugins": historical])
        for data in [cached, Data("invalid".utf8), nil] {
            prefs.removePersistentDomain(forName: namespace)
            prefs.set(data, forKey: "registryV1")
            prefs.set(["com.thezensuite.AltTabZen", "com.thezensuite.CmdVZen"], forKey: "myApps")
            prefs.set(["com.thezensuite.AltTabZen"], forKey: "menuItems")
            let suite = try reopen()
            XCTAssertEqual(suite.added, [.switcher, .clipboard])
            XCTAssertEqual(suite.shortcuts, [.switcher])
            XCTAssertFalse(suite.available.contains(where: \.retired))
            suite.retry(.bar)
            XCTAssertTrue(suite.busy.isEmpty)
            try suite.apply(both)
            let again = try reopen()
            XCTAssertEqual(again.available.map(\.rawValue), current.compactMap { $0["name"] as? String })
            XCTAssertEqual(again.myApps, [.switcher, .clipboard])
            XCTAssertEqual(again.shortcuts, [.switcher])
            XCTAssertEqual(again.requirement(for: .bar), "macOS 15 or 26")
            XCTAssertTrue(again.active.isEmpty)
        }
    }

    func testClipboardZenUsesOneSignedIdentity() throws {
        let record = item("ClipboardZen", "clipboard-zen")
        let entry = try XCTUnwrap(registry([record]).entry(.clipboard))
        XCTAssertEqual(entry.app.id, "com.thezensuite.ClipboardZen")
        XCTAssertEqual(entry.app.displayName, "ClipboardZen")
        XCTAssertEqual(entry.release.asset, "ClipboardZen-1.0.0-plugin-v1-arm64.dylib")
        XCTAssertTrue(entry.release.identifier.contains(".plugin.ClipboardZen."))
        XCTAssertThrowsError(try registry([item("ClipboardZen", "other-zen")]))
        XCTAssertThrowsError(try registry([item("OtherZen", "clipboard-zen")]))
        XCTAssertThrowsError(try registry([item("ClipBoardZen", "other-zen")]))
    }

    func testRejectRedirectsAliasesAndUnsupportedCapabilities() throws {
        for (key, value) in ["id":"../x", "name":"../AppZen", "downloadURL":"https://example.com",
                             "icon":"file:///secret", "sha256":"0", "architecture":"i386"] {
            var invalid = item()
            invalid[key] = value
            XCTAssertThrowsError(try registry([invalid]))
        }
        XCTAssertThrowsError(try registry([item("SwitchZen","other-zen")]))
        XCTAssertThrowsError(try registry([item(),item()]))
        var incompatible = item()
        incompatible["api"] = 2
        var permission = item()
        permission["permissions"] = ["camera"]
        XCTAssertEqual(try registry([incompatible,permission,item("BarZen","bar-zen")]).plugins.map(\.name), ["BarZen"])
    }

    @MainActor func testDiscoveryOutsideBuiltInListAndOfflineRestore() async throws {
        let namespace = "test.zen.registry." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: namespace))
        defer { prefs.removePersistentDomain(forName: namespace) }
        let source = PluginSource(base: URL(string:"https://github.com/thezensuite/")!, team:"TESTTEST01", localHash:nil)
        let store = PluginStore(source:source, root:FileManager.default.temporaryDirectory.appendingPathComponent(namespace))
        func fixture() throws -> Suite {
            let services = ZenServices(previewLogin: .off, trusted:false, updates:.unavailable)
            return try Suite(host:ZenModuleHost(modules:Suite.modules(), services:services, namespace:namespace),
                             defaults:prefs, store:store)
        }
        let suite = try fixture()
        let original = Utility.allCases.map { item($0.rawValue,$0.repo) }
        try suite.apply(registry(original + [item()]))
        XCTAssertEqual(suite.available.count,4)
        let sample = try XCTUnwrap(suite.available.last)
        XCTAssertEqual(sample.rawValue,"SampleZen")
        XCTAssertEqual(suite.owner(sample).modules.map(\.id),[sample.id])
        XCTAssertTrue(suite.owner(sample).services === suite.host.services)
        XCTAssertTrue(suite.active.isEmpty)
        XCTAssertTrue(suite.added.isEmpty)
        try suite.apply(registry(original + [item(version:"1.1.0")]))
        XCTAssertThrowsError(try suite.apply(registry(original + [item()])))
        prefs.set([sample.id], forKey:"myApps")
        let offline = try fixture()
        XCTAssertEqual(offline.myApps,[sample])
        try offline.apply(registry(original))
        XCTAssertEqual(offline.myApps,[sample])
        XCTAssertTrue(offline.active.isEmpty)
        await offline.shutdown()
        await suite.shutdown()
    }
}
