import Foundation

// rawValue is the shipped identity used by preferences, leases and API 1 signatures.
private let rebrands = [
    "AltTabZen": (title: "SwitchZen", repo: "switch-zen", previous: "alt-tab-zen"),
    "CmdVZen": (title: "ClipboardZen", repo: "clipboard-zen", previous: "cmd-v-zen")
]

struct Utility: Hashable, Identifiable {
    let rawValue: String
    var displayName: String { rebrands[rawValue]?.title ?? rawValue }
    let repo: String
    let summary: String
    let action: String
    let symbol: String
    let minimumOS: Int
    var id: String { "com.thezensuite." + rawValue }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static let switcher = Utility(rawValue: "AltTabZen", repo: "switch-zen",
        summary: "Switch between apps and find specific windows.", action: "Search apps and windows",
        symbol: "macwindow.on.rectangle", minimumOS: 14)
    static let bar = Utility(rawValue: "BarZen", repo: "bar-zen",
        summary: "Choose which menu bar icons stay in sight.", action: "Open hidden menu items",
        symbol: "menubar.rectangle", minimumOS: 15)
    static let clipboard = Utility(rawValue: "CmdVZen", repo: "clipboard-zen",
        summary: "Search and pin copies. Recording starts off.", action: "Open clipboard history",
        symbol: "doc.on.doc", minimumOS: 14)
    static let allCases: [Utility] = [.switcher, .bar, .clipboard]
}

struct PluginRegistry: Codable {
    struct Entry: Codable {
        let id, name, summary, action, symbol, version, sha256, architecture, downloadURL, icon: String
        let minimumOS, api: Int
        let permissions: [String]

        var app: Utility {
            Utility(rawValue: name, repo: rebrands[name]?.repo ?? id, summary: summary, action: action, symbol: symbol, minimumOS: minimumOS)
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
                let matchesRepo = known.repo == id || rebrands[known.rawValue]?.previous == id
                let reserved = [known.rawValue, known.displayName].contains { $0.lowercased() == name.lowercased() }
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
            $0.api == 1 && $0.architecture == "arm64" && Set($0.permissions).isSubset(of: ["accessibility", "clipboard"])
        }
        for entry in compatible {
            try entry.validate()
            guard names.insert(entry.name.lowercased()).inserted, repos.insert(entry.app.repo).inserted else {
                throw PluginError.invalid
            }
        }
        guard !compatible.isEmpty else { throw PluginError.missing }
        return Self(schema: 1, plugins: compatible)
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
