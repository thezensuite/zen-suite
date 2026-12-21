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
        let name = download ? (failed ? "exclamationmark.circle.fill" : "arrow.down.circle.fill") : "arrow.clockwise.circle.fill"
        let help = download ? "\(title) \(app.displayName)" : "Restart Zen Suite to apply downloaded updates"
        Button {
            if download { Task { await suite.downloadUpdates(only: app) } }
            else { suite.confirmRestart = true }
        } label: {
            if compact {
                Image(systemName: name).font(.system(size: 16, weight: .semibold))
                    .frame(width: 32, height: 33).contentShape(Rectangle())
            } else { Text(title) }
        }
        .disabled(download ? !suite.canDownload(app) : !suite.canRestart)
        .help(help).accessibilityLabel(help)
        .accessibilityIdentifier((compact ? "sidebar.update." : "settings.update.") + app.rawValue)
    }
}

@MainActor
private struct AppSettings: View {
    @ObservedObject var suite: Suite
    let app: Utility
    @State private var removing = false

    private var installed: Bool { suite.added.contains(app) }
    private var updating: Bool { suite.downloading == app }
    private var hasUpdate: Bool { suite.candidates[app] != nil || suite.ready.contains(app) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let error = suite.errors[app] {
                ZenHint(error).padding(.horizontal, 22).padding(.top, 10)
            }
            if suite.active.contains(app), !suite.stopping.contains(app),
               let view = suite.owner(app).settingsView(for: suite.moduleID(app)) {
                view.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                inactive
            }
        }
        .confirmationDialog("Remove \(app.displayName)?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove App", role: .destructive) { Task { await suite.remove(app) } }
        } message: { Text("Your settings and data will stay on this Mac.") }
    }

    private var header: some View {
        HStack(spacing: 12) {
            UtilityIcon(utility: app).frame(width: 42, height: 42).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.displayName).font(.title2.bold()).lineLimit(1)
                if let status {
                    Text(status).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }.layoutPriority(1)
            Spacer(minLength: 0)
            if installed {
                if updating || suite.busy.contains(app) {
                    ProgressView().controlSize(.small).accessibilityLabel("Downloading")
                } else if hasUpdate {
                    AppUpdateAction(suite: suite, app: app).buttonStyle(.borderedProminent).fixedSize()
                }
                options
                Divider().frame(height: 18)
                UtilitySwitch(suite: suite, utility: app).controlSize(.small)
            }
        }
        .padding(.horizontal, 22).frame(minHeight: 70)
    }

    private var status: String? {
        guard installed else { return nil }
        if updating { return "Downloading update…" }
        if suite.failedDownloads.contains(app) { return "Download failed" }
        if suite.checking && suite.lastCheckedApp == app { return "Checking for updates…" }
        if !hasUpdate, suite.lastCheckedApp == app, let message = suite.updateMessage {
            return [suite.version(app), message].compactMap { $0 }.joined(separator: " · ")
        }
        if suite.needsAccess(app) && !hasUpdate { return suite.appDescription(app) }
        return suite.version(app)
    }

    private var options: some View {
        Menu {
            Toggle("Show in Menu Bar", isOn: Binding(
                get: { suite.menuIconEnabled(app) }, set: { suite.setMenuIcon($0, for: app) }))
                .disabled(!suite.canChangeIcon(app))
                .accessibilityIdentifier("menuIcon." + app.rawValue)
            if app == .bar && suite.legacyBarIcon { Text("Update BarZen to hide its icon.") }
            Divider()
            Toggle("Automatic Updates", isOn: Binding(
                get: { suite.automaticUpdates(for: app) },
                set: { enabled in
                    suite.setAutomaticUpdates(enabled, for: app)
                    if enabled { Task { await suite.checkUpdates(manual: true, only: app) } }
                }))
                .accessibilityIdentifier("automatic." + app.rawValue)
            Button("Check for Updates") {
                Task { await suite.checkUpdates(manual: true, only: app) }
            }
            .disabled(suite.checking || suite.downloading != nil || suite.busy.contains(app))
            Divider()
            Button("Remove App…", role: .destructive) { removing = true }
                .disabled(!suite.canEnable(app))
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 17))
                .frame(width: 26, height: 30).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("More options").accessibilityLabel(app.displayName + " options")
        .accessibilityIdentifier("options." + app.rawValue)
    }

    private var inactive: some View {
        VStack(spacing: 8) {
            UtilityIcon(utility: app).frame(width: 76, height: 76).accessibilityHidden(true)
            Text(installed ? app.displayName + " is off" : app.displayName).font(.title3.bold())
            Text(suite.requirement(for: app) ?? (installed ? "Turn it on to access its settings." : app.summary))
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
