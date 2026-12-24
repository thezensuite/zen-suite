import Foundation

enum Tool: String, Codable, CaseIterable, Sendable {
    case switcher = "SwitchZen", bar = "BarZen", clipboard = "ClipboardZen"
    case layout = "LayoutZen", shelf = "ShelfZen"
}

enum Release: String, Sendable { case current, previous, other }
enum Failure: String, Sendable { case unclassified, permission = "permission_denied", timeout = "start_timeout" }
enum Event: Sendable {
    case firstLaunch, success(Tool)
    case activation(Release, Failure?), updateFailed
}

struct Increment: Codable, Sendable {
    let metric: String
    let cohortDay: String
    let dimension: String?
    let retryKey: String
    let v: Int
    let delta: Int

    enum CodingKeys: String, CodingKey {
        case metric, dimension, v, delta
        case retryKey = "retry_key", cohortDay = "cohort_day"
    }
}

private struct Pending: Codable {
    let value: Increment
    let created: Date
}

private struct State: Codable {
    var entered: Date?
    var firstDay: Int?
    var firstTool: Tool?
    var multiple = false
    var returned = false
    var today: Int?
    var tools = Set<Tool>()
    var pending = [Pending]()

    static func day(_ date: Date) -> Int { Int(floor(date.timeIntervalSince1970 / 86400)) }

    mutating func record(_ event: Event, at now: Date, os: Int) {
        let day = Self.day(now)
        guard day >= (today ?? day) else { return }
        if today != day {
            tools.removeAll()
            today = day
        }
        var counts: [(String, Int, String?)] = []
        func add(_ metric: String, _ cohort: Int? = nil, _ dimension: String? = nil) {
            counts.append((metric, cohort ?? day, dimension))
        }
        switch event {
        case .firstLaunch:
            // A fresh profile can enter a first-use cohort without a setup wizard.
            guard entered == nil, tools.isEmpty else { return }
            entered = now
        case .activation(let release, let failure):
            add("manual_attempt", day, release.rawValue)
            if let failure {
                add("manual_failure", day, release.rawValue)
                if failure != .unclassified { add("error", day, failure.rawValue) }
            }
        case .updateFailed:
            add("update_failed")
        case .success(let tool):
            guard tools.insert(tool).inserted else { return }
            if tools.count == 1 {
                add("active")
                add("os_active", day, [14, 15, 26].contains(os) ? String(os) : "other")
            }
            add("tool_active", day, tool.rawValue)
            guard let entered, now >= entered else { break }
            if let firstDay {
                let age = day - firstDay
                if (0...6).contains(age), !multiple, tool != firstTool {
                    multiple = true
                    add("multi_d0_6", firstDay)
                }
                if (7...13).contains(age), !returned {
                    returned = true
                    add("returned_d7_13", firstDay)
                }
            } else {
                firstDay = day
                firstTool = tool
                add("first_action")
            }
        }
        for (name, cohort, dimension) in counts {
            let date = Date(timeIntervalSince1970: Double(cohort) * 86400)
            let value = Increment(metric: name, cohortDay: String(date.ISO8601Format().prefix(10)),
                                  dimension: dimension, retryKey: UUID().uuidString.lowercased(), v: 1, delta: 1)
            pending.append(Pending(value: value, created: now))
        }
    }
}

enum Delivery: Sendable { case accepted, retry, rejected }
actor Analytics {
    typealias Send = @Sendable (Increment) async -> Delivery
    private let file: URL
    private let send: Send
    private var state: State?
    private var generation = 0
    private var sending = false

    init(file: URL, send: @escaping Send) {
        self.file = file
        self.send = send
    }

    // The host controls delivery. No collection runs before configuration.
    func setCollectionEnabled(_ enabled: Bool) throws {
        if !enabled {
            generation += 1
            state = nil
            if FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
        } else if state == nil {
            state = FileManager.default.fileExists(atPath: file.path)
                ? try JSONDecoder().decode(State.self, from: Data(contentsOf: file)) : State()
        }
    }

    private func save(_ next: State) throws {
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        state = next
    }

    func record(_ event: Event, at now: Date = Date(), os: Int) throws {
        guard var next = state else { return }
        next.pending.removeAll { now.timeIntervalSince($0.created) >= 172800 }
        next.record(event, at: now, os: os)
        if next.pending.count > 512 { next.pending.removeFirst(next.pending.count - 512) }
        try save(next)
    }

    var pending: Bool { state?.pending.isEmpty == false }

    func flush(clock: @Sendable () -> Date = { Date() }) async throws {
        guard !sending, let batch = state?.pending else { return }
        sending = true
        defer { sending = false }
        let epoch = generation
        for item in batch {
            guard generation == epoch, state != nil else { return }
            let age = clock().timeIntervalSince(item.created)
            if (0..<172800).contains(age) {
                let result = await send(item.value)
                if case .retry = result { return }
            }
            guard generation == epoch, var next = state else { return }
            next.pending.removeAll { $0.value.retryKey == item.value.retryKey }
            try save(next)
        }
    }
}
