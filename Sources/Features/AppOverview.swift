import SwiftUI
import ZenUI
import ZenSystem
import ZenCompatibility

@MainActor
struct AppOverview: View {
    @ObservedObject var suite: Suite

    @ObservedObject var services: ZenServices

    private enum Width {
        static let icon: CGFloat = 72
        static let settings: CGFloat = 70
        static let enabled: CGFloat = 58
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Menu Bar").font(.headline).padding(.bottom, 10)
                    MenuPreview(suite: suite) {
                        withAnimation { proxy.scrollTo("general", anchor: .bottom) }
                    }
                    if !services.trusted {
                        AccessNotice(services: services).padding(.top, 14)
                    }
                    if !suite.renamed.isEmpty { nameChanges.padding(.top, 14) }
                    HStack(spacing: 0) {
                        Text("Apps").font(.headline)
                        Spacer()
                        Group {
                            Text("Show Icon").frame(width: Width.icon)
                            Text("Settings").frame(width: Width.settings)
                            Text("Enabled").frame(width: Width.enabled)
                        }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }.padding(.trailing, 14).padding(.top, services.trusted ? 21 : 14).padding(.bottom, 10)
                    VStack(spacing: 0) {
                        ForEach(suite.available) { app in
                            if app != suite.available.first { Divider().padding(.horizontal, 14) }
                            appRow(app)
                        }
                    }
                    .overviewPanel()
                    if suite.lastCheckedApp == nil, let message = suite.updateMessage {
                        ZenHint(message).padding(.top, 6)
                    }
                    GeneralSection(suite: suite, services: services)
                        .padding(.top, services.trusted ? 20 : 14).id("general")
                }
                .padding(.vertical, 19).padding(.horizontal, 22)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func appRow(_ app: Utility) -> some View {
        let installed = suite.added.contains(app)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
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
                            Text(suite.appDescription(app))
                                .font(.callout).foregroundStyle(.secondary)
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(app.summary)
                MenuIconToggle(suite: suite, app: app).frame(width: Width.icon)
                Button { suite.destination = .app(app) } label: {
                    Image(systemName: "gearshape").font(.system(size: 16)).foregroundStyle(.secondary)
                        .frame(width: 26, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(app.displayName + " settings")
                .accessibilityIdentifier("settings." + app.rawValue).frame(width: Width.settings)
                if suite.busy.contains(app) {
                    ProgressView().controlSize(.small).frame(width: Width.enabled).accessibilityLabel("Downloading")
                } else {
                    UtilitySwitch(suite: suite, utility: app).controlSize(.small).frame(width: Width.enabled)
                }
            }.frame(minHeight: services.trusted ? 61 : 52)
            if let error = suite.errors[app] {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
            } else if app == .bar && suite.legacyBarIcon {
                ZenHint("Update BarZen and restart Zen Suite to hide its icon.").padding(.bottom, 8)
            } else if installed, let requirement = suite.requirement(for: app) {
                ZenHint(requirement).padding(.bottom, 8)
            }
        }.padding(.horizontal, 14)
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
struct MenuIconToggle: View {
    @ObservedObject var suite: Suite
    let app: Utility

    var body: some View {
        Toggle("Show \(app.displayName) in menu bar", isOn: Binding(
            get: { suite.menuIconEnabled(app) }, set: { suite.setMenuIcon($0, for: app) }))
            .labelsHidden().toggleStyle(.checkbox).disabled(!suite.canChangeIcon(app))
            .accessibilityIdentifier("menuIcon." + app.rawValue)
            .help(suite.menuIconEnabled(app) ? "Hide menu bar icon" : "Show menu bar icon")
    }
}

@MainActor
private struct AccessNotice: View {
    @ObservedObject var services: ZenServices

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("Allow \(ZenPermissions.accessibilityName()) for Zen Suite").font(.headline)
                Text("Allow Zen Suite to control windows, hide menu bar icons and paste directly.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Open System Settings…") {
                if !services.isPreview { ZenAccessibility.openSettings() }
            }.buttonStyle(.borderedProminent).fixedSize().accessibilityIdentifier("zen.accessibility")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.orange.opacity(0.48)))
    }
}

@MainActor
private struct GeneralSection: View {
    @ObservedObject var suite: Suite
    @ObservedObject var services: ZenServices

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("General").font(.headline)
            VStack(spacing: 0) {
                row("Launch at login", symbol: "person.crop.circle") {
                    if services.login == .approvalRequired {
                        Button("Approve in Login Items…") { services.setLogin(true) }
                            .accessibilityIdentifier("zen.approveLogin")
                    } else {
                        Toggle("Launch at login", isOn: Binding(
                            get: { services.login == .on }, set: services.setLogin))
                            .accessibilityIdentifier("zen.login")
                    }
                }
                Divider()
                row("Show Zen Suite in the menu bar", symbol: "menubar.rectangle") {
                    Toggle("Show Zen Suite in the menu bar", isOn: Binding(
                        get: { !suite.hideSuite }, set: { suite.hideSuite = !$0; suite.refreshIcons?() }))
                        .accessibilityIdentifier("suite.menuIcon")
                }
                if services.trusted {
                    Divider()
                    row(ZenPermissions.accessibilityName(), symbol: "accessibility") {
                        Button {
                            if !services.isPreview { ZenAccessibility.openSettings() }
                        } label: {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            Text("Allowed").font(.callout).foregroundStyle(.secondary)
                        }.buttonStyle(.plain).accessibilityIdentifier("zen.accessibility")
                            .help("Open System Settings")
                    }
                }
                Divider()
                row("Automatically check for Zen Suite updates", symbol: "arrow.triangle.2.circlepath") {
                    Button("Check Now", action: services.checkNow)
                        .buttonStyle(.link).font(.callout).fixedSize().padding(.trailing, 6)
                        .accessibilityLabel("Check for Zen Suite updates").accessibilityIdentifier("zen.check")
                    Toggle("Automatically check for Zen Suite updates", isOn: Binding(
                        get: { suite.checksForHostUpdates }, set: suite.setHostChecks))
                        .accessibilityIdentifier("zen.updates")
                }
                .disabled(services.updates == .unavailable)
            }
            .padding(.horizontal, 14).overviewPanel()
            if let error = services.loginError {
                Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if suite.hideSuite { ZenHint("Open Zen Suite from Finder or Spotlight to return to Settings.") }
            if services.updates == .unavailable { ZenHint("Zen Suite updates are unavailable in this build.") }
        }
    }

    private func row<Controls: View>(_ title: String, symbol: String, @ViewBuilder controls: () -> Controls) -> some View {
        HStack(spacing: 10) {
            if symbol == "menubar.rectangle", let icon = NSImage(named: "SuiteTemplate") {
                Image(nsImage: icon).renderingMode(.template).resizable().frame(width: 17, height: 17)
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            } else {
                Image(systemName: symbol).frame(width: 17).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            Text(title)
            Spacer(minLength: 0)
            controls().labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.frame(minHeight: services.trusted ? 40 : 37)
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
                }.help("Zen Suite general settings").accessibilityLabel("Zen Suite general settings")
            }
            Divider().frame(height: 16).overlay(.white.opacity(0.2))
            Image(systemName: "battery.100").accessibilityHidden(true)
            Image(systemName: "wifi").accessibilityHidden(true)
            Text("9:41 AM").font(.callout.weight(.medium)).fixedSize().accessibilityHidden(true)
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .padding(.horizontal, 13).frame(height: 42)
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
