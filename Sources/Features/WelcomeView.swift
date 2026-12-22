import SwiftUI
import ZenSystem

@MainActor
struct WelcomeView: View {
    @ObservedObject var model: Onboarding
    @ObservedObject var suite: Suite
    @ObservedObject var services: ZenServices
    let artwork: SetupArtwork
    let still: NSImage?
    let finish: () -> Void

    init(_ model: Onboarding, artwork: SetupArtwork = .bundled, still: NSImage? = nil,
         finish: @escaping () -> Void) {
        self.model = model
        suite = model.suite
        services = model.suite.host.services
        self.artwork = artwork
        self.still = still
        self.finish = finish
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch model.page {
                case .welcome: introduction
                case .app(let app): setup(app)
                case .review: review
                case .access: access
                case .installing(let app):
                    VStack(spacing: 22) {
                        icon(app, 72)
                        title("Setting up \(app.rawValue)…")
                        ProgressView()
                    }
                case .failures: failures
                case .done: done
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            controls.frame(height: 66).padding(.horizontal, 23)
        }
        .frame(width: 772, height: 610)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            services.refresh()
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 30, weight: .bold)).accessibilityAddTraits(.isHeader)
    }

    private func icon(_ app: SetupApp, _ size: CGFloat = 32) -> some View {
        artwork.icon(app).resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true)
    }

    private var introduction: some View {
        VStack(spacing: 16) {
            ZStack {
                ForEach([-9.0, 14.0], id: \.self) { angle in
                    Ellipse().stroke(.blue.opacity(0.15)).frame(width: 400, height: 145)
                        .rotationEffect(.degrees(angle))
                }
                artwork.mascot.resizable().scaledToFit().frame(width: 184, height: 184)
                    .shadow(color: .indigo.opacity(0.13), radius: 15, y: 12)
                ForEach(SetupApp.allCases, id: \.self) { app in
                    let point = orbit(app)
                    icon(app, 54).rotationEffect(.degrees(point.x > 0 ? 8 : -8))
                        .shadow(color: .black.opacity(0.15), radius: 5, y: 4)
                        .offset(x: point.x, y: point.y)
                }
            }.frame(height: 225).accessibilityHidden(true)
            Text("Welcome to Zen Suite").font(.system(size: 39, weight: .bold))
            Text("Five small ways to make your Mac feel like yours.\nChoose what to turn on, one at a time.")
                .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text("Only the apps you choose will be downloaded.").foregroundStyle(.secondary).padding(.top, 7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RadialGradient(colors: [.blue.opacity(0.14), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.35), startRadius: 10, endRadius: 340))
    }

    private func orbit(_ app: SetupApp) -> CGPoint {
        switch app {
        case .shelf: CGPoint(x: -163, y: -48)
        case .switcher: CGPoint(x: -110, y: 74)
        case .layout: CGPoint(x: 134, y: -80)
        case .bar: CGPoint(x: 194, y: 24)
        case .clipboard: CGPoint(x: 90, y: 83)
        }
    }

    private func setup(_ app: SetupApp) -> some View {
        VStack(spacing: 0) {
            HStack { icon(app); Text(app.rawValue).font(.headline) }.padding(.bottom, 6)
            title(app.title).padding(.bottom, 16)
            SetupPreview(app: app, artwork: artwork, still: still).id(app)
            if let requirement = suite.setupRequirement(app) {
                Text(requirement).foregroundStyle(.secondary).padding(.top, 24)
            } else {
                preferences(app).padding(.top, 13)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 12)
        .frame(width: 532)
        .overlay(alignment: .topTrailing) {
            if !model.editing, let index = SetupApp.allCases.firstIndex(of: app) {
                Text("\(index + 1) of \(SetupApp.allCases.count)").foregroundStyle(.secondary)
                    .font(.callout).offset(x: 96, y: 12)
            }
        }
    }

    @ViewBuilder private func preferences(_ app: SetupApp) -> some View {
        VStack(spacing: 0) {
            switch app {
            case .shelf: option("Show file names", $model.choices.names)
            case .switcher: option("Replace macOS ⌘Tab", $model.choices.commandTab)
            case .layout: option("Drag windows to snap", $model.choices.drag)
            case .bar: option("Show a separate BarZen icon", $model.choices.barIcon)
            case .clipboard:
                option("Save clipboard history", $model.choices.history)
                if model.choices.history {
                    Divider()
                    HStack {
                        Picker("Keep for", selection: $model.choices.days) {
                            ForEach([1, 7, 14, 30, 90], id: \.self) { day in
                                Text(day == 1 ? "1 day" : "\(day) days").tag(day)
                            }
                        }.fixedSize()
                        Spacer()
                        Toggle("Ignore sensitive content", isOn: $model.choices.ignoreSensitive)
                    }.frame(height: 39)
                }
            }
        }.padding(.horizontal, 15).background(.background, in: RoundedRectangle(cornerRadius: 12))
        Group {
            switch app {
            case .shelf: Text("Your original files stay in place.")
            case .switcher: Text("Use ⌃⌥Tab by default. Window search needs Accessibility.")
            case .layout: Text("Needs Accessibility to move windows.")
            case .bar: Text("Nothing is hidden until you choose icons.")
            case .clipboard:
                Text(model.choices.history ? "Copies stay on this Mac. Sensitive content detection can miss items."
                     : "History stays on this Mac. Recording starts only if you opt in.")
            }
        }.font(.callout).foregroundStyle(.secondary).padding(.top, 7)
    }

    private func option(_ text: String, _ value: Binding<Bool>) -> some View {
        HStack {
            Text(text)
            Spacer()
            Toggle(text, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.frame(height: 40)
    }

    private func row(_ app: SetupApp, _ detail: String) -> some View {
        HStack(spacing: 10) {
            icon(app, 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.rawValue).fontWeight(.semibold)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }.frame(minHeight: 47)
    }

    private var review: some View {
        VStack(spacing: 12) {
            title("Ready to set up your Mac?")
            Text("You can change these choices later in Settings.").foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(SetupApp.allCases) { app in
                    let selected = model.selected.contains(app)
                    HStack {
                        row(app, suite.setupRequirement(app) ?? (selected ? model.choices.summary(app) : "Off"))
                        Button(selected ? "Edit" : "Set Up") { model.edit(app) }
                            .buttonStyle(.link).disabled(suite.setupRequirement(app) != nil && !selected)
                    }
                    if app != .clipboard { Divider() }
                }
            }.padding(.horizontal, 15).background(.background, in: RoundedRectangle(cornerRadius: 12))
            VStack(spacing: 0) {
                option("Launch Zen Suite at login", $model.login).disabled(services.login == .approvalRequired)
                Divider()
                option("Check for Zen Suite updates", $model.updates).disabled(services.updates == .unavailable)
            }.padding(.horizontal, 15).background(.background, in: RoundedRectangle(cornerRadius: 12))
        }.frame(width: 532)
    }

    private var access: some View {
        VStack(spacing: 14) {
            Image(systemName: "accessibility").font(.system(size: 56)).foregroundStyle(Color.accentColor)
            title(services.trusted ? "Accessibility allowed" : "Allow Accessibility")
            Text("Zen Suite shares this permission across the apps you choose.").foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(model.accessApps) { app in
                    row(app, app == .switcher && !model.choices.commandTab ? "Search window titles" : app.accessReason)
                }
            }.padding(.horizontal, 15).background(.background, in: RoundedRectangle(cornerRadius: 12))
            if !services.trusted {
                Text("Turn on Zen Suite in System Settings, then come back here.").fontWeight(.medium)
                Text(model.accessFallback)
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }.frame(width: 532)
    }

    private var failures: some View {
        VStack(spacing: 10) {
            title("Some apps couldn’t start")
            Text("Retry only these apps or finish setting up the rest.").foregroundStyle(.secondary)
            ForEach(model.ordered) { app in
                if let reason = model.failures[app] { row(app, reason) }
            }
        }.frame(width: 532)
    }

    private var done: some View {
        VStack(spacing: 16) {
            artwork.mascot.resizable().scaledToFit().frame(width: 136, height: 136)
            title("Your Mac is ready")
            Text(suite.active.isEmpty ? "Turn on apps later in Zen Suite Settings." :
                    "Open Zen Suite in the menu bar to use your apps.")
            ForEach(model.ordered) { app in
                if model.deferred.contains(app) { Text("\(app.rawValue) needs Accessibility. Turn it on later in Settings.") }
                if model.failures[app] != nil { Text("\(app.rawValue) didn’t start. Retry in Settings.") }
            }
            if let error = services.loginError { Text(error) }
            if services.login == .approvalRequired { Text("Allow Zen Suite in Login Items to launch at login.") }
        }.frame(width: 560)
    }

    private func primary(_ text: String, action: @escaping () -> Void) -> some View {
        Button(text, action: action).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).controlSize(.large)
    }

    private func confirm() { Task { await model.confirm() } }

    private var controls: some View {
        HStack(spacing: 12) {
            switch model.page {
            case .welcome:
                Button("Set Up Later", action: finish).buttonStyle(.link)
                Spacer()
                primary("Get Started", action: model.begin)
            case .app(let app):
                back
                Spacer()
                if suite.setupRequirement(app) == nil {
                    Button(model.editing ? "Leave Off" : "Not Now") { model.choose(false) }.controlSize(.large)
                    primary(model.editing ? "Save & Turn On" : "Turn On") { model.choose(true) }
                } else { primary("Continue") { model.choose(false) } }
            case .review:
                back
                Spacer()
                primary(model.needsPermission ? "Continue" : model.selected.isEmpty ? "Finish" : "Download & Finish",
                        action: confirm)
            case .access:
                back
                Spacer()
                if services.trusted {
                    primary("Download & Finish", action: confirm)
                } else {
                    Button("Not Now") { Task { await model.confirm(deferAccess: true) } }.controlSize(.large)
                    primary("Open System Settings…") {
                        if !services.isPreview { ZenAccessibility.openSettings() }
                    }
                }
            case .installing:
                Spacer()
                Text("Downloading and verifying your choices…").foregroundStyle(.secondary)
                Spacer()
            case .failures:
                Spacer()
                Button("Skip", action: model.skipFailures)
                primary("Retry", action: confirm)
            case .done:
                Spacer()
                primary(suite.active.isEmpty ? "Open Settings" : "Open the Menu Bar", action: finish)
            }
        }
    }

    private var back: some View {
        Button(action: model.back) { Label("Back", systemImage: "chevron.left") }.buttonStyle(.link)
    }
}
