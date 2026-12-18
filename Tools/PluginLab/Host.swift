import AppKit
import ZenCompatibility
import ZenModule

@main
@MainActor
struct Lab {
    static func main() async {
        let args = CommandLine.arguments
        do {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            guard args.count > 1 else { throw Failure.arguments }
            if args[1] == "fixture" {
                // A separate, windowless AX application, never the user's foreground app.
                DispatchQueue.main.async {
                    FileHandle.standardOutput.write(Data([1]))
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { exit(0) }
                app.run()
                return
            }
            let store = try Store()
            switch args[1] {
            case "download":
                guard args.count == 3, let port = UInt16(args[2]) else { throw Failure.arguments }
                try await store.download(port: port)
            case "launch":
                try launch(store)
            default: throw Failure.arguments
            }
        } catch {
            print("error=\(error)")
            exit(1)
        }
    }

    static func launch(_ store: Store) throws {
        let pending = try store.receipt("pending")
        let active = try store.receipt("current")
        guard let data = pending ?? active else { throw Failure.missing }
        // A crash in a new module must not leave it selected for the next launch.
        if pending != nil { try FileManager.default.removeItem(at: store.root.appendingPathComponent("pending")) }
        let entry = try store.manifest(data)
        if pending != nil, let active, try store.manifest(active).build >= entry.build { throw Failure.downgrade }
        let path = store.binary(entry)
        try store.validate(path, entry)

        let fixture = Process()
        let pipe = Pipe()
        fixture.executableURL = Bundle.main.executableURL
        fixture.arguments = ["fixture"]
        fixture.standardOutput = pipe
        try fixture.run()
        defer { if fixture.isRunning { fixture.terminate() } }
        guard pipe.fileHandleForReading.readData(ofLength: 1) == Data([1]) else { throw Failure.target }
        let trusted = ZenPermissions.live.isTrusted
        var read = false
        if trusted {
            let target = AXUIElementCreateApplication(fixture.processIdentifier)
            ZenAX.setTimeout(0.5, on: target)
            read = ZenAX.attribute(target, kAXRoleAttribute) as? String == kAXApplicationRole
        }

        // Never unload Swift/AppKit code in process. Only one version loads per launch.
        guard let handle = dlopen(path.path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST),
              let symbol = dlsym(handle, "zen_lab_plugin_v1") else {
            if let message = dlerror() { print(String(cString: message)) }
            throw Failure.entry
        }
        let factory = unsafeBitCast(symbol, to: (@convention(c) () -> UnsafeMutableRawPointer).self)
        let plugin = Unmanaged<LabPlugin>.fromOpaque(factory()).takeRetainedValue()
        guard plugin.module.id == entry.id, plugin.build == entry.build else { throw Failure.module }
        try plugin.checkSettings()
        let result = plugin.test(fixture.processIdentifier)
        print("build=\(plugin.build) pid=\(getpid()) pluginPID=\(result.pid) settings=ok slots=\(result.slots) hostAX=\(trusted) pluginAX=\(result.trusted) hostRead=\(read) pluginRead=\(result.role)")
        guard result.pid == getpid(), trusted == result.trusted, result.role == read, read == trusted else {
            throw Failure.permissionMismatch
        }
        guard result.slots >= 0 else { throw Failure.module }
        if pending != nil {
            try data.write(to: store.root.appendingPathComponent("current"), options: .atomic)
        }
    }
}
