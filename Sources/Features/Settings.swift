import SwiftUI
import ZenUI
import ZenSystem

@MainActor
struct SuiteSettings: View {
    @ObservedObject var suite: Suite

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                let home = suite.destination == .suite || suite.destination == .system
                Button { suite.destination = .suite } label: {
                    Label("Zen Suite", systemImage: "square.grid.2x2.fill")
                        .font(.headline).padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 37, alignment: .leading)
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
                UpdateFooter(suite: suite)
            }
            .padding(12).frame(width: 200).background(.quaternary.opacity(0.55))
            Divider()
            VStack(spacing: 0) {
                header
                Divider()
                switch suite.destination {
                case .suite: AppOverview(suite: suite)
                case .system: SystemPage(suite: suite, services: suite.host.services)
                case .app(let app): AppSettings(suite: suite, app: app).id(app.id)
                }
            }
            .frame(width: 580)
        }
        .frame(height: 628)
        .alert("Restart Zen Suite?", isPresented: $suite.confirmRestart) {
            Button("Cancel", role: .cancel) {}
            Button("Restart & Update") { suite.restartToUpdate() }.disabled(!suite.canRestart)
        } message: {
            let names = suite.myApps.filter(suite.ready.contains).map(\.displayName).joined(separator: ", ")
            Text("Apply downloaded updates to \(names). Enabled apps will reopen.")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if suite.destination != .suite {
                Button { suite.destination = .suite } label: {
                    Image(systemName: "chevron.left").frame(width: 24, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Back to My Apps")
            }
            switch suite.destination {
            case .suite:
                Text("My Apps").font(.title2.bold())
                Spacer()
                Button { suite.destination = .system } label: {
                    Label("System", systemImage: "slider.horizontal.3")
                }
            case .system:
                Text("System").font(.title2.bold())
                Spacer()
            case .app(let app):
                UtilityIcon(utility: app).frame(width: 42, height: 42)
                Text(app.displayName).font(.title2.bold())
                Spacer()
                UtilitySwitch(suite: suite, utility: app)
            }
        }.padding(.horizontal, 22).frame(height: 64)
    }

    private func navigation(_ app: Utility) -> some View {
        let selected = suite.destination == .app(app)
        let active = suite.active.contains(app)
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
            .accessibilityValue(active ? "Enabled" : "Off")
            if suite.busy.contains(app) {
                ProgressView().controlSize(.small).frame(width: 32).accessibilityLabel("Downloading " + app.displayName)
            } else if suite.candidates[app] != nil || suite.ready.contains(app) {
                AppUpdateAction(suite: suite, app: app, compact: true)
                    .foregroundStyle(selected ? Color.white : Color.accentColor)
            } else {
                Circle().fill(active ? (selected ? Color.white : .green) : Color.clear)
                    .overlay(Circle().strokeBorder(active ? Color.clear : .secondary))
                    .frame(width: 6, height: 6).frame(width: 32).accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain).foregroundStyle(selected ? Color.white : .primary)
        .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8))
    }
}

@MainActor
private struct SystemPage: View {
    @ObservedObject var suite: Suite
    @ObservedObject var services: ZenServices

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Show Zen Suite in the menu bar", isOn: Binding(
                    get: { !suite.hideSuite }, set: { suite.hideSuite = !$0; suite.refreshIcons?() }))
                ZenHint("Open Zen Suite from Finder or Spotlight to return to Settings.")
            }.padding(.horizontal, 22).padding(.top, 18)
            ZenSystemSettings(services: services, accessibilityHint:
                "Allow Zen Suite to switch windows, manage menu items and paste directly. Clipboard recording is a separate choice.")
                .formStyle(.grouped).scrollContentBackground(.hidden)
            Divider()
            HStack {
                Text("Zen Suite").foregroundStyle(.secondary)
                Spacer()
                Button { NSApp.terminate(nil) } label: { Label("Quit", systemImage: "power") }
                    .buttonStyle(.plain).keyboardShortcut("q").accessibilityIdentifier("zen.quit")
            }.padding(.horizontal, 22).frame(height: ZenMetrics.footerHeight)
        }
        .toggleStyle(.switch)
        .onAppear { services.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in services.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in services.refresh() }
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
        let name = download ? (failed ? "exclamationmark.circle" : "arrow.down.circle") : "arrow.clockwise.circle"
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
                .padding(13).background(.quaternary, in: RoundedRectangle(cornerRadius: 11))
                .padding(.horizontal, 22).padding(.top, 14)
            }
            if suite.active.contains(app) {
                HStack {
                    Label("Show icon in menu bar", systemImage: "menubar.rectangle")
                    Spacer()
                    if app == .bar && suite.legacyBarIcon {
                        Text("Update BarZen to hide its icon.").font(.caption)
                    }
                    Toggle("Show icon in menu bar", isOn: Binding(
                        get: { suite.menuIconEnabled(app) }, set: { suite.setMenuIcon($0, for: app) }))
                        .labelsHidden().toggleStyle(.switch).disabled(!suite.canChangeIcon(app))
                }
                .padding(.horizontal, 13).frame(height: 40)
                .background(.quaternary.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
                .padding(.horizontal, 22).padding(.top, 12)
            }
            if let error = suite.errors[app] {
                ZenHint(error).padding(.horizontal, 22).padding(.top, 10)
            }
            if suite.active.contains(app), let view = suite.owner(app).settingsView(for: suite.moduleID(app)) {
                view.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer()
                UtilityIcon(utility: app).frame(width: 76, height: 76)
                Text(app.summary).multilineTextAlignment(.center).padding(.horizontal, 24)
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
