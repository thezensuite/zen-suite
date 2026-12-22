import CryptoKit
import Foundation
import Security
import ZenModule

enum PluginError: LocalizedError {
    case incompatible, invalid, missing, failed, restart, older, unsupported(Int)

    var errorDescription: String? {
        switch self {
        case .incompatible: return "This version requires a newer Zen Suite."
        case .invalid: return "The app failed verification. Try downloading it again."
        case .missing: return "Download this app to use it."
        case .failed: return "Couldn’t download the app. Check your connection and retry."
        case .restart: return "Restart Zen Suite to use this version."
        case .older: return "An older version was rejected."
        case .unsupported(let os): return "This app requires macOS \(os) or later."
        }
    }
}

struct PluginRelease: Codable, Equatable {
    let name: String
    let version: String
    let sha256: String
    let api: Int

    var file: String { "\(name)-\(version)-\(sha256.prefix(16)).dylib" }
    var asset: String { "\(name)-\(version)-plugin-v1-arm64.dylib" }
    var identifier: String { "com.thezensuite.ZenSuite.plugin.\(name).api\(api).v\(version)" }
    var components: [Int] { version.split(separator: ".").compactMap { Int($0) } }

    func check(_ utility: Utility) throws {
        guard api == 1 else { throw PluginError.incompatible }
        guard name == utility.rawValue, components.count == 3,
              components.allSatisfy({ (0...999999).contains($0) }),
              components.map(String.init).joined(separator: ".") == version,
              sha256.utf8.count == 64, sha256.allSatisfy({ "0123456789abcdef".contains($0) }) else {
            throw PluginError.invalid
        }
    }

    func newer(than other: Self) -> Bool { other.components.lexicographicallyPrecedes(components) }
}

struct PluginCatalog: Codable {
    let plugins: [PluginRelease]

    func release(for utility: Utility) throws -> PluginRelease {
        let matches = plugins.filter { $0.name == utility.rawValue }
        guard matches.count == 1, let release = matches.first else { throw PluginError.missing }
        try release.check(utility)
        return release
    }
}

func pluginHash(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

// Only the pinned local developer catalog may supply ad hoc code. Production
// requires a Developer ID signature binding the module, API and version.
struct PluginSource {
    let base: URL
    let team: String?
    let localHash: String?

    static func bundled() throws -> Self {
        let info = Bundle.main.infoDictionary ?? [:]
        if let hash = info["ZenPreviewCatalog"] as? String {
            return Self(base: Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("PluginFeed"),
                        team: nil, localHash: hash)
        }
        guard let team = info["ZenPluginTeam"] as? String,
              team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil else { throw PluginError.invalid }
        return Self(base: URL(string: "https://github.com/thezensuite/")!,
                    team: team, localHash: nil)
    }

    func fetch(_ url: URL, limit: Int) async throws -> Data {
        if base.isFileURL {
            let bytes = try Data(contentsOf: url)
            guard bytes.count <= limit else { throw PluginError.invalid }
            return bytes
        }
        guard base.scheme == "https" || base.host == "127.0.0.1" else { throw PluginError.invalid }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 90
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= limit,
              response.url?.scheme == base.scheme else { throw PluginError.failed }
        var bytes = Data()
        for try await byte in stream {
            guard bytes.count < limit else { throw PluginError.invalid }
            bytes.append(byte)
        }
        return bytes
    }

    func catalog() async throws -> PluginCatalog {
        let data = try await fetch(base.appendingPathComponent("catalog.json"), limit: 64 * 1024)
        if let localHash, pluginHash(data) != localHash { throw PluginError.invalid }
        return try JSONDecoder().decode(PluginCatalog.self, from: data)
    }

    // A new standalone version may still be waiting for its plugin. Select
    // the newest compatible, fully uploaded asset without trusting arbitrary URLs.
    static func select(_ data: Data, for utility: Utility) throws -> PluginRelease {
        struct Asset: Decodable {
            let name: String
            let state: String
            let digest: String?
        }
        struct Release: Decodable {
            let draft: Bool
            let prerelease: Bool
            let tag_name: String
            let assets: [Asset]
        }
        let items = try JSONDecoder().decode([Release].self, from: data)
        var best: PluginRelease?
        for item in items where !item.draft && !item.prerelease && item.tag_name.hasPrefix("v") {
            let version = String(item.tag_name.dropFirst())
            for asset in item.assets where asset.state == "uploaded" {
                guard let digest = asset.digest, digest.hasPrefix("sha256:") else { continue }
                let candidate = PluginRelease(name: utility.rawValue, version: version,
                                              sha256: String(digest.dropFirst(7)), api: 1)
                guard candidate.asset == asset.name else { continue }
                try candidate.check(utility)
                if best.map({ candidate.newer(than: $0) }) ?? true { best = candidate }
            }
        }
        guard let best else { throw PluginError.missing }
        return best
    }

    func latest(for utility: Utility) async throws -> PluginRelease {
        if localHash != nil || base.host != "github.com" {
            return try await catalog().release(for: utility)
        }
        #if arch(x86_64)
        // An API 1 filename alone cannot distinguish an old thin release.
        guard let entry = try await registry().entry(utility) else { throw PluginError.incompatible }
        return entry.release
        #else
        let url = URL(string: "https://api.github.com/repos/thezensuite/\(utility.repo)/releases?per_page=15")!
        return try Self.select(await fetch(url, limit: 1024 * 1024), for: utility)
        #endif
    }

    func download(_ release: PluginRelease, for utility: Utility) async throws -> Data {
        try release.check(utility)
        let path = base.host == "github.com"
            ? "\(utility.repo)/releases/download/v\(release.version)/\(release.asset)" : release.file
        return try await fetch(base.appendingPathComponent(path), limit: 24 * 1024 * 1024)
    }

    func validate(_ url: URL, _ release: PluginRelease, for utility: Utility) throws {
        try release.check(utility)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false,
              (values.fileSize ?? 0) <= 24 * 1024 * 1024,
              pluginHash(try Data(contentsOf: url)) == release.sha256 else { throw PluginError.invalid }
        if let localHash {
            let catalog = Bundle.main.url(forResource: "PreviewCatalog", withExtension: "json")
                ?? base.appendingPathComponent("catalog.json")
            let data = try Data(contentsOf: catalog)
            guard pluginHash(data) == localHash,
                  try JSONDecoder().decode(PluginCatalog.self, from: data).release(for: utility) == release else {
                throw PluginError.invalid
            }
            return
        }
        guard let team else { throw PluginError.invalid }
        let rule = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and identifier \"\(release.identifier)\""
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: 0)
        guard SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, flags, &requirement) == errSecSuccess,
              let requirement, SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else {
            throw PluginError.invalid
        }
    }
}

struct PluginReceipt: Codable {
    var current: PluginRelease?
    var pending: PluginRelease?
}

// One writer on the main actor. A downloaded binary is never overwritten while
// mapped. Commit the receipt only after validation, and retain the last working build.
@MainActor
final class PluginStore {
    let source: PluginSource
    let root: URL
    private let files = FileManager.default

    init(source: PluginSource, root: URL) {
        self.source = source
        self.root = root
    }

    static func live() throws -> PluginStore {
        let source = try PluginSource.bundled()
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
            .appendingPathComponent("com.thezensuite.ZenSuite")
            .appendingPathComponent(source.localHash == nil ? "Plugins-v1" : "Preview-\(source.localHash!)")
        return PluginStore(source: source, root: root)
    }

    private func directory(_ app: Utility) -> URL { root.appendingPathComponent(app.rawValue) }
    private func path(_ app: Utility) -> URL { directory(app).appendingPathComponent("state.json") }

    func receipt(_ app: Utility) -> PluginReceipt {
        guard let data = try? Data(contentsOf: path(app)),
              let receipt = try? JSONDecoder().decode(PluginReceipt.self, from: data) else { return PluginReceipt() }
        do {
            try receipt.current?.check(app)
            try receipt.pending?.check(app)
            return receipt
        } catch { return PluginReceipt() }
    }

    func install(_ data: Data, release: PluginRelease, for app: Utility) throws {
        try release.check(app)
        let dir = directory(app)
        try files.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staging = dir.appendingPathComponent(UUID().uuidString)
        try data.write(to: staging, options: .withoutOverwriting)
        defer { try? files.removeItem(at: staging) }
        try source.validate(staging, release, for: app)
        var state = receipt(app)
        if let prior = state.pending ?? state.current {
            guard release.newer(than: prior) || release == prior else { throw PluginError.older }
        }
        let destination = dir.appendingPathComponent(release.file)
        guard rename(staging.path, destination.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        if release != state.current { state.pending = release }
        try JSONEncoder().encode(state).write(to: path(app), options: .atomic)
    }

    func remove(_ app: Utility) throws {
        let dir = directory(app)
        if files.fileExists(atPath: dir.path) { try files.removeItem(at: dir) }
    }

    func load(_ app: Utility, into slot: PluginSlot) throws {
        var state = receipt(app)
        if slot.loaded != nil {
            if state.current?.version == slot.version { return }
            guard state.pending?.version == slot.version else { throw PluginError.restart }
            state.current = state.pending
            state.pending = nil
            try JSONEncoder().encode(state).write(to: path(app), options: .atomic)
            return
        }
        guard let next = state.pending ?? state.current else { throw PluginError.missing }
        let url = directory(app).appendingPathComponent(next.file)
        if state.pending != nil {
            // A crash while opening a candidate leaves the previous receipt active.
            state.pending = nil
            try JSONEncoder().encode(state).write(to: path(app), options: .atomic)
        }
        do {
            try source.validate(url, next, for: app)
            try slot.open(url, version: next.version)
        } catch {
            if state.current != nil && state.current != next && slot.loaded == nil {
                return try load(app, into: slot)
            }
            throw error
        }
        state.current = next
        try JSONEncoder().encode(state).write(to: path(app), options: .atomic)
        for old in try files.contentsOfDirectory(at: directory(app), includingPropertiesForKeys: nil)
            where old.pathExtension == "dylib" && old.lastPathComponent != next.file {
            try? files.removeItem(at: old)
        }
    }
}

@MainActor
final class PluginSlot: ZenModule {
    let utility: Utility
    var id: String { utility.id }
    var name: String { utility.displayName }
    var legacyIDs: [String] { loaded?.legacyIDs ?? [] }
    private(set) var loaded: (any ZenModule)?
    private(set) var version: String?
    private var mapped: UnsafeMutableRawPointer?

    var prepareSession: ((UserDefaults) -> Void)?

    init(_ utility: Utility) { self.utility = utility }

    func open(_ url: URL, version: String) throws {
        guard mapped == nil else { throw PluginError.restart }
        guard let handle = dlopen(url.path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST) else { throw PluginError.incompatible }
        mapped = handle
        guard let symbol = dlsym(handle, "zen_module_v1") else { throw PluginError.incompatible }
        let factory = unsafeBitCast(symbol, to: (@convention(c) () -> UnsafeMutableRawPointer).self)
        guard let descriptor = Unmanaged<AnyObject>.fromOpaque(factory()).takeRetainedValue() as? any ZenModule,
              descriptor.id == id else { throw PluginError.invalid }
        loaded = descriptor
        self.version = version
    }

    func checkView() -> Bool {
        guard let mapped, let symbol = dlsym(mapped, "zen_preview_v1") else { return false }
        return unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)() == 1
    }

    func makeSession(in context: ZenModuleContext) -> any ZenSession {
        // Suite.enable loads and verifies the descriptor before entering ZenModuleHost.
        guard let loaded else { preconditionFailure("No verified plugin") }
        prepareSession?(context.defaults)
        return loaded.makeSession(in: context)
    }
}
