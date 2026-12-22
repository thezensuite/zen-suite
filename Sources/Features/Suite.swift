import SwiftUI
import ZenModule
import ZenSystem

enum Destination: Equatable {
    case suite, app(Utility)
}

@MainActor
final class Suite: ObservableObject {
    static func modules() -> [any ZenModule] { Utility.allCases.map(PluginSlot.init) }

    let host: ZenModuleHost
    @Published private(set) var available = Utility.allCases
    private var registry: PluginRegistry?
    private var extensions = [Utility: ZenModuleHost]()
    private var refreshing: Task<Void, Never>?
    private var refreshedAt: Date?
    var openSettings: ((Utility) -> Void)?
    func owner(_ app: Utility) -> ZenModuleHost { extensions[app] ?? host }

    let defaults: UserDefaults
    let moduleID: (Utility) -> String
    private let systemMajor: Int
    @Published private(set) var active = Set<Utility>()
    @Published private(set) var stopping = Set<Utility>()
    @Published private(set) var errors = [Utility: String]()
    @Published var destination: Destination = .suite
    @Published private(set) var added: Set<Utility>
    @Published private(set) var renamed: Set<Utility>
    var myApps: [Utility] { available.filter(added.contains) }
    var canAdd: Bool { added.count < available.count }
    @Published var hideSuite: Bool {
        didSet { defaults.set(hideSuite, forKey: "hideSuite") }
    }
    @Published var shortcuts: Set<Utility> {
        didSet { defaults.set(shortcuts.map(\.id), forKey: "menuItems") }
    }
    @Published private(set) var legacyBarIcon = false

    func menuIconEnabled(_ app: Utility) -> Bool {
        shortcuts.contains(app) || (app == .bar && legacyBarIcon)
    }

    var previewIcons: [Utility] {
        myApps.filter { active.contains($0) && menuIconEnabled($0) }
    }

    func canChangeIcon(_ app: Utility) -> Bool {
        active.contains(app) && !stopping.contains(app) && !(app == .bar && legacyBarIcon)
    }

    func setMenuIcon(_ visible: Bool, for app: Utility) {
        guard canChangeIcon(app), visible != shortcuts.contains(app) else { return }
        if visible { shortcuts.insert(app) } else { shortcuts.remove(app) }
        refreshIcons?()
    }

    func canEnable(_ app: Utility) -> Bool {
        !closing && !busy.contains(app) && !stopping.contains(app)
            && (added.contains(app) || requirement(for: app) == nil)
    }

    // BarZen owns its positioning window even when the shortcut is off.
    // Ask the loaded session synchronously so older plugins keep their
    // recovery button and never get a second host-created status item.
    func updateBarIcon(anchor: NSStatusItem?, center: NotificationCenter = .default) {
        var legacy = false
        if active.contains(.bar), !stopping.contains(.bar) {
            let request: NSMutableDictionary = ["visible": shortcuts.contains(.bar)]
            if let anchor { request["anchor"] = anchor }
            center.post(name: Notification.Name("com.thezensuite.BarZen.menuIcon.v1"), object: request)
            legacy = request["handled"] as? Bool != true
        }
        if legacyBarIcon != legacy { legacyBarIcon = legacy }
    }

    let store: PluginStore?
    @Published private(set) var busy = Set<Utility>()
    @Published private(set) var checking = false
    @Published private(set) var candidates = [Utility: PluginRelease]()
    @Published private(set) var ready = Set<Utility>()
    @Published private(set) var downloading: Utility?
    @Published private(set) var restartFailed = false
    @Published private(set) var failedDownloads = Set<Utility>()
    @Published var confirmRestart = false
    var relaunch: (() throws -> Void)?
    private var lastCheck: Date?
    private var schedule: Task<Void, Never>?
    @Published private(set) var updateMessage: String?
    @Published private(set) var lastCheckedApp: Utility?
    private let automaticDefault: Bool
    @Published private var automaticOverrides: [String: Bool]

    func automaticUpdates(for app: Utility) -> Bool {
        automaticOverrides[app.id] ?? automaticDefault
    }

    func setAutomaticUpdates(_ enabled: Bool, for app: Utility) {
        guard added.contains(app) else { return }
        automaticOverrides[app.id] = enabled
        defaults.set(automaticOverrides, forKey: "pluginUpdateChoices")
    }

    // The shared ZenKit state combines checks and downloads. This host permits
    // checks only, so read Sparkle's check preference independently.
    var checksForHostUpdates: Bool {
        let services = host.services
        if services.isPreview { return services.updates == .automatic }
        guard services.updates != .unavailable else { return false }
        return defaults.object(forKey: "SUEnableAutomaticChecks") as? Bool
            ?? (Bundle.main.object(forInfoDictionaryKey: "SUEnableAutomaticChecks") as? Bool == true)
    }

    func setHostChecks(_ enabled: Bool) {
        objectWillChange.send()
        host.services.setAutomaticUpdates(enabled)
    }

    func needsAccess(_ app: Utility) -> Bool {
        guard active.contains(app), !host.services.trusted else { return false }
        return Utility.allCases.contains(app) || app.repo == "layout-zen"
            || registry?.entry(app)?.permissions.contains("accessibility") == true
    }

    func appDescription(_ app: Utility) -> String {
        if !added.contains(app), let requirement = requirement(for: app) { return requirement }
        guard needsAccess(app) else {
            return app == .switcher ? "Switch between apps and windows." : app.summary
        }
        switch app {
        case .switcher: return "App switching only"
        case .bar: return "Menu bar hiding unavailable"
        case .clipboard: return "Direct paste unavailable"
        default: return app.repo == "layout-zen" ? "Window snapping unavailable" : "Accessibility access needed"
        }
    }

    private var closing = false
    var refreshIcons: (() -> Void)?

    init(host: ZenModuleHost, defaults: UserDefaults, store: PluginStore? = nil,
         systemMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
         moduleID: @escaping (Utility) -> String = { $0.id }) {
        self.store = store
        self.systemMajor = systemMajor
        automaticOverrides = defaults.dictionary(forKey: "pluginUpdateChoices") as? [String: Bool] ?? [:]
        // Existing installations defaulted to automatic downloads even when the switch was untouched.
        let existing = defaults.object(forKey: "myApps") != nil || defaults.bool(forKey: "didWelcome")
        let savedAutomatic = defaults.object(forKey: "automaticPlugins") as? Bool
        automaticDefault = savedAutomatic ?? existing
        if savedAutomatic == nil { defaults.set(existing, forKey: "automaticPlugins") }
        self.moduleID = moduleID
        self.host = host
        self.defaults = defaults
        renamed = Self.migrateSelections(in: defaults)
        hideSuite = defaults.bool(forKey: "hideSuite")
        let ids = defaults.stringArray(forKey: "menuItems") ?? []
        var choices = Utility.allCases
        if store?.source.usesRegistry == true, let data = defaults.data(forKey: "registryV1"),
           let saved = try? PluginRegistry.parse(data) {
            registry = saved
            choices = saved.plugins.map(\.app)
            choices += Utility.allCases.filter { !choices.contains($0) }
        }
        let restored: Set<Utility>
        if let saved = defaults.stringArray(forKey: "myApps") {
            restored = Set(choices.filter { saved.contains($0.id) })
        } else {
            // Earlier builds wrote a Boolean only after a successful first activation.
            // A saved false means previously used and currently switched off.
            restored = Set(choices.filter {
                defaults.object(forKey: $0.id) != nil || ids.contains($0.id)
            })
        }
        available = choices
        added = restored
        shortcuts = Set(restored.filter { ids.contains($0.id) })
        for app in choices where !Utility.allCases.contains(app) {
            try? registerSlot(app)
        }
    }

    private static func migrateSelections(in defaults: UserDefaults) -> Set<Utility> {
        let saved = defaults.stringArray(forKey: "myApps")
        let icons = defaults.stringArray(forKey: "menuItems") ?? []
        let pending = defaults.stringArray(forKey: "renamedApps") ?? []
        var notice = Set(Utility.replacements.values.filter { pending.contains($0.id) })
        var migrating = Set<String>()
        func current(_ values: [String]) -> [String] {
            var seen = Set<String>()
            return values.map { Utility.replacements[$0]?.id ?? $0 }.filter { seen.insert($0).inserted }
        }
        for (old, utility) in Utility.replacements {
            // An explicit list, even an empty one, supersedes earlier Boolean flags.
            // If both names were present, respect the user's newer on/off choice.
            if let saved {
                guard saved.contains(old), !saved.contains(utility.id) else { continue }
            } else {
                guard defaults.object(forKey: utility.id) == nil, !icons.contains(utility.id),
                      defaults.object(forKey: old) is Bool || icons.contains(old) else { continue }
            }
            migrating.insert(old)
            notice.insert(utility)
            if defaults.object(forKey: utility.id) == nil, let enabled = defaults.object(forKey: old) as? Bool {
                defaults.set(enabled, forKey: utility.id)
            }
        }
        if let saved, saved.contains(where: { Utility.replacements[$0] != nil }) {
            defaults.set(current(saved), forKey: "myApps")
        }
        if icons.contains(where: { Utility.replacements[$0] != nil }) {
            let retained = icons.filter { Utility.replacements[$0] == nil || migrating.contains($0) }
            defaults.set(current(retained), forKey: "menuItems")
        }
        if !migrating.isEmpty { defaults.set(notice.map(\.id).sorted(), forKey: "renamedApps") }
        return notice
    }

    func dismissNameChanges() {
        renamed.removeAll()
        defaults.removeObject(forKey: "renamedApps")
    }

    func requirement(for app: Utility) -> String? {
        let minimum = max(app.minimumOS, registry?.entry(app)?.minimumOS ?? 0)
        if app == .bar {
            let supported = [15, 26].filter { $0 >= minimum }
            if supported.contains(systemMajor) { return nil }
            if supported.isEmpty { return "Unavailable on this Mac" }
            return "macOS " + supported.map(String.init).joined(separator: " or ")
        }
        return systemMajor < minimum ? "macOS \(minimum)+" : nil
    }

    // ZenKit hosts have an immutable module list. Additional hosts share the original
    // services and namespace while retaining independent module leases and sessions.
    private func registerSlot(_ app: Utility) throws {
        guard !Utility.allCases.contains(app), extensions[app] == nil else { return }
        extensions[app] = try ZenModuleHost(modules: [PluginSlot(app)], services: host.services) {
            [weak self] _ in self?.openSettings?(app)
        }
    }

    func apply(_ incoming: PluginRegistry) throws {
        var items = incoming.plugins
        for prior in registry?.plugins ?? [] {
            if let match = incoming.entry(prior.app) {
                guard match.release == prior.release || match.release.newer(than: prior.release) else {
                    throw PluginError.older
                }
            } else if added.contains(prior.app) {
                items.append(prior)
            }
        }
        let data = try JSONEncoder().encode(PluginRegistry(schema: 1, plugins: items))
        let checked = try PluginRegistry.parse(data)
        for entry in checked.plugins { try registerSlot(entry.app) }
        registry = checked
        defaults.set(data, forKey: "registryV1")
        available = checked.plugins.map(\.app) + Utility.allCases.filter { checked.entry($0) == nil && added.contains($0) }
        if case .app(let selected) = destination, !available.contains(selected) { destination = .suite }
    }

    func refreshRegistry(force: Bool = false) async {
        guard !closing, let source = store?.source, source.usesRegistry else { return }
        if !force, let date = refreshedAt, Date().timeIntervalSince(date) < 10 { return }
        if let pending = refreshing {
            await pending.value
            return
        }
        let task = Task { [weak self] in
            do {
                let result = try await source.registry()
                guard let self, !self.closing else { return }
                try self.apply(result)
                self.refreshedAt = Date()
            } catch {
                // Retain the validated offline catalog and installed modules.
                self?.refreshedAt = nil
            }
        }
        refreshing = task
        await task.value
        refreshing = nil
    }

    private func latest(_ app: Utility, store: PluginStore) async throws -> PluginRelease {
        if store.source.usesRegistry, let entry = registry?.entry(app) {
            guard entry.minimumOS <= systemMajor else {
                throw PluginError.unsupported(entry.minimumOS)
            }
            return entry.release
        }
        return try await store.source.latest(for: app)
    }

    private func saveApps() {
        defaults.set(myApps.map(\.id), forKey: "myApps")
    }

    private func slot(_ app: Utility) -> PluginSlot? {
        owner(app).modules.first { $0.id == app.id } as? PluginSlot
    }

    private func hasInstalledVersion(_ app: Utility) -> Bool {
        guard let receipt = store?.receipt(app) else { return false }
        return receipt.current != nil || receipt.pending != nil
    }

    func add(_ utility: Utility) {
        guard !utility.retired, requirement(for: utility) == nil else { return }
        if store == nil { register(utility); return }
        guard !closing, !added.contains(utility), busy.insert(utility).inserted else { return }
        errors[utility] = nil
        Task { await install(utility) }
    }

    var needsWelcome: Bool {
        !defaults.bool(forKey: "didWelcome") && defaults.object(forKey: "myApps") == nil && added.isEmpty
    }

    func finishWelcome() { defaults.set(true, forKey: "didWelcome") }

    private func setupUtility(_ item: SetupApp) -> Utility? {
        available.first { $0.rawValue == item.rawValue && $0.repo == item.repo }
    }

    func setupRequirement(_ item: SetupApp) -> String? {
        if let app = setupUtility(item) { return requirement(for: app) }
        if item == .bar, let reason = requirement(for: .bar) { return reason }
        return registry == nil ? nil : "Unavailable on this Mac"
    }

    func startFromSetup(_ item: SetupApp, choices: SetupChoices) async -> String? {
        if store?.source.usesRegistry == true && registry == nil { return PluginError.failed.localizedDescription }
        guard !closing, !Task.isCancelled, let app = setupUtility(item),
              setupRequirement(item) == nil, canEnable(app) else {
            return setupRequirement(item) ?? "Couldn’t find this app. Check your connection and retry."
        }
        if active.contains(app) { return nil }
        if store != nil, !hasInstalledVersion(app) {
            busy.insert(app)
            await install(app, start: false)
            guard !closing, !Task.isCancelled, hasInstalledVersion(app) else {
                return errors[app] ?? setupRequirement(item) ?? PluginError.failed.localizedDescription
            }
        }
        host.services.refresh()
        guard !item.requiresAccess || host.services.trusted else { return "Allow Accessibility and retry." }
        let plugin = slot(app)
        plugin?.prepareSession = { choices.apply(item, to: $0) }
        defer { plugin?.prepareSession = nil }
        if added.contains(app) { enable(app) } else { register(app) }
        if !active.contains(app) { return errors[app] ?? PluginError.failed.localizedDescription }
        if app == .bar { setMenuIcon(choices.barIcon, for: app) }
        return nil
    }

    private func install(_ app: Utility, start: Bool = true) async {
        defer { busy.remove(app) }
        guard let store else { return }
        do {
            if systemMajor < app.minimumOS {
                throw PluginError.unsupported(app.minimumOS)
            }
            if start { await refreshRegistry() }
            // Keep installed plugins manageable after an OS upgrade, but never
            // begin a new download if refreshed requirements rule it out.
            guard added.contains(app) || requirement(for: app) == nil else { return }
            let entry = try await latest(app, store: store)
            let data = try await store.source.download(entry, for: app)
            guard !closing else { return }
            try store.install(data, release: entry, for: app)
            guard start else { return }
            if added.contains(app) { enable(app) } else { register(app) }
        } catch {
            errors[app] = ((error as? PluginError) ?? .failed).localizedDescription
        }
    }

    func retry(_ app: Utility) {
        if !added.contains(app) { add(app) }
        else if store != nil && (!hasInstalledVersion(app) || (slot(app)?.loaded == nil && errors[app] != nil)) {
            if busy.insert(app).inserted { Task { await install(app) } }
        } else { enable(app) }
    }

    // A library that was mapped and then switched off is still in this process.
    private func needsRestart(_ app: Utility) -> Bool {
        active.contains(app) || slot(app)?.loaded != nil
    }

    func checkUpdates(manual: Bool = false, only selected: Utility? = nil, now: Date = Date()) async {
        guard let store, !closing, !checking, downloading == nil else { return }
        if !manual, let lastCheck, now.timeIntervalSince(lastCheck) < 5 * 60 { return }
        if selected == nil { lastCheck = now }
        lastCheckedApp = selected
        updateMessage = nil
        checking = true
        defer { checking = false }
        await refreshRegistry(force: true)
        guard !closing else { return }
        let offline = store.source.usesRegistry && refreshedAt == nil
        var failed = offline
        var found = selected == nil ? [:] : candidates
        if let selected { found[selected] = nil }
        for app in myApps where selected == nil || selected == app {
            guard !closing else { return }
            do {
                let entry = try await latest(app, store: store)
                guard added.contains(app) else { continue }
                let state = store.receipt(app)
                guard let installed = state.pending ?? state.current else { continue }
                found[app] = entry.newer(than: installed) ? entry : nil
            } catch {
                if case PluginError.unsupported = error { continue }
                failed = true
            }
        }
        guard !closing else { return }
        candidates = found.filter { added.contains($0.key) }
        refreshReady(store)
        failedDownloads.formIntersection(candidates.keys)
        if failed {
            updateMessage = selected.map { "Couldn’t check \($0.displayName). Try again later." }
                ?? "Couldn’t check all apps. Try again later."
        }
        if !offline {
            await downloadUpdates(only: selected, automatically: true)
        }
        if manual && !failed, let selected, candidates[selected] == nil, !ready.contains(selected) {
            updateMessage = store.receipt(selected).pending == nil ? "Up to date" : "Applies on next enable"
        }
    }

    private func refreshReady(_ store: PluginStore) {
        ready = Set(myApps.filter { needsRestart($0) && store.receipt($0).pending != nil })
        if ready.isEmpty { restartFailed = false }
    }

    func canDownload(_ app: Utility) -> Bool {
        !closing && !checking && downloading == nil && candidates[app] != nil
            && added.contains(app) && !busy.contains(app) && !stopping.contains(app)
    }

    func downloadUpdates(only selected: Utility? = nil, automatically: Bool = false) async {
        guard let store, !closing, downloading == nil, !candidates.isEmpty,
              automatically || !checking else { return }
        defer { downloading = nil }
        for app in myApps where selected == nil || selected == app {
            guard !closing else { break }
            guard !automatically || automaticUpdates(for: app) else { continue }
            guard let entry = candidates[app], !busy.contains(app), !stopping.contains(app) else { continue }
            downloading = app
            busy.insert(app)
            defer { busy.remove(app) }
            do {
                let data = try await store.source.download(entry, for: app)
                guard !closing, added.contains(app) else { return }
                guard !automatically || automaticUpdates(for: app) else { continue }
                try store.install(data, release: entry, for: app)
                candidates[app] = nil
                failedDownloads.remove(app)
            } catch { failedDownloads.insert(app) }
        }
        refreshReady(store)
    }

    var canRestart: Bool {
        !closing && !checking && !ready.isEmpty && busy.isEmpty && stopping.isEmpty && downloading == nil
    }

    func restartToUpdate() {
        guard canRestart, let relaunch else { return }
        do { try relaunch() }
        catch { restartFailed = true }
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
        ready.remove(utility)
        candidates[utility] = nil
        failedDownloads.remove(utility)
        errors[utility] = nil
        shortcuts.remove(utility)
        if renamed.remove(utility) != nil {
            defaults.set(renamed.map(\.id).sorted(), forKey: "renamedApps")
        }
        defaults.removeObject(forKey: utility.id)
        added.remove(utility)
        saveApps()
    }

    func start() {
        host.startServices()
        for utility in myApps where defaults.bool(forKey: utility.id) {
            if store != nil && !hasInstalledVersion(utility) { retry(utility) }
            else { enable(utility) }
        }
        if store != nil, schedule == nil {
            schedule = Task { [weak self] in
                while !Task.isCancelled, self != nil {
                    await self?.checkUpdates()
                    do { try await Task.sleep(for: .seconds(6 * 60 * 60)) }
                    catch { break }
                }
            }
        }
    }

    func enable(_ utility: Utility) {
        guard !closing, added.contains(utility), !stopping.contains(utility), !active.contains(utility) else { return }
        do {
            if store != nil && !Utility.allCases.contains(utility) { try registerSlot(utility) }
            if let slot = slot(utility) {
                guard let store else { throw PluginError.missing }
                try store.load(utility, into: slot)
                if store.receipt(utility).pending == nil { ready.remove(utility) }
            }
            try owner(utility).enable(moduleID(utility))
            active.insert(utility)
            errors[utility] = nil
            defaults.set(true, forKey: utility.id)
            refreshIcons?()
        } catch let failure as PluginError {
            errors[utility] = failure.localizedDescription
        } catch ZenModuleError.inUse {
            errors[utility] = "Quit the separate \(utility.displayName) app, then turn it on here."
        } catch {
            errors[utility] = "Couldn’t start \(utility.displayName). Try opening Zen Suite again."
        }
    }

    func disable(_ utility: Utility) async {
        guard !closing, active.contains(utility), stopping.insert(utility).inserted else { return }
        defer { stopping.remove(utility) }
        defaults.set(false, forKey: utility.id)
        await Task.yield()
        do {
            try await owner(utility).disable(moduleID(utility))
            active.remove(utility)
            errors[utility] = nil
            refreshIcons?()
        } catch {
            defaults.set(true, forKey: utility.id)
            errors[utility] = "Couldn’t stop \(utility.displayName). Try again."
        }
    }

    func present(_ utility: Utility) {
        if !closing && active.contains(utility) && !stopping.contains(utility) {
            owner(utility).present(moduleID(utility))
        }
    }

    func shutdown() async {
        closing = true
        destination = .suite
        schedule?.cancel()
        refreshing?.cancel()
        for other in extensions.values { await other.shutdown() }
        await host.shutdown()
        active.removeAll()
    }
}
