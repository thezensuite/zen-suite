import XCTest
@testable import ZenSuiteModule

final class PluginTests: XCTestCase {
    let payload = Data("example".utf8)
    private func entry(_ version: String, api: Int = 1) -> PluginRelease {
        PluginRelease(name: "SwitchZen", version: version, sha256: pluginHash(payload), api: api)
    }

    func testNamesAndVersions() throws {
        let current = entry("1.9.12")
        XCTAssertTrue(entry("1.10.0").newer(than: current))
        XCTAssertFalse(current.newer(than: current))
        XCTAssertThrowsError(try current.check(.bar))
        XCTAssertThrowsError(try entry("1.0.0", api: 2).check(.switcher))
        for version in ["1.00.0", "-1.0.0", "1.2", "1.2.3/../", "1.2.3+", "1.2.1000000"] {
            XCTAssertThrowsError(try entry(version).check(.switcher))
        }
        XCTAssertThrowsError(try PluginCatalog(plugins: [current, current]).release(for: .switcher))
    }

    @MainActor func testStageAndProtectInstalledVersion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func store(_ release: PluginRelease) throws -> PluginStore {
            let catalog = try JSONEncoder().encode(PluginCatalog(plugins: [release]))
            try catalog.write(to: root.appendingPathComponent("catalog.json"))
            let source = PluginSource(base: root, team: nil, localHash: pluginHash(catalog))
            return PluginStore(source: source, root: root)
        }
        let version = entry("1.9.0")
        let first = try store(version)
        XCTAssertThrowsError(try first.install(Data(), release: version, for: .switcher))
        XCTAssertNil(first.receipt(.switcher).pending)
        try first.install(payload, release: version, for: .switcher)
        XCTAssertEqual(first.receipt(.switcher).pending, version)
        let state = root.appendingPathComponent("SwitchZen/state.json")
        try JSONEncoder().encode(PluginReceipt(current: version)).write(to: state)
        let older = entry("1.8.0")
        XCTAssertThrowsError(try store(older).install(payload, release: older, for: .switcher))
        let newer = entry("2.0.0")
        let second = try store(newer)
        try second.install(payload, release: newer, for: .switcher)
        XCTAssertEqual(second.receipt(.switcher).current, version)
        XCTAssertEqual(second.receipt(.switcher).pending, newer)
        XCTAssertThrowsError(try second.install(payload, release: newer, for: .bar))
        try second.remove(.switcher)
        XCTAssertNil(second.receipt(.switcher).current)
        XCTAssertFalse(FileManager.default.fileExists(atPath: state.path))
    }

    @MainActor func testProductionRejectsUnsignedCodeEvenWithMatchingHash() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = PluginSource(base: root, team: "AAAAAAAAAA", localHash: nil)
        let store = PluginStore(source: source, root: root)
        XCTAssertThrowsError(try store.install(payload, release: entry("1.0.0"), for: .switcher))
        XCTAssertNil(store.receipt(.switcher).pending)
    }
}

extension PluginTests {
    func testNewestCompatiblePublishedAssetWhileStandaloneAdvances() throws {
        func row(_ version: String, stable: Bool = true, ready: Bool = true) -> [String: Any] {
            ["tag_name": "v" + version, "draft": false, "prerelease": !stable, "assets": [
                ["name": entry(version).asset, "state": ready ? "uploaded" : "new",
                 "digest": "sha256:" + pluginHash(payload)]
            ]]
        }
        let rows = [row("1.2.3", ready: false), row("1.2.2"), row("2.0.0", stable: false), row("1.2.1")]
        let data = try JSONSerialization.data(withJSONObject: rows)
        XCTAssertEqual(try PluginSource.select(data, for: .switcher), entry("1.2.2"))
        XCTAssertThrowsError(try PluginSource.select(data, for: .bar))
        XCTAssertThrowsError(try PluginSource.select(Data("[]".utf8), for: .clipboard))
    }
}
