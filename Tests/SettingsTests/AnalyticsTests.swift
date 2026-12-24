import Foundation
import XCTest
@testable import ZenSuiteModule

private actor Sink {
    var events = [Increment]()
    var result = Delivery.accepted
    func fail() { result = .retry }
    func receive(_ value: Increment) -> Delivery {
        events.append(value)
        return result
    }
}

final class AnalyticsTests: XCTestCase {
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let start = Date(timeIntervalSince1970: 86400 * 20000 + 86340)
    private let day: TimeInterval = 86400
    override func tearDown() { try? FileManager.default.removeItem(at: file) }

    func testCohortWindowsAndUTC() async throws {
        for (seconds, second, reuse) in [(180, 6, 7), (181, 7, 13), (180, 6, 14)] {
            let sink = Sink()
            let a = Analytics(file: file) { await sink.receive($0) }
            try await a.setCollectionEnabled(true)
            let first = start.addingTimeInterval(Double(seconds))
            try await a.record(.firstLaunch, at: start, os: 15)
            try await a.record(.firstLaunch, at: first, os: 15)
            for (age, tool) in [(0, Tool.bar), (second, .layout), (reuse, .bar)] {
                let now = first.addingTimeInterval(Double(age) * day)
                try await a.record(.success(tool), at: now, os: 15)
                try await a.flush { now }
            }
            let events = await sink.events
            func count(_ name: String) -> Int { events.filter { $0.metric == name }.count }
            XCTAssertEqual(count("onboarding_started"), 0)
            XCTAssertEqual(count("fast_action"), 0)
            XCTAssertEqual(count("multi_d0_6"), second == 6 ? 1 : 0)
            XCTAssertEqual(count("returned_d7_13"), reuse <= 13 ? 1 : 0)
            let d0 = events.first { $0.metric == "first_action" }!.cohortDay
            XCTAssertEqual(d0, String(first.ISO8601Format().prefix(10)))
            for e in events where ["returned_d7_13", "multi_d0_6"].contains(e.metric) {
                XCTAssertEqual(e.cohortDay, d0)
            }
            try await a.setCollectionEnabled(false)
        }
    }

    func testDurableRetryExpiryAndShutdown() async throws {
        let failed = Sink()
        await failed.fail()
        let a = Analytics(file: file) { await failed.receive($0) }
        try await a.setCollectionEnabled(true)
        let now = start
        try await a.record(.success(.bar), at: now, os: 15)
        try await a.flush { now }
        let first = await failed.events
        let sink = Sink()
        let b = Analytics(file: file) { await sink.receive($0) }
        try await b.setCollectionEnabled(true)
        try await b.record(.success(.bar), at: now, os: 15)
        try await b.flush { now }
        let accepted = await sink.events
        XCTAssertEqual(accepted.count, 3)
        XCTAssertEqual(accepted.first?.retryKey, first.first?.retryKey)
        try await b.record(.updateFailed, at: now, os: 15)
        try await b.flush { now.addingTimeInterval(172800) }
        try await b.record(.updateFailed, at: now, os: 15)
        try await b.setCollectionEnabled(false)
        try await b.flush { now }
        let final = await sink.events
        XCTAssertEqual(final.count, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
