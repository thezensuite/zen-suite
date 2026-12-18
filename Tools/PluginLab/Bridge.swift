import SwiftUI
import ZenSystem

// Built into the lab's shared copy of ZenModule. This bridge intentionally requires
// a matching SDK and Swift compiler. No changes to ZenKit or the app are needed.
@MainActor
public final class LabPlugin {
    public let module: any ZenModule
    public let build: Int
    public let test: (pid_t) -> (pid: pid_t, trusted: Bool, role: Bool, slots: Int)

    public init(_ module: any ZenModule, build: Int,
                test: @escaping (pid_t) -> (pid_t, Bool, Bool, Int)) {
        self.module = module
        self.build = build
        self.test = test
    }

    public func checkSettings() throws {
        let namespace = "test.zen.plugin." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: namespace) else { throw CocoaError(.fileWriteUnknown) }
        defer { UserDefaults.standard.removePersistentDomain(forName: namespace) }
        let services = ZenServices(previewLogin: .off, trusted: false, updates: .unavailable)
        let host = try ZenModuleHost(modules: [module], services: services, namespace: namespace)
        guard host.modules.count == 1, !host.isEnabled(module.id) else { throw CocoaError(.fileReadCorruptFile) }
        // Do not start hotkeys or the inventory scan on a developer's desktop.
        let context = ZenModuleContext(services: services, defaults: defaults, storageID: namespace,
                                       standalone: false, requestSettings: nil)
        let session = module.makeSession(in: context)
        let size = NSHostingView(rootView: session.settingsView()).fittingSize
        guard size.width > 0, size.height > 0 else { throw CocoaError(.fileReadCorruptFile) }
    }
}
