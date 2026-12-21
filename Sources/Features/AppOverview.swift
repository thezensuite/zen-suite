import SwiftUI
import ZenUI

@MainActor
struct AppOverview: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var suite: Suite

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if !suite.renamed.isEmpty { nameChanges }
                HStack {
                    Text("Menu Bar").font(.headline)
                    Spacer()
                    Text("Live preview").font(.caption).foregroundStyle(.secondary)
                }
                MenuPreview(suite: suite).padding(.bottom, 10)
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
                .background(Color.white.opacity(scheme == .dark ? 0.06 : 0.78), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator.opacity(0.6)))
                ZenHint("Turn on an app to download it. Turning it off keeps your settings and data.")
                if let message = suite.updateMessage { ZenHint(message) }
            }
            .padding(.vertical, 18).padding(.horizontal, 22)
        }
        .scrollBounceBehavior(.basedOnSize)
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
                Label("Check for Updates", systemImage: "arrow.triangle.2.circlepath")
            }.buttonStyle(.plain).disabled(suite.checking || !suite.busy.isEmpty)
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
private struct MenuPreview: View {
    @ObservedObject var suite: Suite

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
                Button { suite.destination = .system } label: {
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
