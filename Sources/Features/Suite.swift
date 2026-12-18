import SwiftUI
import ZenModule
import ZenSystem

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
    static func modules() -> [any ZenModule] { Utility.allCases.map(PluginSlot.init) }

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
    let store: PluginStore?
    @Published private(set) var busy = Set<Utility>()
    @Published private(set) var checking = false
    @Published private(set) var updates = Set<Utility>()
    @Published private(set) var updateMessage: String?
    @Published var automatic: Bool {
        didSet { defaults.set(automatic, forKey: "automaticPlugins") }
    }
    private var timer: Task<Void, Never>?
    private var closing = false
    var refreshIcons: (() -> Void)?

    init(host: ZenModuleHost, defaults: UserDefaults, store: PluginStore? = nil, moduleID: @escaping (Utility) -> String = { $0.id }) {
        self.store = store
        automatic = defaults.object(forKey: "automaticPlugins") as? Bool ?? true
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

    private func slot(_ app: Utility) -> PluginSlot? {
        host.modules.first { $0.id == app.id } as? PluginSlot
    }

    func version(_ app: Utility) -> String? {
        guard let store else { return nil }
        let state = store.receipt(app)
        if let next = state.pending { return "v\(next.version) · Restart to apply" }
        return state.current.map { "v" + $0.version }
    }

    func add(_ utility: Utility) {
        if store == nil { register(utility); return }
        guard !closing, !added.contains(utility), busy.insert(utility).inserted else { return }
        errors[utility] = nil
        Task { await install(utility) }
    }

    private func install(_ app: Utility) async {
        defer { busy.remove(app) }
        guard let store else { return }
        do {
            if app == .bar && ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 15 {
                throw PluginError.unsupported
            }
            let entry = try await store.source.catalog().release(for: app)
            let data = try await store.source.download(entry, for: app)
            guard !closing else { return }
            try store.install(data, release: entry, for: app)
            if added.contains(app) { enable(app) } else { register(app) }
        } catch {
            errors[app] = ((error as? PluginError) ?? .failed).localizedDescription
        }
    }

    func retry(_ app: Utility) {
        if !added.contains(app) { add(app) }
        else if store != nil && (version(app) == nil || (slot(app)?.loaded == nil && errors[app] != nil)) {
            if busy.insert(app).inserted { Task { await install(app) } }
        } else { enable(app) }
    }

    func checkUpdates() async {
        guard let store, !closing, !checking, !added.isEmpty else { return }
        checking = true
        defer { checking = false }
        do {
            let catalog = try await store.source.catalog()
            var failed = false
            for app in myApps where !busy.contains(app) && !stopping.contains(app) {
                guard !closing else { return }
                do {
                    let entry = try catalog.release(for: app)
                    let state = store.receipt(app)
                    if let installed = state.pending ?? state.current, !entry.newer(than: installed) { continue }
                    busy.insert(app)
                    defer { busy.remove(app) }
                    let data = try await store.source.download(entry, for: app)
                    guard !closing, added.contains(app) else { return }
                    try store.install(data, release: entry, for: app)
                    updates.insert(app)
                } catch { failed = true }
            }
            updates = Set(myApps.filter { store.receipt($0).pending != nil })
            updateMessage = failed ? "Some updates failed. Try again later." :
                (updates.isEmpty ? "Apps are up to date." : "Restart Zen Suite to apply updates.")
        } catch { updateMessage = "Couldn’t check for updates. Try again later." }
    }

    private func register(_ utility: Utility) {
        guard !closing, added.insert(utility).inserted else { return }
        saveApps()
        enable(utility)
    }

    func remove(_ utility: Utility) async {
        guard !closing, added.contains(utility), !busy.contains(utility), !stopping.contains(utility) else { return }
        if active.contains(utility) {
            await disable(utility)
            guard !active.contains(utility) else { return }
        }
        if destination == .app(utility) { destination = .suite }
        do { try store?.remove(utility) }
        catch { errors[utility] = "Couldn’t remove the app. Try again."; return }
        updates.remove(utility)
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
            if store != nil && version(utility) == nil { retry(utility) }
            else { enable(utility) }
        }
        if store != nil {
            timer = Task { [weak self] in
                while !Task.isCancelled {
                    if self?.automatic == true { await self?.checkUpdates() }
                    do { try await Task.sleep(for: .seconds(6 * 3600)) } catch { return }
                }
            }
        }
    }

    func enable(_ utility: Utility) {
        guard !closing, added.contains(utility), !stopping.contains(utility), !active.contains(utility) else { return }
        do {
            if let slot = slot(utility) {
                guard let store else { throw PluginError.missing }
                try store.load(utility, into: slot)
                if store.receipt(utility).pending == nil { updates.remove(utility) }
            }
            try host.enable(moduleID(utility))
            active.insert(utility)
            errors[utility] = nil
            defaults.set(true, forKey: utility.id)
            refreshIcons?()
        } catch let failure as PluginError {
            errors[utility] = failure.localizedDescription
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
        timer?.cancel()
        destination = .suite
        await host.shutdown()
        active.removeAll()
    }
}
