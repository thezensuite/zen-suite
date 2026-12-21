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
                    appHeader(app)
                    Divider()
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

    private func appHeader(_ app: Utility) -> some View {
        HStack(spacing: 10) {
            Button { suite.destination = .suite } label: {
                Image(systemName: "chevron.left").frame(width: 24, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Back to Zen Suite")
            UtilityIcon(utility: app).frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.displayName).font(.title2.bold()).lineLimit(1)
                Text(suite.appDescription(app)).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            UtilitySwitch(suite: suite, utility: app).controlSize(.small)
        }.padding(.horizontal, 22).frame(height: 64)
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

    var body: some View {
        let hasUpdate = suite.candidates[app] != nil || suite.ready.contains(app)
        VStack(spacing: 0) {
            if hasUpdate {
                HStack(spacing: 12) {
                    let pending = suite.candidates[app] == nil
                    Image(systemName: pending ? "arrow.clockwise.circle" : "arrow.down.circle")
                        .font(.title2).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pending ? "Ready to install" : suite.failedDownloads.contains(app) ?
                             "Download failed" : "Update available").font(.headline)
                        if let v = suite.version(app) { Text(v).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if suite.downloading == app { ProgressView().controlSize(.small) }
                    else { AppUpdateAction(suite: suite, app: app).buttonStyle(.borderedProminent) }
                }
                .padding(13).background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
                .padding(.horizontal, 22).padding(.top, 14)
            }
            if suite.added.contains(app) {
                HStack(spacing: 12) {
                    Text("Show in menu bar").foregroundStyle(suite.canChangeIcon(app) ? .primary : .secondary)
                    MenuIconToggle(suite: suite, app: app)
                    Spacer(minLength: 4)
                    Text("Automatic updates")
                    Toggle("Automatic updates", isOn: Binding(
                        get: { suite.automaticUpdates(for: app) },
                        set: { enabled in
                            suite.setAutomaticUpdates(enabled, for: app)
                            if enabled {
                                Task { await suite.checkUpdates(manual: true, only: app) }
                            }
                        }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                        .accessibilityIdentifier("automatic." + app.rawValue)
                }
                .padding(.horizontal, 13).frame(height: 40)
                .background(.quaternary.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
                .padding(.horizontal, 22).padding(.top, 12)
                if app == .bar && suite.legacyBarIcon {
                    ZenHint("Update BarZen to hide its icon.").padding(.top, 6)
                }
            }
            if let error = suite.errors[app] {
                ZenHint(error).padding(.horizontal, 22).padding(.top, 10)
            }
            if suite.active.contains(app), let view = suite.owner(app).settingsView(for: suite.moduleID(app)) {
                view.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer()
                UtilityIcon(utility: app).frame(width: 76, height: 76)
                Text(suite.added.contains(app) ? "This app is off." : "Download this app to start using it.")
                    .foregroundStyle(.secondary).padding(.bottom, 6)
                if let requirement = suite.requirement(for: app) {
                    Text(requirement).foregroundStyle(.secondary).padding(.top, 6)
                }
                if suite.busy.contains(app) {
                    ProgressView().controlSize(.small).padding(.top, 12)
                } else {
                    Button(suite.added.contains(app) ? "Enable " + app.displayName : "Download & Enable") {
                        suite.retry(app)
                    }.buttonStyle(.borderedProminent).disabled(!suite.canEnable(app)).padding(.top, 12)
                }
                Spacer()
            }
            if suite.added.contains(app) {
                Divider()
                HStack {
                    if !hasUpdate, let info = suite.version(app) {
                        Text(info).foregroundStyle(.secondary).font(.callout)
                    }
                    if !hasUpdate {
                        if suite.lastCheckedApp == app, let message = suite.updateMessage {
                            Text(message).font(.caption).foregroundStyle(.secondary)
                        }
                        Button("Check for Updates") {
                            Task { await suite.checkUpdates(manual: true, only: app) }
                        }.buttonStyle(.link).disabled(suite.checking || suite.downloading != nil || suite.busy.contains(app))
                    }
                    Spacer()
                    Button("Remove App…") { removing = true }
                        .disabled(!suite.canEnable(app))
                        .confirmationDialog("Remove \(app.displayName)?", isPresented: $removing, titleVisibility: .visible) {
                            Button("Remove App", role: .destructive) { Task { await suite.remove(app) } }
                        } message: { Text("Your settings and data will stay on this Mac.") }
                }.padding(.horizontal, 22).frame(height: 40)
            }
        }
    }
}
