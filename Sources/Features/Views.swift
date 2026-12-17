import SwiftUI
import ZenUI
import ZenSystem

struct UtilityIcon: View {
    let utility: Utility
    var body: some View {
        if let icon = NSImage(named: utility.rawValue) {
            Image(nsImage: icon).resizable().interpolation(.high)
        } else {
            Image(systemName: utility.symbol).resizable().scaledToFit().padding(5)
        }
    }
}

@MainActor
struct UtilitySwitch: View {
    @ObservedObject var suite: Suite
    let utility: Utility
    var body: some View {
        Toggle(utility.rawValue, isOn: Binding(get: { suite.active.contains(utility) }, set: { on in
            if on { suite.enable(utility) }
            else { Task { await suite.disable(utility) } }
        }))
        .toggleStyle(.switch).labelsHidden().disabled(suite.stopping.contains(utility))
        .accessibilityLabel("Enable " + utility.rawValue)
        .accessibilityIdentifier("enable." + utility.rawValue)
    }
}

@MainActor
struct QuickPanel: View {
    @ObservedObject var suite: Suite
    let open: (Utility) -> Void
    let settings: (Utility?) -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Zen Suite").font(.headline)
                Spacer()
                ZenSettingsButton { settings(nil) }
            }.padding(.horizontal, 6).padding(.bottom, 8)
            Divider()
            ForEach(Utility.allCases) { utility in
                HStack(spacing: 10) {
                    Button {
                        if suite.active.contains(utility) { open(utility) }
                        else { settings(utility) }
                    } label: {
                        HStack(spacing: 10) {
                            UtilityIcon(utility: utility).frame(width: 34, height: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(utility.rawValue).fontWeight(.medium)
                                Text(suite.active.contains(utility) ? utility.action : "Set up…")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(suite.stopping.contains(utility))
                    UtilitySwitch(suite: suite, utility: utility).controlSize(.small)
                }.padding(.vertical, 9)
                if let message = suite.errors[utility] {
                    ZenHint(message).padding(.bottom, 5)
                }
            }
            Divider()
            HStack {
                Text("\(suite.active.count) of \(Utility.allCases.count) enabled").foregroundStyle(.secondary)
                Spacer()
                Button("Quit Zen Suite") { NSApp.terminate(nil) }.buttonStyle(.plain)
            }.font(.callout).padding(.horizontal, 6).padding(.top, 10)
        }.padding(14).frame(width: 310).zenPanelStyle()
    }
}

@MainActor
struct SuiteSettings: View {
    @ObservedObject var suite: Suite
    var initial: ZenSection = .primary

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                navigation(nil)
                Text("Utilities").font(.caption.bold()).foregroundStyle(.secondary)
                    .padding(.top, 14).padding(.leading, 9)
                ForEach(Utility.allCases) { navigation($0) }
                Spacer()
                Text("Zen Suite  \(suite.host.services.version)")
                    .font(.caption).foregroundStyle(.secondary).padding(.leading, 9)
            }.padding(12).frame(width: 174).background(.quaternary.opacity(0.55))
            Divider()
            if let feature = suite.selected {
                VStack(spacing: 0) {
                    HStack {
                        Text(feature.rawValue).font(.title3.bold())
                        Spacer()
                        UtilitySwitch(suite: suite, utility: feature)
                    }.padding(.horizontal, 22).frame(height: 54)
                    Divider()
                    if suite.active.contains(feature), let view = suite.host.settingsView(for: suite.moduleID(feature)) {
                        view.id(feature.id)
                    } else {
                        Spacer()
                        UtilityIcon(utility: feature).frame(width: 76, height: 76)
                        Text(feature.summary).padding(.top, 12)
                        Text(suite.errors[feature] ?? "Uses separate settings from the standalone app.")
                            .foregroundStyle(.secondary).padding(.vertical, 8)
                        Button("Enable " + feature.rawValue) { suite.enable(feature) }
                            .buttonStyle(.borderedProminent).disabled(suite.stopping.contains(feature))
                        Spacer()
                    }
                    Spacer(minLength: 0)
                }.frame(width: ZenMetrics.settingsWidth)
            } else {
                ZenSettings(tabs: ZenTabs("Overview", "Menu Bar"), services: suite.host.services,
                            height: 610, accessibilityHint: "Allow Zen Suite to switch windows, manage menu items and paste directly. Clipboard recording is a separate choice.", initial: initial) { tab in
                    if tab == .primary { overview } else { icons }
                } footer: {
                    Text("\(suite.active.count) of \(Utility.allCases.count) enabled").foregroundStyle(.secondary)
                }
            }
        }.frame(height: 610)
    }

    private func navigation(_ utility: Utility?) -> some View {
        let selected = suite.selected == utility
        return Button {
            suite.selected = utility
        } label: {
            HStack(spacing: 8) {
                if let utility {
                    UtilityIcon(utility: utility).frame(width: 25, height: 25)
                } else {
                    Image(systemName: "square.grid.2x2.fill").frame(width: 25, height: 25)
                }
                Text(utility?.rawValue ?? "Zen Suite").fontWeight(.medium)
                Spacer(minLength: 0)
                if let utility, suite.active.contains(utility) {
                    Circle().fill(selected ? Color.white : Color.green).frame(width: 6, height: 6)
                }
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 8).frame(height: 35)
            .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var overview: some View {
        Form {
            Section {
                ForEach(Utility.allCases) { utility in
                    VStack(alignment: .leading) {
                        HStack(spacing: 10) {
                            UtilityIcon(utility: utility).frame(width: 42, height: 42)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(utility.rawValue).font(.headline)
                                ZenHint(utility.summary)
                                Button("Settings…") { suite.selected = utility }.buttonStyle(.link)
                            }
                            UtilitySwitch(suite: suite, utility: utility)
                        }.padding(.vertical, 5)
                        if let error = suite.errors[utility] {
                            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                    }
                }
            } header: { Text("Your utilities").font(.title2.bold()) }
              footer: { ZenHint("Quit the standalone app before enabling a utility. Settings and clipboard history stay separate.") }
        }
    }

    private var icons: some View {
        Form {
            Section {
                Toggle("Show Zen Suite in the menu bar", isOn: Binding(
                    get: { !suite.hideSuite }, set: { suite.hideSuite = !$0; suite.refreshIcons?() }))
            } footer: { ZenHint("Open Zen Suite from Finder or Spotlight to return to Settings at any time.") }
            Section {
                ForEach([Utility.switcher, .clipboard]) { utility in
                    Toggle(utility.rawValue, isOn: Binding(get: { suite.shortcuts.contains(utility) }, set: { value in
                        if value { suite.shortcuts.insert(utility) } else { suite.shortcuts.remove(utility) }
                        suite.refreshIcons?()
                    }))
                }
            } header: { Text("Extra icons for enabled utilities") }
              footer: { ZenHint("BarZen keeps its own menu bar handle while enabled so you can reach and restore hidden items.") }
        }
    }
}
