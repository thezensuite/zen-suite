import Foundation

// Only the Suite owns delivery. Plugins report a completed action in process.
@MainActor
final class Usage {
    static let signal = Notification.Name("com.thezensuite.usage.v1")
    private let counts: Analytics
    private let os: Int
    private var tail: Task<Void, Never>?
    private var delivery: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private let center: NotificationCenter

    static func live(for suite: Suite) -> Usage? {
        #if ZEN_USAGE && !DEBUG
        guard Bundle.main.bundleIdentifier == "com.thezensuite.ZenSuite",
              !suite.host.services.isPreview, let store = suite.store,
              store.source.localHash == nil,
              let endpoint = URL(string: UsageDestination.endpoint) else { return nil }
        let file = store.root.deletingLastPathComponent().appendingPathComponent(UsageDestination.filename)
        let transport = CounterTransport(endpoint: endpoint)
        let usage = Usage(file: file, send: { await transport.post($0) })
        usage.observe(suite)
        usage.schedule()
        return usage
        #else
        return nil
        #endif
    }

    init(file: URL, center: NotificationCenter = .default, send: @escaping Analytics.Send) {
        let counts = Analytics(file: file, send: send)
        self.counts = counts
        self.center = center
        os = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        tail = Task {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try await counts.setCollectionEnabled(true)
            } catch { return }
        }
    }

    func observe(_ suite: Suite) {
        guard observer == nil else { return }
        observer = center.addObserver(forName: Self.signal, object: nil, queue: nil) { [weak self, weak suite] note in
            guard Thread.isMainThread, let request = note.object as? NSMutableDictionary,
                  let name = request["tool"] as? String, let tool = Tool(rawValue: name) else { return }
            MainActor.assumeIsolated {
                guard let self, let suite, let app = suite.active.first(where: { $0.rawValue == name }),
                      !suite.stopping.contains(app) else { return }
                if request["completed"] as? Bool == true { self.record(.success(tool)) }
                else { request["enabled"] = true }
            }
        }
    }

    func record(_ event: Event, at date: Date = Date()) {
        // Keep intent order without waiting for disk or network on the UI thread.
        tail = Task { [tail, counts, os] in
            await tail?.value
            try? await counts.record(event, at: date, os: os)
        }
    }

    func flush() async {
        await tail?.value
        try? await counts.flush()
    }

    private func schedule() {
        delivery = Task { [counts] in
            var delay = 15
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                try? await counts.flush()
                delay = await counts.pending ? min(1800, delay * 2) : 15
            }
        }
    }

    deinit {
        delivery?.cancel()
        if let observer { center.removeObserver(observer) }
    }
}

private final class CounterTransport: NSObject, URLSessionTaskDelegate {
    private let endpoint: URL

    init(endpoint: URL) {
        self.endpoint = endpoint
        super.init()
    }

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func post(_ value: Increment) async -> Delivery {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(value)
            let (_, response) = try await session.data(for: request, delegate: self)
            switch (response as? HTTPURLResponse)?.statusCode ?? 503 {
            case 204: return .accepted
            case 408, 429, 500...599: return .retry
            default: return .rejected
            }
        } catch { return .retry }
    }
}
