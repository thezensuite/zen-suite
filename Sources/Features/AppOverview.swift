import SwiftUI
import ZenUI
import ZenSystem
import ZenCompatibility

@MainActor
struct AppOverview: View {
    @ObservedObject var suite: Suite

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !suite.renamed.isEmpty { nameChanges }
                    HStack {
                        Text("Menu Bar").font(.headline)
                        Spacer()
                        Text("Live preview").font(.caption).foregroundStyle(.secondary)
                    }
                    MenuPreview(suite: suite) {
                        withAnimation { proxy.scrollTo("system", anchor: .bottom) }
                    }.padding(.bottom, 10)
                    HStack {
                        Text("Apps").font(.headline)
                        Spacer()
                        Text("\(suite.active.count) enabled").font(.caption).foregroundStyle(.secondary)
                    }
                    VStack(spacing: 0) {
                        ForEach(suite.available) { app in
                            if app != suite.available.first { Divider().padding(.horizontal, 13) }
                            appRow(app)
                        }
                    }
                    .overviewPanel()
                    ZenHint("Turn on an app to download it. Turning it off keeps your settings and data.")
                    if let message = suite.updateMessage { ZenHint(message) }
                    SystemSection(suite: suite, services: suite.host.services)
                        .padding(.top, 4).id("system")
                }
                .padding(.vertical, 16).padding(.horizontal, 22)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        Divider()
        HStack {
            Toggle("Auto-update apps", isOn: $suite.automatic)
                .toggleStyle(.switch).controlSize(.small)
                .onChange(of: suite.automatic) { _, enabled in
                    if enabled { Task { await suite.checkUpdates(manual: true) } }
                }
            Spacer()
            if suite.checking { ProgressView().controlSize(.small) }
            Button { Task { await suite.checkUpdates(manual: true) } } label: {
                Label("Check for App Updates", systemImage: "arrow.triangle.2.circlepath")
            }.buttonStyle(.plain).disabled(suite.checking || !suite.busy.isEmpty)
            Divider().frame(height: 16).padding(.horizontal, 6)
            Button { NSApp.terminate(nil) } label: { Label("Quit", systemImage: "power") }
                .buttonStyle(.plain).keyboardShortcut("q").accessibilityIdentifier("zen.quit")
        }
        .padding(.horizontal, 22).frame(height: ZenMetrics.footerHeight)
    }

    private func appRow(_ app: Utility) -> some View {
        let pinned = suite.menuIconEnabled(app)
        let installed = suite.added.contains(app)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Button { suite.destination = .app(app) } label: {
                    HStack(spacing: 10) {
                        UtilityIcon(utility: app).frame(width: 45, height: 45)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(app.displayName).font(.headline).lineLimit(1)
                                if !installed && suite.requirement(for: app) == nil {
                                    Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary)
                                        .accessibilityLabel("Download on first use")
                                }
                            }
                            Text(installed ? app.summary : suite.requirement(for: app) ?? app.summary)
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(app.summary)
                Button { suite.setMenuIcon(!pinned, for: app) } label: {
                    Label("Menu Bar", systemImage: pinned ? "checkmark" : "menubar.rectangle")
                        .font(.callout.weight(.medium)).frame(width: 98, height: 27)
                        .foregroundStyle(pinned ? Color.accentColor : .secondary)
                        .background(pinned ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain).disabled(!suite.canChangeIcon(app))
                .accessibilityIdentifier("menuIcon." + app.rawValue)
                .accessibilityLabel("Show \(app.displayName) in menu bar")
                .accessibilityValue(pinned ? "On" : "Off")
                .help(pinned ? "Hide menu bar icon" : "Show menu bar icon")
                Button { suite.destination = .app(app) } label: {
                    Image(systemName: "gearshape").font(.system(size: 16)).foregroundStyle(.secondary)
                        .frame(width: 26, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(app.displayName + " settings")
                .accessibilityIdentifier("settings." + app.rawValue)
                if suite.busy.contains(app) {
                    ProgressView().controlSize(.small).frame(width: 38).accessibilityLabel("Downloading")
                } else {
                    UtilitySwitch(suite: suite, utility: app).frame(width: 38)
                }
            }.frame(minHeight: 64)
            if let error = suite.errors[app] {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
            } else if app == .bar && suite.legacyBarIcon {
                ZenHint("Update BarZen and restart Zen Suite to hide its icon.").padding(.bottom, 8)
            } else if installed, let requirement = suite.requirement(for: app) {
                ZenHint(requirement).padding(.bottom, 8)
            }
        }.padding(.horizontal, 13)
    }

    private var nameChanges: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("App name changes").font(.headline)
            if suite.renamed.contains(.switcher) { Text("SwitchZen replaces AltTabZen.") }
            if suite.renamed.contains(.clipboard) {
                Text("ClipboardZen replaces CmdVZen.")
                ZenHint("Your clipboard history stayed with CmdVZen. Review recording in ClipboardZen → Privacy.")
            }
            ZenHint("Zen Suite kept your app choices and menu shortcuts. Each new app has its own settings.")
            Button("Got It") { suite.dismissNameChanges() }.buttonStyle(.link)
        }.padding(.bottom, 8)
    }
}

@MainActor
private struct SystemSection: View {
    @ObservedObject var suite: Suite
    @ObservedObject var services: ZenServices

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("System").font(.headline)
                Spacer()
                Button("Check for Zen Suite Updates", action: services.checkNow)
                    .buttonStyle(.link).font(.callout)
                    .disabled(services.updates == .unavailable)
                    .accessibilityIdentifier("zen.check")
            }

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    cell {
                        if services.login == .approvalRequired {
                            Button("Approve in Login Items…") { services.setLogin(true) }
                                .accessibilityIdentifier("zen.approveLogin")
                        } else {
                            setting("Launch at login", "person.crop.circle", Binding(
                                get: { services.login == .on }, set: services.setLogin))
                                .accessibilityIdentifier("zen.login")
                        }
                    }
                    Divider().frame(height: 23)
                    cell {
                        setting("Show Zen Suite icon", "menubar.rectangle", Binding(
                            get: { !suite.hideSuite }, set: { suite.hideSuite = !$0; suite.refreshIcons?() }))
                            .accessibilityIdentifier("suite.menuIcon")
                    }
                }
                Divider().padding(.horizontal, 13)
                HStack(spacing: 0) {
                    cell {
                        Label(ZenPermissions.accessibilityName(), systemImage: "accessibility")
                            .font(.body).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button(services.trusted ? "Settings…" : "Enable…") {
                            if !services.isPreview { ZenAccessibility.openSettings() }
                        }.fixedSize().accessibilityIdentifier("zen.accessibility")
                    }
                    Divider().frame(height: 23)
                    cell {
                        setting("Auto-update Zen Suite", "arrow.triangle.2.circlepath", Binding(
                            get: { services.updates == .automatic }, set: services.setAutomaticUpdates))
                            .disabled(services.updates == .unavailable)
                            .accessibilityIdentifier("zen.updates")
                            .help("Check daily and install updates when Zen Suite quits.")
                    }
                }
            }
            .overviewPanel()
            .controlSize(.small)
            if let error = services.loginError {
                Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if !services.trusted {
                ZenHint("Allow window switching, menu bar control and direct paste. Clipboard recording is separate.")
            }
            if suite.hideSuite {
                ZenHint("Open Zen Suite from Finder or Spotlight to return to Settings.")
            }
            if services.updates == .unavailable {
                ZenHint("Zen Suite updates are unavailable in this build.")
            }
        }
        .onAppear { services.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in services.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in services.refresh() }
    }

    private func cell<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) { content() }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .padding(.horizontal, 13)
    }

    private func setting(_ title: String, _ symbol: String, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch)
    }
}

private struct OverviewPanel: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .background(Color.white.opacity(scheme == .dark ? 0.06 : 0.78), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator.opacity(0.6)))
    }
}

private extension View {
    func overviewPanel() -> some View { modifier(OverviewPanel()) }
}

@MainActor
private struct MenuPreview: View {
    @ObservedObject var suite: Suite
    let showSystem: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "apple.logo").accessibilityHidden(true)
            Text("Finder").font(.callout.bold())
            Spacer(minLength: 4)
            ViewThatFits(in: .horizontal) {
                shortcuts.fixedSize()
                ScrollView(.horizontal) { shortcuts }
                    .defaultScrollAnchor(.trailing)
                    .scrollIndicators(.hidden)
            }
            if !suite.hideSuite {
                Button(action: showSystem) {
                    icon("SuiteTemplate", fallback: "square.grid.2x2.fill")
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                }.help("Zen Suite settings").accessibilityLabel("Zen Suite settings")
            }
            Divider().frame(height: 16).overlay(.white.opacity(0.2))
            Image(systemName: "battery.100").accessibilityHidden(true)
            Image(systemName: "wifi").accessibilityHidden(true)
            Text("9:41 AM").font(.callout.weight(.medium)).fixedSize().accessibilityHidden(true)
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .padding(.horizontal, 13).frame(height: 40)
        .background(LinearGradient(colors: [Color(red: 0.28, green: 0.27, blue: 0.41),
                                            Color(red: 0.19, green: 0.22, blue: 0.31)],
                                   startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 10))
    }

    private var shortcuts: some View {
        HStack(spacing: 6) {
            ForEach(suite.previewIcons) { app in
                Button { suite.setMenuIcon(false, for: app) } label: {
                    icon(app.displayName + "Template", fallback: app.symbol)
                }
                .disabled(!suite.canChangeIcon(app))
                .help("Hide \(app.displayName) in the menu bar")
                .accessibilityLabel("Hide " + app.displayName)
            }
        }
    }

    private func icon(_ name: String, fallback: String) -> some View {
        Group {
            if let icon = NSImage(named: name) {
                Image(nsImage: icon).renderingMode(.template).resizable().frame(width: 18, height: 18)
            } else {
                Image(systemName: fallback)
            }
        }.frame(width: 25, height: 26).contentShape(Rectangle())
    }
}
