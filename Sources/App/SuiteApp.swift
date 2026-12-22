import AppKit
import SwiftUI
import ZenModule
import ZenUI
import ZenSystem

// Removing a status item can clear AppKit's preferred position. A newly
// inserted item with no position can land behind BarZen's folded divider.
enum SuiteIconPosition {
    static let name = "Zen Suite"
    private static let prefix = "NSStatusItem Preferred Position "
    static let preferred = prefix + name

    private static func savedKey(_ item: String) -> String {
        item == name ? "lastSuiteIconPosition" : "lastShortcutPosition." + item
    }

    static func remember(in defaults: UserDefaults, name item: String = name) {
        let position = defaults.double(forKey: prefix + item)
        if position.isFinite && position > 0 {
            defaults.set(position, forKey: savedKey(item))
        }
    }

    static func prepare(in defaults: UserDefaults, barActive: Bool, name item: String = name) {
        let key = prefix + item
        // AppKit measures from the clock edge. A larger offset than the
        // divider can put an otherwise visible item thousands of points away.
        let boundary = defaults.double(forKey: prefix + "Boundary")
        let limit = barActive && boundary.isFinite && boundary > 0 ? boundary : Double.infinity
        func usable(_ offset: Double) -> Bool {
            offset.isFinite && offset > 0 && offset < limit
        }

        guard !usable(defaults.double(forKey: key)) else { return }
        let saved = defaults.double(forKey: savedKey(item))
        if usable(saved) {
            defaults.set(saved, forKey: key)
        } else if barActive {
            // Aim just inside the Suite icon. When both anchors are hidden,
            // start on the clock side of BarZen's default 240-point position.
            let suite = defaults.double(forKey: preferred)
            let anchor = item != name && usable(suite) ? suite : 240
            defaults.set(max(1, min(anchor, limit) - 40), forKey: key)
        }
    }
}

@MainActor
public final class SuiteApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var suite: Suite!
    private var mainItem: NSStatusItem?
    private var extras = [Utility: NSStatusItem]()
    private var window: NSWindow?
    private var welcome: Onboarding?
    private var panel: ZenPanel?
    private var monitor: Any?
    private var sizing: NSKeyValueObservation?
    private var spacingTask: Task<Void, Never>?
    private var quitting = false

    // Run before AppKit registers the process. Wait for the old host to release
    // its module leases and menu items before asking Launch Services to open it.
    private static let relaunchFlag = "--reopen-after-quit"

    private static func relaunch() throws {
        guard Bundle.main.bundleURL.pathExtension == "app",
              let executable = Bundle.main.executableURL else { throw PluginError.restart }
        let helper = Process()
        helper.executableURL = executable
        helper.arguments = [relaunchFlag, String(getpid())]
        try helper.run()
        NSApp.terminate(nil)
    }

    public static func run() {
        let args = CommandLine.arguments
        if args.count == 3, args[1] == relaunchFlag {
            guard let parent = pid_t(args[2]), Bundle.main.bundleURL.pathExtension == "app" else { return }
            for _ in 0..<300 {
                if getppid() != parent {
                    let opener = Process()
                    opener.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                    opener.arguments = [Bundle.main.bundleURL.path]
                    try? opener.run()
                    return
                }
                Thread.sleep(forTimeInterval: 0.2)
            }
            return
        }
        let app = NSApplication.shared
        if CommandLine.arguments.dropFirst().first == "--check-bundle" {
            do { try checkBundle() }
            catch { NSLog("Package check failed: %@", String(describing: error)); exit(1) }
            return
        }
        if CommandLine.arguments.dropFirst().first == "--check-plugins" {
            Task {
                do {
                    try await checkPlugins(CommandLine.arguments.dropFirst(2).first)
                    exit(0)
                } catch {
                    NSLog("Plugin check failed: %@", String(describing: error))
                    exit(1)
                }
            }
            app.setActivationPolicy(.prohibited)
            app.run()
            return
        }
        let delegate = SuiteApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    // Exercise the packaged executable without starting modules or touching live services.
    private static func checkBundle() throws {
        let bundle = Bundle.main
        let services = ZenServices(previewLogin: .off, trusted: false, updates: .unavailable)
        let namespace = "test.zen." + UUID().uuidString
        let host = try ZenModuleHost(modules: Suite.modules(), services: services, namespace: namespace)
        guard bundle.bundleIdentifier == "com.thezensuite.ZenSuite",
              let defaults = UserDefaults(suiteName: namespace),
              host.modules.map(\.id) == Utility.allCases.map(\.id) else { throw CocoaError(.fileReadCorruptFile) }
        let suite = Suite(host: host, defaults: defaults)
        let iconNames = Utility.allCases.map(\.displayName) + ["LayoutZen", "ShelfZen"]
        let images = ["SuiteTemplate", "MenuBarTemplate"] + iconNames.flatMap { [$0, $0 + "Template"] }
        for name in images where NSImage(named: name)?.isValid != true {
            throw ZenModuleError.unavailable(name)
        }
        let art = SetupArtwork.bundled
        guard NSImage(contentsOf: art.asset("Zen.webp"))?.isValid == true,
              SetupApp.allCases.allSatisfy({ FileManager.default.isReadableFile(atPath: art.asset($0.rawValue + ".mp4").path) })
        else { throw ZenModuleError.unavailable("Welcome artwork") }
        let settings = NSHostingView(rootView: SuiteSettings(suite: suite))
        let panel = NSHostingView(rootView: QuickPanel(suite: suite, open: { _ in }, settings: { _ in }))
        guard settings.fittingSize.height >= 610, panel.fittingSize.width >= 310 else {
            throw ZenModuleError.unavailable("Layout")
        }
        print("Bundle, module registration, icons and layout verified.")
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let host = try ZenModuleHost(modules: Suite.modules()) { [weak self] id in
                guard let self, let app = self.suite.myApps.first(where: { $0.id == id }) else { return }
                self.show(.app(app))
            }
            suite = Suite(host: host, defaults: .standard, store: try PluginStore.live())
            suite.openSettings = { [weak self] app in self?.show(.app(app)) }
            suite.refreshIcons = { [weak self] in self?.reconcileIcons() }
            suite.relaunch = { try Self.relaunch() }
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(checkAfterWake), name: NSWorkspace.didWakeNotification, object: nil)
            NotificationCenter.default.addObserver(
                self, selector: #selector(scheduleSpacing), name: NSApplication.didChangeScreenParametersNotification, object: nil)
            suite.start()
            reconcileIcons()
            if suite.needsWelcome {
                showWelcome(suite)
            } else if !suite.errors.isEmpty {
                show()
            }
        } catch {
            NSLog("Could not register Zen Suite utilities: %@", String(describing: error))
            NSApp.terminate(nil)
        }
    }

    private func statusItem(_ name: String, asset: String, symbol: String, autosave: String? = nil) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = autosave ?? name
        ZenStatusMenu.configure(item, product: name, fallback: symbol, target: self, action: #selector(clicked))
        let image = Bundle.main.image(forResource: asset) ?? NSImage(systemSymbolName: symbol, accessibilityDescription: name)
        image?.size = NSSize(width: 18, height: 18)
        image?.isTemplate = true
        item.button?.image = image
        return item
    }

    private func reconcileIcons() {
        // SwitchZen can restore its shortcut before BarZen starts.
        let barActive = suite.active.contains(.bar) ||
            (suite.added.contains(.bar) && suite.defaults.bool(forKey: Utility.bar.id))
        if suite.hideSuite {
            dismiss()
            if let mainItem {
                SuiteIconPosition.remember(in: suite.defaults)
                NSStatusBar.system.removeStatusItem(mainItem)
                self.mainItem = nil
            }
        } else if mainItem == nil {
            SuiteIconPosition.prepare(in: suite.defaults, barActive: barActive)
            mainItem = statusItem(SuiteIconPosition.name, asset: "SuiteTemplate", symbol: "square.grid.2x2.fill")
        }
        suite.updateBarIcon(anchor: mainItem)
        for utility in suite.available where utility != .bar {
            if suite.active.contains(utility) && suite.shortcuts.contains(utility) {
                if extras[utility] == nil {
                    SuiteIconPosition.prepare(in: suite.defaults, barActive: barActive, name: utility.rawValue)
                    extras[utility] = statusItem(utility.displayName, asset: utility.displayName + "Template",
                                                  symbol: utility.symbol, autosave: utility.rawValue)
                }
            } else if let item = extras.removeValue(forKey: utility) {
                SuiteIconPosition.remember(in: suite.defaults, name: utility.rawValue)
                NSStatusBar.system.removeStatusItem(item)
            }
        }
        scheduleSpacing()
    }

    @objc private func scheduleSpacing() {
        spacingTask?.cancel()
        spacingTask = Task { [weak self] in
            // Wait for the status bar to lay out the new items and divider.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self, !quitting else { return }
            MenuBarSpacing.fit([mainItem].compactMap { $0 } + Array(extras.values))
        }
    }

    @objc private func clicked(_ button: NSStatusBarButton) {
        let utility = extras.first { $0.value.button === button }?.key
        if ZenStatusMenu.isSecondaryClick(NSApp.currentEvent) {
            dismiss()
            let menu = NSMenu()
            for feature in suite.available where suite.active.contains(feature) {
                let action = menu.addItem(withTitle: feature.action, action: #selector(openFeature), keyEquivalent: "")
                action.target = self
                action.representedObject = feature
            }
            ZenStatusMenu.append(to: menu, product: "Zen Suite", target: self, settings: #selector(settings))
            if let item = utility.flatMap({ extras[$0] }) ?? mainItem {
                ZenStatusMenu.present(menu, on: item)
            }
        } else if welcome != nil {
            show()
        } else if let utility {
            dismiss()
            suite.present(utility)
        } else if panel != nil {
            dismiss()
        } else {
            showPanel()
        }
    }

    @objc private func openFeature(_ item: NSMenuItem) {
        if let feature = item.representedObject as? Utility { suite.present(feature) }
    }

    private func showPanel() {
        let panel = ZenPanel()
        panel.delegate = self
        self.panel = panel
        let view = NSHostingView(rootView: QuickPanel(suite: suite, open: { [weak self] utility in
            self?.dismiss()
            self?.suite.present(utility)
        }, settings: { [weak self] in self?.show($0) }))
        panel.contentView = view
        place(view.fittingSize)
        sizing = view.observe(\.fittingSize, options: [.new]) { [weak self, weak panel] _, change in
            guard let size = change.newValue else { return }
            DispatchQueue.main.async { [weak self, weak panel] in
                if let panel, self?.panel === panel { self?.place(size) }
            }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel?.isKeyWindow == true else { return event }
            if event.keyCode == 53 { self.dismiss(); return nil }
            if ZenStatusMenu.isSettingsShortcut(event) { self.show(); return nil }
            return event
        }
        mainItem?.button?.highlight(true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func place(_ size: NSSize) {
        guard let button = mainItem?.button, let window = button.window,
              let screen = window.screen ?? NSScreen.main else { return }
        let bounds = screen.visibleFrame
        let x = min(max(window.frame.midX - size.width/2, bounds.minX + 5), bounds.maxX - size.width - 5)
        panel?.setFrame(NSRect(x: floor(x), y: bounds.maxY - ceil(size.height) - 5,
                               width: size.width, height: ceil(size.height)), display: true)
    }

    private func dismiss() {
        sizing = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        mainItem?.button?.highlight(false)
    }

    public func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === panel { dismiss() }
    }

    @objc private func checkAfterWake() {
        scheduleSpacing()
        guard !quitting, let suite else { return }
        Task { await suite.checkUpdates() }
    }

    private func showWelcome(_ suite: Suite) {
        let setup = Onboarding(suite: suite)
        welcome = setup
        let intro = ZenSettingsWindow.make(product: "Zen Suite", delegate: self) {
            WelcomeView(setup) { [weak self] in
                guard let self, !quitting else { return }
                let openPanel = setup.page == .done && !suite.active.isEmpty && mainItem != nil
                window?.close()
                if openPanel { showPanel() } else { show() }
            }
        }
        intro.title = "Welcome to Zen Suite"
        intro.titleVisibility = .hidden
        intro.titlebarAppearsTransparent = true
        window = intro
        ZenSettingsWindow.show(intro)
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender !== window || welcome?.installing != true
    }

    @objc private func settings() { show() }

    private func show(_ page: Destination? = nil) {
        guard !quitting, let suite else { return }
        dismiss()
        if welcome != nil, let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            ZenSettingsWindow.show(window)
            return
        }
        Task { await suite.checkUpdates() }
        suite.destination = page ?? .suite
        if window == nil {
            window = ZenSettingsWindow.make(product: "Zen Suite", delegate: self) { SuiteSettings(suite: suite) }
        }
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            ZenSettingsWindow.show(window)
        }
    }

    public func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === window {
            if welcome != nil {
                if !quitting { suite.finishWelcome() }
                welcome = nil
            }
            window?.contentViewController = nil
            window = nil
            suite.destination = .suite
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let suite else { return .terminateNow }
        guard !quitting else { return .terminateLater }
        quitting = true
        spacingTask?.cancel()
        dismiss()
        window?.close()
        Task {
            await suite.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
