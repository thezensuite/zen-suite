import SwiftUI
import ZenUI
import ZenSystem

struct UtilityIcon: View {
    let utility: Utility
    var body: some View {
        if let icon = NSImage(named: utility.displayName) {
            Image(nsImage: icon).resizable().interpolation(.high)
        } else if !Utility.allCases.contains(utility) {
            AsyncImage(url: URL(string: "https://thezensuite.com/assets/\(utility.repo)-icon.png")) { phase in
                if let image = phase.image { image.resizable().interpolation(.high) }
                else { Image(systemName: utility.symbol).resizable().scaledToFit().padding(5) }
            }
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
        Toggle(utility.displayName, isOn: Binding(get: { suite.active.contains(utility) }, set: { on in
            if on { suite.retry(utility) }
            else { Task { await suite.disable(utility) } }
        }))
        .toggleStyle(.switch).labelsHidden().disabled(suite.stopping.contains(utility) || suite.busy.contains(utility))
        .accessibilityLabel("Enable " + utility.displayName)
        .accessibilityIdentifier("enable." + utility.rawValue)
    }
}

@MainActor
struct QuickPanel: View {
    @ObservedObject var suite: Suite
    let open: (Utility) -> Void
    let settings: (Destination?) -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Zen Suite").font(.headline)
                Spacer()
                ZenSettingsButton { settings(nil) }
            }.padding(.horizontal, 6).padding(.bottom, 8)
            Divider()
            if suite.added.isEmpty {
                VStack(spacing: 9) {
                    Text("Choose the apps you want to use.").foregroundStyle(.secondary)
                    Button("Add Apps…") { settings(.discover) }.buttonStyle(.borderedProminent)
                }.padding(.vertical, 20)
            }
            ForEach(suite.myApps) { utility in
                HStack(spacing: 10) {
                    Button {
                        if suite.active.contains(utility) { open(utility) }
                        else { settings(.app(utility)) }
                    } label: {
                        HStack(spacing: 10) {
                            UtilityIcon(utility: utility).frame(width: 34, height: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(utility.displayName).fontWeight(.medium)
                                Text(suite.active.contains(utility) ? utility.action : "Off")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(suite.stopping.contains(utility) || suite.busy.contains(utility))
                    UtilitySwitch(suite: suite, utility: utility).controlSize(.small)
                }.padding(.vertical, 9)
                if let message = suite.errors[utility] {
                    ZenHint(message).padding(.bottom, 5)
                }
            }
            Divider()
            HStack {
                if !suite.added.isEmpty && suite.canAdd {
                    Button { settings(.discover) } label: { Label("Add Apps…", systemImage: "plus") }
                        .buttonStyle(.plain)
                } else if !suite.added.isEmpty {
                    Text("\(suite.active.count) running").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Quit Zen Suite") { NSApp.terminate(nil) }.buttonStyle(.plain)
            }.font(.callout).padding(.horizontal, 6).padding(.top, 10)
        }.padding(14).frame(width: 310).zenPanelStyle()
    }
}

@MainActor
private struct UpdateFooter: View {
    @ObservedObject var suite: Suite

    var body: some View {
        let available = suite.myApps.filter { suite.candidates[$0] != nil }
        let ready = suite.myApps.filter(suite.ready.contains)
        VStack(spacing: 9) {
            Divider()
            HStack(spacing: 6) {
                if let icon = NSImage(named: "SuiteTemplate") {
                    Image(nsImage: icon).renderingMode(.template).resizable()
                        .frame(width: 18, height: 18).accessibilityHidden(true)
                }
                Text("Zen Suite").font(.callout.weight(.semibold))
                Spacer(minLength: 0)
                Text(suite.host.services.version).font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 5)
            .accessibilityElement(children: .combine)

            if let app = suite.downloading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(app.displayName).lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Downloading \(app.displayName)")
            } else {
                if !available.isEmpty {
                    let retry = !suite.failedDownloads.isEmpty
                    let label = available.count == 1 ? "Update App" : "Update \(available.count) Apps"
                    action(retry ? "Retry Update" : label,
                           symbol: retry ? "exclamationmark.circle" : "arrow.down.circle",
                           apps: available) {
                        Task { await suite.downloadUpdates() }
                    }
                    .disabled(suite.checking || !suite.busy.isEmpty || !suite.stopping.isEmpty)
                }
                if !ready.isEmpty {
                    action("Restart & Update", symbol: "arrow.clockwise", apps: ready,
                           hint: "Restart Zen Suite to update", prominent: available.isEmpty) {
                        suite.restartToUpdate()
                    }
                    .disabled(!suite.canRestart)
                    if suite.restartFailed {
                        Text("Quit and reopen Zen Suite to finish.").font(.caption)
                    }
                }
            }
        }
    }

    private func action(_ title: String, symbol: String, apps: [Utility],
                        hint: String = "Update", prominent: Bool = true,
                        perform: @escaping () -> Void) -> some View {
        let description = hint + " " + apps.map(\.displayName).joined(separator: ", ")
        return Button(action: perform) {
            HStack(spacing: 6) {
                Image(systemName: symbol).accessibilityHidden(true)
                Text(title).lineLimit(1).minimumScaleFactor(0.9)
            }
        }
        .buttonStyle(UpdateButtonStyle(prominent: prominent))
        .help(description)
        .accessibilityHint(description)
    }

    private struct UpdateButtonStyle: ButtonStyle {
        @Environment(\.isEnabled) private var enabled
        let prominent: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.callout.weight(.semibold))
                .foregroundStyle(prominent ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(prominent ? Color.accentColor : Color.primary.opacity(0.1))
                        .brightness(prominent ? -0.08 : 0)
                }
                .contentShape(Rectangle())
                .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
        }
    }
}

@MainActor
struct SuiteSettings: View {
    @ObservedObject var suite: Suite
    var initial: ZenSection = .primary

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                navigation(.suite, "Zen Suite", "square.grid.2x2.fill")
                navigation(.discover, "Discover", "safari")
                if !suite.added.isEmpty {
                    Text("My Apps").font(.caption.bold()).foregroundStyle(.secondary)
                        .padding(.top, 14).padding(.leading, 9)
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(suite.myApps) { navigation(.app($0), $0.displayName, $0.symbol) }
                        }
                    }.scrollBounceBehavior(.basedOnSize)
                } else {
                    Spacer()
                }
                UpdateFooter(suite: suite)
            }.padding(12).frame(width: 174).background(.quaternary.opacity(0.55))
            Divider()
            switch suite.destination {
            case .discover:
                discover.task { await suite.refreshRegistry() }
            case .app(let feature):
                VStack(spacing: 0) {
                    HStack {
                        Text(feature.displayName).font(.title3.bold())
                        Spacer()
                        UtilitySwitch(suite: suite, utility: feature)
                    }.padding(.horizontal, 22).frame(height: 54)
                    Divider()
                    if suite.active.contains(feature), let view = suite.owner(feature).settingsView(for: suite.moduleID(feature)) {
                        view.id(feature.id)
                    } else {
                        Spacer()
                        UtilityIcon(utility: feature).frame(width: 76, height: 76)
                        Text(feature.summary).padding(.top, 12)
                        Text(suite.errors[feature] ?? "Uses separate settings from the standalone app.")
                            .foregroundStyle(.secondary).padding(.vertical, 8)
                        Button("Enable " + feature.displayName) { suite.retry(feature) }
                            .buttonStyle(.borderedProminent).disabled(suite.stopping.contains(feature))
                        Spacer()
                    }
                    Spacer(minLength: 0)
                }.frame(width: ZenMetrics.settingsWidth)
            case .suite:
                ZenSettings(tabs: ZenTabs("My Apps", "Menu Bar"), services: suite.host.services,
                            height: 610, accessibilityHint: "Allow Zen Suite to switch windows, manage menu items and paste directly. Clipboard recording is a separate choice.", initial: initial) { tab in
                    if tab == .primary { overview } else { icons }
                } footer: {
                    Text("\(suite.active.count) running").foregroundStyle(.secondary)
                }
            }
        }.frame(height: 610)
    }

    private func navigation(_ page: Destination, _ title: String, _ symbol: String) -> some View {
        let selected = suite.destination == page
        return Button {
            suite.destination = page
        } label: {
            HStack(spacing: 8) {
                if case .app(let utility) = page {
                    UtilityIcon(utility: utility).frame(width: 25, height: 25)
                } else {
                    Image(systemName: symbol).frame(width: 25, height: 25)
                }
                Text(title).fontWeight(.medium).lineLimit(1).allowsTightening(true).minimumScaleFactor(0.9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if case .app(let utility) = page, suite.active.contains(utility) {
                    Circle().fill(selected ? Color.white : Color.green).frame(width: 6, height: 6)
                }
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 8).frame(height: 35)
            .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var discover: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Discover").font(.largeTitle.bold())
                Text("Download only the apps you use.").foregroundStyle(.secondary)
            }.padding(.horizontal, 22).padding(.top, 24)
            Form {
                Section {
                    ForEach(suite.available) { utility in
                        VStack(alignment: .leading) {
                            HStack(spacing: 12) {
                                UtilityIcon(utility: utility).frame(width: 50, height: 50)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(utility.displayName).font(.headline)
                                    ZenHint(utility.summary)
                                }
                                Spacer(minLength: 0)
                                if let requirement = suite.requirement(for: utility) {
                                    Text(requirement).font(.callout).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .accessibilityLabel("\(utility.displayName), \(requirement)")
                                } else if suite.busy.contains(utility) {
                                    ProgressView().controlSize(.small).accessibilityLabel("Downloading")
                                } else if suite.errors[utility] != nil && !suite.active.contains(utility) {
                                    Button("Retry") { suite.retry(utility) }
                                } else if suite.added.contains(utility) {
                                    Label("Added", systemImage: "checkmark").foregroundStyle(.secondary)
                                } else {
                                    Button { suite.add(utility) } label: {
                                        Label("Add", systemImage: "plus").frame(minWidth: 48)
                                    }.buttonStyle(.borderedProminent)
                                        .accessibilityLabel("Add " + utility.displayName)
                                        .accessibilityIdentifier("add." + utility.rawValue)
                                }
                            }.padding(.vertical, 9)
                            problem(utility)
                        }
                    }
                } footer: {
                    ZenHint("Quit the standalone app before adding it here. Its settings and data stay separate.")
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
            Divider()
            HStack {
                Text("\(suite.added.count) of \(suite.available.count) added").foregroundStyle(.secondary)
                Spacer()
                Button("My Apps") { suite.destination = .suite }
                    .disabled(suite.added.isEmpty)
            }.padding(.horizontal, ZenMetrics.contentInset).frame(height: ZenMetrics.footerHeight)
        }.frame(width: ZenMetrics.settingsWidth)
    }

    @ViewBuilder
    private func problem(_ utility: Utility) -> some View {
        if let error = suite.errors[utility] {
            Label(error, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var overview: some View {
        Form {
            if !suite.renamed.isEmpty {
                Section("App name changes") {
                    VStack(alignment: .leading, spacing: 6) {
                        if suite.renamed.contains(.switcher) {
                            Text("SwitchZen replaces AltTabZen.")
                        }
                        if suite.renamed.contains(.clipboard) {
                            Text("ClipboardZen replaces CmdVZen.")
                            ZenHint("Your clipboard history stayed with CmdVZen. Review recording in ClipboardZen → Privacy.")
                        }
                        ZenHint("Zen Suite kept your app choices and menu shortcuts. Each new app has its own settings.")
                        Button("Got It") { suite.dismissNameChanges() }.buttonStyle(.link)
                    }
                }
            }
            Section {
                if suite.added.isEmpty {
                    Text("Add your first app from Discover.").foregroundStyle(.secondary)
                }
                ForEach(suite.myApps) { utility in
                    VStack(alignment: .leading) {
                        HStack(spacing: 10) {
                            UtilityIcon(utility: utility).frame(width: 42, height: 42)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(utility.displayName).font(.headline)
                                if let version = suite.version(utility) {
                                    Text(version).font(.caption).foregroundStyle(.secondary)
                                }
                                if let requirement = suite.requirement(for: utility) {
                                    Text(requirement).font(.caption).foregroundStyle(.secondary)
                                }
                                Button("Settings…") { suite.destination = .app(utility) }.buttonStyle(.link)
                            }
                            Spacer()
                            UtilitySwitch(suite: suite, utility: utility)
                            Menu {
                                Button("Remove from My Apps") { Task { await suite.remove(utility) } }
                            } label: {
                                Image(systemName: "ellipsis.circle").font(.title3)
                            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                .disabled(suite.stopping.contains(utility) || suite.busy.contains(utility))
                                .accessibilityLabel(utility.displayName + " options")
                        }.padding(.vertical, 5)
                        problem(utility)
                    }
                }
                if suite.canAdd {
                    Button { suite.destination = .discover } label: {
                        Label("Add Apps…", systemImage: "plus")
                    }.buttonStyle(.link)
                }
            } footer: {
                if !suite.added.isEmpty {
                    ZenHint("Turning an app off keeps it here. Removing it stops the app and keeps its settings and data.")
                }
            }
            if !suite.added.isEmpty {
                Section {
                    Toggle("Automatically update apps", isOn: $suite.automatic)
                    HStack {
                        Button("Check for Updates") { Task { await suite.checkUpdates(manual: true) } }
                            .disabled(suite.checking || !suite.busy.isEmpty)
                        if suite.checking { ProgressView().controlSize(.small) }
                    }
                } footer: {
                    if let message = suite.updateMessage {
                        ZenHint(message)
                    } else if suite.candidates.isEmpty && suite.ready.isEmpty {
                        ZenHint("Updates take effect the next time you open Zen Suite.")
                    }
                }
            }
        }
    }

    private var icons: some View {
        Form {
            Section {
                Toggle("Show Zen Suite in the menu bar", isOn: Binding(
                    get: { !suite.hideSuite }, set: { suite.hideSuite = !$0; suite.refreshIcons?() }))
            } footer: { ZenHint("Open Zen Suite from Finder or Spotlight to return to Settings at any time.") }
            if !suite.added.isEmpty {
                Section {
                    ForEach(suite.myApps) { utility in
                        if utility == .bar && suite.legacyBarIcon {
                            Toggle(utility.displayName, isOn: .constant(true)).disabled(true)
                            ZenHint("Update BarZen and restart Zen Suite to hide its icon.")
                        } else {
                            Toggle(utility.displayName, isOn: Binding(get: { suite.shortcuts.contains(utility) }, set: { value in
                                if value { suite.shortcuts.insert(utility) } else { suite.shortcuts.remove(utility) }
                                suite.refreshIcons?()
                            }))
                        }
                    }
                } header: { Text("Extra icons for enabled apps") }
            }
        }
    }
}
