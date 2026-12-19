import XCTest
import ZenModule
import ZenSystem
@testable import ZenSuiteModule

final class RegistryTests: XCTestCase {
    private func item(_ name: String = "SampleZen", _ repo: String = "sample-zen", version: String = "1.0.0") -> [String: Any] {
        ["id":repo, "name":name, "summary":"Sample feature", "action":"Show", "symbol":"moon",
         "version":version, "sha256":String(repeating:"a",count:64), "architecture":"arm64",
         "downloadURL":"https://github.com/thezensuite/\(repo)/releases/download/v\(version)/\(name)-\(version)-plugin-v1-arm64.dylib",
         "icon":"https://thezensuite.com/assets/\(repo)-icon.png", "minimumOS":name == "BarZen" ? 15 : 14,
         "api":1, "permissions":["accessibility"]]
    }

    private func registry(_ list: [[String:Any]]) throws -> PluginRegistry {
        try PluginRegistry.parse(JSONSerialization.data(withJSONObject:["schema":1,"plugins":list]))
    }

    func testSwitchZenUsesOneSignedIdentity() throws {
        let entry = try XCTUnwrap(registry([item("SwitchZen", "switch-zen")]).entry(.switcher))
        XCTAssertEqual(entry.app.id, "com.thezensuite.SwitchZen")
        XCTAssertEqual(entry.release.asset, "SwitchZen-1.0.0-plugin-v1-arm64.dylib")
        XCTAssertTrue(entry.release.identifier.contains(".plugin.SwitchZen."))
        XCTAssertThrowsError(try registry([item("OtherZen", "switch-zen")]))
    }

    func testClipboardKeepsItsSignedNameAndKnownRepositoryAlias() throws {
        let (utility, title, legacy) = (Utility.clipboard, "ClipboardZen", "cmd-v-zen")
        let prior = item(utility.rawValue, legacy)
        let current = item(utility.rawValue, utility.repo)
        let old = try XCTUnwrap(registry([prior]).entry(utility))
        let new = try XCTUnwrap(registry([current]).entry(utility))
        XCTAssertEqual(old.app.repo, utility.repo)
        XCTAssertEqual(old.app.displayName, title)
        XCTAssertEqual(new.app.id, "com.thezensuite." + utility.rawValue)
        XCTAssertEqual(old.release, new.release)
        XCTAssertTrue(new.release.identifier.contains(".plugin." + utility.rawValue + "."))
        XCTAssertThrowsError(try registry([prior, current]))
        XCTAssertThrowsError(try registry([item(title, "other-zen")]))
        XCTAssertThrowsError(try registry([item("OtherZen", legacy)]))
        XCTAssertThrowsError(try registry([item(title, utility.repo)]))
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
