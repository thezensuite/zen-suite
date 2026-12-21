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
        .toggleStyle(.switch).labelsHidden().disabled(!suite.canEnable(utility))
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
                    Button("Manage Apps…") { settings(.suite) }.buttonStyle(.borderedProminent)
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
                    Button { settings(.suite) } label: { Label("Manage Apps…", systemImage: "plus") }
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
struct UpdateFooter: View {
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
                        suite.confirmRestart = true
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
