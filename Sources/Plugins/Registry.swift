import Foundation

struct Utility: Hashable, Identifiable {
    let rawValue: String
    var displayName: String { rawValue }
    let repo: String
    let summary: String
    let action: String
    let symbol: String
    let minimumOS: Int
    var id: String { "com.thezensuite." + rawValue }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static let switcher = Utility(rawValue: "SwitchZen", repo: "switch-zen",
        summary: "Switch between apps and find specific windows.", action: "Search apps and windows",
        symbol: "macwindow.on.rectangle", minimumOS: 14)
    static let bar = Utility(rawValue: "BarZen", repo: "bar-zen",
        summary: "Choose which menu bar icons stay in sight.", action: "Open hidden menu items",
        symbol: "menubar.rectangle", minimumOS: 15)
    static let clipboard = Utility(rawValue: "ClipboardZen", repo: "clipboard-zen",
        summary: "Search and pin copies. Recording starts off.", action: "Open clipboard history",
        symbol: "doc.on.doc", minimumOS: 14)
    static let allCases: [Utility] = [.switcher, .bar, .clipboard]

    // Map the host's choices only. An old plugin, its receipt and its data
    // must never be interpreted as belonging to a different signed identity.
    static let replacements: [String: Utility] = [
        "com.thezensuite.AltTabZen": .switcher,
        "com.thezensuite.CmdVZen": .clipboard
    ]

    var retired: Bool {
        Self.replacements.keys.contains { $0.caseInsensitiveCompare(id) == .orderedSame }
            || repo == "alt-tab-zen" || repo == "cmd-v-zen"
    }
}

struct PluginRegistry: Codable {
    struct Entry: Codable {
        let id, name, summary, action, symbol, version, sha256, architecture, downloadURL, icon: String
        // API 1 keeps the arm64 asset URL for installed hosts.
        let architectures: [String]?
        var supportsHost: Bool {
            guard architecture == "arm64" else { return false }
            if let architectures { return Set(architectures) == ["arm64", "x86_64"] }
            #if arch(arm64)
            return true
            #else
            return false
            #endif
        }
        let minimumOS, api: Int
        let permissions: [String]

        var app: Utility {
            Utility(rawValue: name, repo: id, summary: summary, action: action, symbol: symbol, minimumOS: minimumOS)
        }
        var release: PluginRelease { PluginRelease(name: name, version: version, sha256: sha256, api: api) }

        func validate() throws {
            func matches(_ input: String, _ pattern: String) -> Bool {
                input.range(of: pattern, options: .regularExpression).map { $0 == input.startIndex..<input.endIndex } ?? false
            }
            guard matches(name, "^[A-Z][a-zA-Z0-9]{1,47}Zen$"),
                  matches(id, "^[a-z0-9]+(-[a-z0-9]+)*-zen$"), id.utf8.count <= 70,
                  matches(symbol, "^[a-z0-9.]{1,64}$"),
                  (14...99).contains(minimumOS),
                  [summary, action].allSatisfy({ !$0.isEmpty && $0.count <= 160 && $0.rangeOfCharacter(from: .controlCharacters) == nil }),
                  icon == "https://thezensuite.com/assets/\(id)-icon.png",
                  downloadURL == "https://github.com/thezensuite/\(id)/releases/download/v\(version)/\(release.asset)",
                  name != "ZenSuite" else { throw PluginError.invalid }
            for known in Utility.allCases {
                let matchesRepo = known.repo == id
                let reserved = known.rawValue.lowercased() == name.lowercased()
                if matchesRepo || reserved {
                    guard known.rawValue == name, matchesRepo, minimumOS >= known.minimumOS else { throw PluginError.invalid }
                }
            }
            try release.check(app)
        }
    }

    let schema: Int
    let plugins: [Entry]

    static func parse(_ data: Data) throws -> Self {
        guard data.count <= 256 * 1024 else { throw PluginError.invalid }
        let doc = try JSONDecoder().decode(Self.self, from: data)
        guard doc.schema == 1, doc.plugins.count <= 128 else { throw PluginError.incompatible }
        var names = Set<String>(), repos = Set<String>()
        let compatible = doc.plugins.filter {
            $0.api == 1 && $0.supportsHost && Set($0.permissions).isSubset(of: ["accessibility", "clipboard"])
        }
        for entry in compatible {
            try entry.validate()
            guard names.insert(entry.name.lowercased()).inserted, repos.insert(entry.app.repo).inserted else {
                throw PluginError.invalid
            }
        }
        // This also applies to cached catalogs saved before the renames.
        let current = compatible.filter { !$0.app.retired }
        guard !current.isEmpty else { throw PluginError.missing }
        return Self(schema: 1, plugins: current)
    }

    func entry(_ utility: Utility) -> Entry? { plugins.first { $0.app == utility && $0.app.repo == utility.repo } }
}

extension PluginSource {
    var usesRegistry: Bool { base.host == "github.com" && localHash == nil }
    func registry() async throws -> PluginRegistry {
        guard usesRegistry else { throw PluginError.invalid }
        let data = try await fetch(URL(string: "https://thezensuite.com/api/plugins?names=2")!, limit: 256 * 1024)
        return try PluginRegistry.parse(data)
    }
}
