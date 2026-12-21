import SwiftUI
import ZenUI
import ZenSystem

@MainActor
struct SuiteSettings: View {
    @ObservedObject var suite: Suite
    @ObservedObject private var services: ZenServices

    init(suite: Suite) {
        self.suite = suite
        services = suite.host.services
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                let home = suite.destination == .suite
                Button { suite.destination = .suite } label: {
                    HStack(spacing: 8) {
                        if let icon = NSImage(named: "SuiteTemplate") {
                            Image(nsImage: icon).renderingMode(.template).resizable()
                                .frame(width: 22, height: 22).accessibilityHidden(true)
                        }
                        Text("Zen Suite").font(.headline)
                        Spacer(minLength: 2)
                        Text(suite.host.services.version).font(.caption.monospacedDigit())
                            .foregroundStyle(home ? Color.white.opacity(0.9) : .secondary)
                    }
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 39, alignment: .leading)
                    .foregroundStyle(home ? Color.white : .primary)
                    .background(home ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(home ? .isSelected : [])
                Text("App Settings").font(.caption.bold()).foregroundStyle(.secondary)
                    .padding(.top, 15).padding(.leading, 9)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(suite.available) { app in navigation(app) }
                    }
                }.scrollBounceBehavior(.basedOnSize)
                if !suite.candidates.isEmpty || !suite.ready.isEmpty || suite.downloading != nil {
                    UpdateFooter(suite: suite)
                }
            }
            .padding(12).frame(width: 200).background(.quaternary.opacity(0.55))
            Divider()
            VStack(spacing: 0) {
                switch suite.destination {
                case .suite:
                    AppOverview(suite: suite, services: services)
                case .app(let app):
                    AppSettings(suite: suite, app: app).id(app.id)
                }
            }
            .frame(width: 580)
        }
        .frame(height: 628)
        .onAppear { services.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in services.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in services.refresh() }
        .alert("Restart Zen Suite?", isPresented: $suite.confirmRestart) {
            Button("Cancel", role: .cancel) {}
            Button("Restart & Update") { suite.restartToUpdate() }.disabled(!suite.canRestart)
        } message: {
            let names = suite.myApps.filter(suite.ready.contains).map(\.displayName).joined(separator: ", ")
            Text("Apply downloaded updates to \(names). Enabled apps will reopen.")
        }
    }

    private func navigation(_ app: Utility) -> some View {
        let selected = suite.destination == .app(app)
        let active = suite.active.contains(app)
        let limited = suite.needsAccess(app)
        return HStack(spacing: 0) {
            Button { suite.destination = .app(app) } label: {
                HStack(spacing: 7) {
                    UtilityIcon(utility: app).frame(width: 27, height: 27)
                    Text(app.displayName).fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.9)
                }
                .opacity(active || selected ? 1 : 0.7)
                .frame(maxWidth: .infinity, minHeight: 39, alignment: .leading)
                .padding(.leading, 6).contentShape(Rectangle())
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityValue(limited ? "Accessibility access needed" : active ? "Enabled" : "Off")
            if suite.busy.contains(app) {
                ProgressView().controlSize(.small).frame(width: 32).accessibilityLabel("Downloading " + app.displayName)
            } else if suite.candidates[app] != nil || suite.ready.contains(app) {
                AppUpdateAction(suite: suite, app: app, compact: true)
                    .foregroundStyle(selected ? Color.white : suite.candidates[app] == nil ? .orange : .accentColor)
            } else {
                Circle().fill(limited ? Color.orange : active ? .green : .clear)
                    .overlay(Circle().strokeBorder(active ? Color.clear : .secondary))
                    .frame(width: 8, height: 8).frame(width: 32).accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain).foregroundStyle(selected ? Color.white : .primary)
        .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8))
    }
}

@MainActor
private struct AppUpdateAction: View {
    @ObservedObject var suite: Suite
    let app: Utility
    var compact = false

    var body: some View {
        let download = suite.candidates[app] != nil
        let failed = suite.failedDownloads.contains(app)
        let title = download ? (failed ? "Retry Update" : "Update") : "Restart & Update"
        let action = failed ? title : (suite.candidates[app].map { "Update to " + $0.version } ?? title)
        let name = download ? (failed ? "exclamationmark.circle.fill" : "arrow.down.circle.fill") : "arrow.clockwise.circle.fill"
        let help = download ? "\(title) \(app.displayName)" : "Restart Zen Suite to apply downloaded updates"
        Button {
            if download { Task { await suite.downloadUpdates(only: app) } }
            else { suite.confirmRestart = true }
        } label: {
            if compact {
                Image(systemName: name).font(.system(size: 16, weight: .semibold))
                    .frame(width: 32, height: 33).contentShape(Rectangle())
            } else { Text(action) }
        }
        .disabled(download ? !suite.canDownload(app) : !suite.canRestart)
        .help(help).accessibilityLabel(compact ? help : action)
        .accessibilityIdentifier((compact ? "sidebar.update." : "settings.update.") + app.rawValue)
    }
}

@MainActor
struct AppSettings: View {
    @ObservedObject var suite: Suite
    let app: Utility
    @State var section: ZenSection = .primary

    private var installed: Bool { suite.added.contains(app) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                UtilityIcon(utility: app).frame(width: 40, height: 40).accessibilityHidden(true)
                Text(app.displayName).font(.title2.bold()).lineLimit(1)
                Spacer()
                if installed {
                    UtilitySwitch(suite: suite, utility: app).controlSize(.small)
                }
            }
            .padding(.horizontal, 22).frame(height: 61)
            Divider()
            if let error = suite.errors[app] {
                ZenHint(error).padding(.horizontal, 22).padding(.top, 10)
            }
            if installed {
                settings
                    .zenHostedSystem(selection: $section,
                                     hasUpdate: suite.candidates[app] != nil || suite.ready.contains(app)) {
                        AppSystemSettings(suite: suite, app: app)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                inactive
            }
        }
    }

    @ViewBuilder private var settings: some View {
        if suite.active.contains(app), !suite.stopping.contains(app),
           let view = suite.owner(app).settingsView(for: suite.moduleID(app)) {
            view
        } else {
            // Keep System accessible without loading a disabled plugin or retaining its session.
            ZenSettings(tabs: inactiveTabs, services: suite.host.services, height: 566) { _ in
                inactive
            } footer: { EmptyView() }
            .zenEmbeddedSettings()
            .onAppear {
                if !inactiveTabs.sections.contains(section) { section = .primary }
            }
        }
    }

    // Active plugins always provide their own tabs. An inactive module has no view
    // to query, so mirror the bundled apps' ZenApp.json labels without starting one.
    private var inactiveTabs: ZenTabs {
        switch app {
        case .switcher: return ZenTabs("Switcher", "Window Filters")
        case .bar: return ZenTabs("Layout")
        case .clipboard: return ZenTabs("Clipboard", "Privacy")
        default: return app.repo == "layout-zen" ? ZenTabs("Layouts", "Shortcuts") : ZenTabs("Settings")
        }
    }

    private var inactive: some View {
        VStack(spacing: 8) {
            UtilityIcon(utility: app).frame(width: 76, height: 76).accessibilityHidden(true)
            Text(installed ? app.displayName + " is off" : app.displayName).font(.title3.bold())
            Text(suite.requirement(for: app) ?? (installed ? "Turn it on to use your saved settings." : app.summary))
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            if !installed {
                if suite.busy.contains(app) {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Download & Enable") { suite.retry(app) }
                        .buttonStyle(.borderedProminent).disabled(!suite.canEnable(app))
                        .padding(.top, 6)
                }
            }
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor
private struct AppSystemSettings: View {
    @ObservedObject var suite: Suite
    let app: Utility
    @State private var removing = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("General") {
                    Toggle(isOn: Binding(
                        get: { suite.menuIconEnabled(app) },
                        set: { suite.setMenuIcon($0, for: app) }
                    )) {
                        Label("Show in Menu Bar", systemImage: "menubar.rectangle")
                    }
                    .disabled(!suite.canChangeIcon(app))
                    .accessibilityIdentifier("menuIcon." + app.rawValue)
                    if app == .bar && suite.legacyBarIcon {
                        ZenHint("Update BarZen to hide its icon.")
                    }
                    if suite.needsAccess(app) {
                        ZenHint(suite.appDescription(app) + ". Allow Accessibility in Zen Suite settings.")
                    }
                }
                Section("Updates") {
                    versionRow
                    Toggle(isOn: Binding(
                        get: { suite.automaticUpdates(for: app) },
                        set: { enabled in
                            suite.setAutomaticUpdates(enabled, for: app)
                            if enabled { checkUpdates() }
                        }
                    )) {
                        Label("Automatic Updates", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .accessibilityIdentifier("automatic." + app.rawValue)
                }
            }
            .formStyle(.grouped).toggleStyle(.switch).scrollContentBackground(.hidden)
            Divider()
            HStack {
                Text("Removing the app keeps your settings and data.").foregroundStyle(.secondary)
                Spacer()
                Button("Remove App…") { removing = true }
                    .disabled(!suite.canEnable(app))
                    .accessibilityIdentifier("remove." + app.rawValue)
            }
            .font(.callout).padding(.horizontal, 22).frame(height: 48)
        }
        .confirmationDialog("Remove \(app.displayName)?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove App", role: .destructive) { Task { await suite.remove(app) } }
        } message: { Text("Your settings and data will stay on this Mac.") }
    }

    private var versionRow: some View {
        let receipt = suite.store?.receipt(app)
        let candidate = suite.candidates[app]
        let pending = receipt?.pending
        let checking = suite.checking && suite.lastCheckedApp == app
        return HStack(spacing: 8) {
            Label("Version", systemImage: "arrow.down.circle")
            if let version = receipt?.current?.version {
                Text(version).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 4)
            if suite.downloading == app || checking {
                ProgressView().controlSize(.small)
                Text(suite.downloading == app ? "Downloading…" : "Checking…")
                    .font(.callout).foregroundStyle(.secondary)
            } else if candidate != nil || suite.ready.contains(app) {
                if suite.failedDownloads.contains(app) {
                    Text("Download failed").font(.callout).foregroundStyle(.secondary)
                } else if candidate == nil, let pending {
                    Text(pending.version + " ready to install").font(.callout).foregroundStyle(.secondary)
                }
                AppUpdateAction(suite: suite, app: app).buttonStyle(.borderedProminent).fixedSize()
            } else {
                if let pending {
                    Text(pending.version + " on next enable").font(.callout).foregroundStyle(.secondary)
                } else if suite.lastCheckedApp == app, let message = suite.updateMessage {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
                Button("Check for Updates", action: checkUpdates)
                    .disabled(suite.checking || suite.downloading != nil || suite.busy.contains(app))
                    .accessibilityIdentifier("check." + app.rawValue)
                    .fixedSize()
            }
        }
    }

    private func checkUpdates() {
        Task { await suite.checkUpdates(manual: true, only: app) }
    }
}
