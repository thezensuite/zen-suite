import AppKit
import ZenModule
import ZenSystem

extension SuiteApp {
    // Use the packaged loader and code requirements, with an isolated install
    // directory. Never start real sessions, take shortcuts or read the clipboard.
    static func checkPlugins(_ location: String?) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try PluginSource.bundled()
        var source = original
        if let location {
            let base: URL
            if location.hasPrefix("http://127.0.0.1:"), let url = URL(string: location), url.host == "127.0.0.1" {
                base = url
            } else {
                base = URL(fileURLWithPath: location, isDirectory: true)
            }
            source = PluginSource(base: base, team: original.team, localHash: original.localHash)
        }
        let store = PluginStore(source: source, root: root)
        let catalog = try await source.catalog()
        let host = try ZenModuleHost(modules: Suite.modules(), services:
            ZenServices(previewLogin: .off, trusted: false, updates: .unavailable), namespace: UUID().uuidString)
        for app in Utility.allCases {
            let entry = try catalog.release(for: app)
            let data = try await source.download(entry, for: app)
            try store.install(data, release: entry, for: app)
            guard let slot = host.modules.first(where: { $0.id == app.id }) as? PluginSlot else {
                throw PluginError.missing
            }
            try store.load(app, into: slot)
            guard slot.loaded?.id == app.id, slot.version == entry.version,
                  store.receipt(app).current == entry, slot.checkView() else { throw PluginError.incompatible }
            print("\(app.rawValue) \(entry.version) installed, loaded, settings verified")
        }
        for app in Utility.allCases {
            try store.remove(app)
            guard store.receipt(app).current == nil else { throw PluginError.invalid }
        }
    }
}
