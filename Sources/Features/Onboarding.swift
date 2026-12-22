import Foundation
import ZenSystem

// The tour is bundled for offline use. The verified catalog, not this list,
// determines which plugins may be installed on this Mac.
enum SetupApp: String, CaseIterable, Identifiable {
    // Fallback order before the first registry response.
    case switcher = "SwitchZen", bar = "BarZen", clipboard = "ClipboardZen"
    case layout = "LayoutZen", shelf = "ShelfZen"

    var id: String { rawValue }
    var repo: String { rawValue.dropLast(3).lowercased() + "-zen" }

    init?(utility: Utility) {
        guard let app = Self(rawValue: utility.rawValue), app.repo == utility.repo else { return nil }
        self = app
    }

    var title: String {
        switch self {
        case .shelf: "Gather files from multiple folders"
        case .switcher: "Find the right window"
        case .layout: "Arrange windows in seconds"
        case .bar: "Clear your menu bar"
        case .clipboard: "Find something you copied"
        }
    }

    var captions: [String] {
        switch self {
        case .shelf: ["Drop files from different folders onto the shelf.", "Drag the stack into Finder to copy everything at once."]
        case .switcher: ["Browse an app’s windows with ⌃⌥Tab and ↓.", "Type part of a window title to jump straight to it."]
        case .layout: ["Drag a window to the edge to fill half the screen.", "Use ⌃⌥← for half the screen or ⌃⌥E for two thirds."]
        case .bar: ["Drag an icon to Hidden to tuck it away.", "Open a hidden menu whenever you need it."]
        case .clipboard: ["With history on, press ⇧⌘V to see recent copies.", "Search for a clip and press Tab to preview it."]
        }
    }

    var accessReason: String {
        switch self {
        case .shelf: ""
        case .switcher: "Search windows and switch with ⌘Tab"
        case .layout: "Move and resize windows"
        case .bar: "Manage menu bar icons"
        case .clipboard: "Paste directly into other apps"
        }
    }

    var requiresAccess: Bool { self == .layout || self == .bar }
}

struct SetupChoices {
    var names = true
    var commandTab = false
    var drag = true
    var barIcon = false
    var history = false
    var days = 7
    var ignoreSensitive = true

    // Called only for a selected plugin, after verification and lease acquisition,
    // before its model reads the embedded module's own preferences.
    func apply(_ app: SetupApp, to defaults: UserDefaults) {
        switch app {
        case .shelf: defaults.set(names, forKey: "names")
        case .switcher: defaults.set(commandTab, forKey: "useCommandTab")
        case .layout: defaults.set(drag, forKey: "drag")
        case .bar: break // Menu shortcuts belong to the host.
        case .clipboard:
            if history {
                defaults.set(days, forKey: "days")
                defaults.set(ignoreSensitive, forKey: "ignoreSensitiveContent")
            }
            defaults.set(history, forKey: "capture")
        }
    }

    func summary(_ app: SetupApp) -> String {
        switch app {
        case .shelf: names ? "Show file names" : "Hide file names"
        case .switcher: commandTab ? "Replace ⌘Tab" : "Use ⌃⌥Tab"
        case .layout: drag ? "Drag to snap" : "Shortcuts only"
        case .bar: barIcon ? "Show a separate icon" : "Use the Zen Suite icon"
        case .clipboard: history ? "Local history · \(days) \(days == 1 ? "day" : "days")" : "History off"
        }
    }
}

@MainActor
final class Onboarding: ObservableObject {
    enum Page: Equatable {
        case welcome, app(SetupApp), review, access, installing(SetupApp), failures, done
    }

    let suite: Suite
    @Published private(set) var page = Page.welcome
    @Published private(set) var selected = Set<SetupApp>()
    @Published var choices = SetupChoices()
    @Published var login: Bool
    @Published var updates: Bool
    private var original: SetupChoices?
    var editing: Bool { original != nil }
    private(set) var failures = [SetupApp: String]()
    private(set) var deferred = Set<SetupApp>()
    private(set) var steps = SetupApp.allCases
    var ordered: [SetupApp] { steps.filter(selected.contains) }
    var accessApps: [SetupApp] {
        ordered.filter { $0.requiresAccess || $0 == .switcher || ($0 == .clipboard && choices.history) }
    }
    var accessFallback: String {
        var details = [String]()
        let waiting = accessApps.filter(\.requiresAccess).map(\.rawValue)
        if !waiting.isEmpty {
            details.append("Turn on \(waiting.joined(separator: " and ")) later in Settings.")
        }
        if selected.contains(.switcher) { details.append("You can still switch apps with ⌃⌥Tab.") }
        if accessApps.contains(.clipboard) { details.append("Paste manually with ⌘V.") }
        return details.joined(separator: " ")
    }

    var needsPermission: Bool { !suite.host.services.trusted && !accessApps.isEmpty }
    var installing: Bool { if case .installing = page { return true }; return false }

    init(suite: Suite) {
        self.suite = suite
        login = suite.host.services.login == .on
        updates = suite.checksForHostUpdates
    }

    func begin() {
        guard page == .welcome else { return }
        // Freeze the Settings order for this walkthrough. A refresh must not
        // skip a page or change progress while the user is making choices.
        let catalog = suite.available.compactMap(SetupApp.init(utility:))
        steps = catalog + SetupApp.allCases.filter { !catalog.contains($0) }
        page = steps.first.map(Page.app) ?? .review
    }

    func edit(_ app: SetupApp) {
        original = choices
        page = .app(app)
    }

    func choose(_ enabled: Bool) {
        guard case .app(let app) = page else { return }
        if enabled && suite.setupRequirement(app) == nil { selected.insert(app) }
        else { selected.remove(app) }
        if !editing, let next = steps.drop(while: { $0 != app }).dropFirst().first {
            page = .app(next)
        } else {
            original = nil
            page = .review
        }
    }

    func back() {
        switch page {
        case .app(let app):
            if let original { choices = original; self.original = nil; page = .review }
            else { page = steps.prefix(while: { $0 != app }).last.map(Page.app) ?? .welcome }
        case .review: page = steps.last.map(Page.app) ?? .welcome
        case .access: page = .review
        default: break
        }
    }

    func confirm(deferAccess: Bool = false) async {
        let services = suite.host.services
        services.refresh()
        let pending: [SetupApp]
        switch page {
        case .review, .access:
            if needsPermission && (page == .review || !deferAccess) { page = .access; return }
            if services.login != .approvalRequired && (services.login == .on) != login { services.setLogin(login) }
            if suite.checksForHostUpdates != updates { suite.setHostChecks(updates) }
            pending = ordered
        case .failures:
            pending = ordered.filter { failures[$0] != nil }
        default: return
        }
        suite.finishWelcome()
        failures.removeAll()
        // Coalesce with the launch check. An offline first run should not
        // wait for a separate catalog timeout for each selection.
        if let first = pending.first(where: { !$0.requiresAccess || services.trusted }) {
            page = .installing(first)
            await suite.refreshRegistry()
        }
        for app in pending {
            guard !Task.isCancelled else { return }
            page = .installing(app)
            services.refresh()
            if app.requiresAccess && !services.trusted {
                deferred.insert(app)
                continue
            }
            failures[app] = await suite.startFromSetup(app, choices: choices)
        }
        page = failures.isEmpty ? .done : .failures
    }

    func skipFailures() {
        guard page == .failures else { return }
        page = .done
    }
}
