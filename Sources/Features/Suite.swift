import SwiftUI
import ZenModule
import ZenSystem
import AltTabModule
import BarModule
import ClipboardModule

enum Utility: String, CaseIterable, Identifiable {
    case switcher = "AltTabZen", bar = "BarZen", clipboard = "CmdVZen"
    var id: String { "com.thezensuite." + rawValue }
    var action: String {
        switch self {
        case .switcher: return "Search apps and windows"
        case .bar: return "Open hidden menu items"
        case .clipboard: return "Open clipboard history"
        }
    }
    var summary: String {
        switch self {
        case .switcher: return "Switch between apps and find specific windows."
        case .bar: return "Choose which menu bar icons stay in sight."
        case .clipboard: return "Search and pin copies. Recording starts off."
        }
    }
    var symbol: String {
        switch self {
        case .switcher: return "macwindow.on.rectangle"
        case .bar: return "menubar.rectangle"
        case .clipboard: return "doc.on.doc"
        }
    }
}

enum Destination: Equatable {
    case suite, discover, app(Utility)
}

@MainActor
final class Suite: ObservableObject {
    static func modules() -> [any ZenModule] { [AltTabModule(), BarModule(), ClipboardModule()] }

    let host: ZenModuleHost
    let defaults: UserDefaults
    let moduleID: (Utility) -> String
    @Published private(set) var active = Set<Utility>()
    @Published private(set) var stopping = Set<Utility>()
    @Published private(set) var errors = [Utility: String]()
    @Published var destination: Destination = .suite
    @Published private(set) var added: Set<Utility>
    var myApps: [Utility] { Utility.allCases.filter(added.contains) }
    var canAdd: Bool { added.count < Utility.allCases.count }
    @Published var hideSuite: Bool {
        didSet { defaults.set(hideSuite, forKey: "hideSuite") }
    }
    @Published var shortcuts: Set<Utility> {
        didSet { defaults.set(shortcuts.map(\.id), forKey: "menuItems") }
    }
    private var closing = false
    var refreshIcons: (() -> Void)?

    init(host: ZenModuleHost, defaults: UserDefaults, moduleID: @escaping (Utility) -> String = { $0.id }) {
        self.moduleID = moduleID
        self.host = host
        self.defaults = defaults
        hideSuite = defaults.bool(forKey: "hideSuite")
        let ids = defaults.stringArray(forKey: "menuItems") ?? []
        let restored: Set<Utility>
        if let saved = defaults.stringArray(forKey: "myApps") {
            restored = Set(Utility.allCases.filter { saved.contains($0.id) })
        } else {
            // Earlier builds wrote a Boolean only after a successful first activation.
            // A saved false means previously used and currently switched off.
            restored = Set(Utility.allCases.filter {
                defaults.object(forKey: $0.id) != nil || ids.contains($0.id)
            })
        }
        added = restored
        shortcuts = Set(restored.filter { ids.contains($0.id) && $0 != .bar })
    }

    private func saveApps() {
        defaults.set(myApps.map(\.id), forKey: "myApps")
    }

    func add(_ utility: Utility) {
        guard !closing, added.insert(utility).inserted else { return }
        saveApps()
        enable(utility)
    }

    func remove(_ utility: Utility) async {
        guard !closing, added.contains(utility), !stopping.contains(utility) else { return }
        if active.contains(utility) {
            await disable(utility)
            guard !active.contains(utility) else { return }
        }
        if destination == .app(utility) { destination = .suite }
        errors[utility] = nil
        shortcuts.remove(utility)
        defaults.removeObject(forKey: utility.id)
        added.remove(utility)
        saveApps()
        if added.isEmpty { destination = .discover }
    }

    func start() {
        host.startServices()
        for utility in myApps where defaults.bool(forKey: utility.id) {
            enable(utility)
        }
    }

    func enable(_ utility: Utility) {
        guard !closing, added.contains(utility), !stopping.contains(utility), !active.contains(utility) else { return }
        do {
            try host.enable(moduleID(utility))
            active.insert(utility)
            errors[utility] = nil
            defaults.set(true, forKey: utility.id)
            refreshIcons?()
        } catch ZenModuleError.inUse {
            errors[utility] = "Quit the separate \(utility.rawValue) app, then turn it on here."
        } catch {
            errors[utility] = "Couldn’t start \(utility.rawValue). Try opening Zen Suite again."
        }
    }

    func disable(_ utility: Utility) async {
        guard !closing, active.contains(utility), stopping.insert(utility).inserted else { return }
        defer { stopping.remove(utility) }
        if destination == .app(utility) { destination = .suite }
        defaults.set(false, forKey: utility.id)
        await Task.yield()
        do {
            try await host.disable(moduleID(utility))
            active.remove(utility)
            errors[utility] = nil
            refreshIcons?()
        } catch {
            defaults.set(true, forKey: utility.id)
            errors[utility] = "Couldn’t stop \(utility.rawValue). Try again."
        }
    }

    func present(_ utility: Utility) {
        if !closing && active.contains(utility) && !stopping.contains(utility) {
            host.present(moduleID(utility))
        }
    }

    func shutdown() async {
        closing = true
        destination = .suite
        await host.shutdown()
        active.removeAll()
    }
}
