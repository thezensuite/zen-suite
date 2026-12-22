import AVFoundation
import SwiftUI
import XCTest
import ZenModule
import ZenSnapshots
import ZenSystem
@testable import ZenSuiteModule

final class OnboardingTests: XCTestCase {
    private func defaults() throws -> UserDefaults {
        let id = "test.zen.onboarding." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: id) }
        return defaults
    }

    @MainActor private func make(_ saved: [String: Any] = [:], os: Int = 15,
                                 trusted: Bool = false, store: PluginStore? = nil) throws -> Onboarding {
        let storage = try defaults()
        for (key, value) in saved { storage.set(value, forKey: key) }
        let services = ZenServices(previewLogin: .off, trusted: trusted, updates: .automatic)
        let host = try ZenModuleHost(modules: Suite.modules(), services: services, namespace: UUID().uuidString)
        return Onboarding(suite: Suite(host: host, defaults: storage, store: store, systemMajor: os))
    }

    @MainActor func testOfflineOrderMatchesPublishedCatalogInBothDirections() async throws {
        let model = try make()
        let expected: [SetupApp] = [.switcher, .bar, .clipboard, .layout, .shelf]
        model.begin()
        XCTAssertEqual(model.steps, expected)
        for app in expected {
            XCTAssertEqual(model.page, .app(app))
            model.choose(true)
        }
        XCTAssertEqual(model.page, .review)
        XCTAssertEqual(model.ordered, expected)
        XCTAssertEqual(model.accessApps, [.switcher, .bar, .layout])
        for app in expected.reversed() {
            model.back()
            XCTAssertEqual(model.page, .app(app))
        }
        model.back()
        XCTAssertEqual(model.page, .welcome)
    }

    @MainActor func testWelcomeNeverInterruptsExistingUsers() async throws {
        for saved: [String: Any] in [["didWelcome": true], ["myApps": [String]()],
                                      [Utility.switcher.id: false], ["com.thezensuite.CmdVZen": true]] {
            XCTAssertFalse(try make(saved).suite.needsWelcome)
        }
        let model = try make()
        XCTAssertTrue(model.suite.needsWelcome)
        model.begin()
        for _ in SetupApp.allCases { model.choose(false) }
        XCTAssertEqual(model.page, .review)
        XCTAssertTrue(model.suite.needsWelcome)
        await model.confirm()
        XCTAssertEqual(model.page, .done)
        XCTAssertFalse(model.suite.needsWelcome)
        XCTAssertTrue(model.suite.added.isEmpty)
        XCTAssertTrue(model.suite.active.isEmpty)
    }

    @MainActor func testDraftEditsDoNotStartAnythingAndBackCancelsReviewEdits() async throws {
        let model = try make()
        model.begin()
        model.choose(true)
        model.back()
        XCTAssertEqual(model.page, .app(.switcher))
        for app in SetupApp.allCases { model.choose(app == .clipboard) }
        XCTAssertEqual(model.ordered, [.clipboard])
        XCTAssertTrue(model.accessApps.isEmpty)
        model.edit(.clipboard)
        model.choices.history = true
        model.back()
        XCTAssertFalse(model.choices.history)
        model.edit(.clipboard)
        model.choices.history = true
        model.choose(true)
        XCTAssertEqual(model.accessApps, [.clipboard])
        await model.confirm()
        XCTAssertEqual(model.page, .access)
        XCTAssertTrue(model.suite.needsWelcome)
        XCTAssertTrue(model.suite.added.isEmpty)
        model.back()
        model.edit(.clipboard)
        model.choose(false)
        XCTAssertTrue(model.ordered.isEmpty)
        XCTAssertTrue(model.accessApps.isEmpty)
    }

    @MainActor func testDeniedAccessDefersOnlyWindowControlAndHiding() async throws {
        let model = try make()
        model.begin()
        for app in SetupApp.allCases { model.choose(app.requiresAccess) }
        await model.confirm()
        XCTAssertEqual(model.page, .access)
        await model.confirm()
        XCTAssertEqual(model.page, .access)
        await model.confirm(deferAccess: true)
        XCTAssertEqual(model.page, .done)
        XCTAssertEqual(model.deferred, [.bar, .layout])
        XCTAssertTrue(model.suite.added.isEmpty)
        XCTAssertTrue(model.suite.busy.isEmpty)
        XCTAssertFalse(model.accessFallback.contains("paste"))
    }

    @MainActor func testBarCompatibility() async throws {
        for os in [14, 15, 26, 27, 99] {
            let model = try make(os: os, trusted: true)
            model.begin()
            for app in SetupApp.allCases { model.choose(app == .bar) }
            XCTAssertEqual(model.selected.contains(.bar), [15, 26].contains(os))
            XCTAssertFalse(model.needsPermission)
        }
    }

    func testEmbeddedPreferencesAndExplicitRecordingOptIn() throws {
        let storage = try defaults()
        var choices = SetupChoices()
        choices.apply(.clipboard, to: storage)
        XCTAssertFalse(storage.bool(forKey: "capture"))
        XCTAssertNil(storage.object(forKey: "days"))
        choices.history = true
        choices.days = 14
        choices.apply(.clipboard, to: storage)
        XCTAssertTrue(storage.bool(forKey: "capture"))
        XCTAssertTrue(storage.bool(forKey: "ignoreSensitiveContent"))
        XCTAssertEqual(storage.integer(forKey: "days"), 14)
        choices.names = false
        choices.drag = false
        choices.commandTab = true
        for app in [SetupApp.shelf, .layout, .switcher] { choices.apply(app, to: storage) }
        XCTAssertEqual(storage.object(forKey: "drag") as? Bool, false)
        XCTAssertEqual(storage.object(forKey: "names") as? Bool, false)
        XCTAssertTrue(storage.bool(forKey: "useCommandTab"))
    }

    @MainActor func testUnavailableDownloadCanRetryOrSkip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = PluginStore(source: PluginSource(base: root, team: nil, localHash: "missing"), root: root)
        let model = try make(trusted: true, store: store)
        model.begin()
        for app in SetupApp.allCases { model.choose(app == .switcher) }
        await model.confirm()
        XCTAssertEqual(model.page, .failures)
        XCTAssertEqual(Array(model.failures.keys), [.switcher])
        XCTAssertTrue(model.suite.added.isEmpty)
        XCTAssertTrue(model.suite.busy.isEmpty)
        await model.confirm()
        XCTAssertEqual(model.page, .failures)
        model.skipFailures()
        XCTAssertEqual(model.page, .done)
        XCTAssertTrue(model.suite.active.isEmpty)
    }

    @MainActor func testWelcomeRendersAndEachMovieHasTwoSilentChapters() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources")
        let art = SetupArtwork(resources: root)
        let model = try make()
        let output = ProcessInfo.processInfo.environment["ZEN_SNAPSHOT_OUTPUT"].map { URL(fileURLWithPath: $0) }
        if let output { try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }

        @MainActor func render(_ name: String, still: NSImage? = nil) throws {
            let view = WelcomeView(model, artwork: art, still: still) {}
            for dark in [false, true] {
                let data = try ZenSnapshot.render(view, dark: dark)
                let image = try XCTUnwrap(NSBitmapImageRep(data: data))
                XCTAssertEqual(image.pixelsWide, 1544)
                XCTAssertEqual(image.pixelsHigh, 1220)
                let suffix = dark ? "dark" : "light"
                if let output { try data.write(to: output.appendingPathComponent("welcome-\(name)-\(suffix).png")) }
            }
        }
        try render("start")
        model.begin()
        for app in SetupApp.allCases {
            XCTAssertEqual(model.page, .app(app))
            let asset = AVURLAsset(url: art.asset(app.rawValue + ".mp4"))
            let duration = try await asset.load(.duration)
            XCTAssertEqual(duration.seconds, 9.6, accuracy: 0.05)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            XCTAssertTrue(audio.isEmpty)
            let frames = AVAssetImageGenerator(asset: asset)
            let first = try await frames.image(at: CMTime(seconds: 2.8, preferredTimescale: 600)).image
            let second = try await frames.image(at: CMTime(seconds: 8.4, preferredTimescale: 600)).image
            XCTAssertEqual(first.width, 1064)
            XCTAssertEqual(second.height, 480)
            if app == .clipboard { model.choices.history = true }
            try render(app.rawValue, still: NSImage(cgImage: app == .layout ? second : first, size: .zero))
            model.choose(true)
        }
        try render("review")
        await model.confirm()
        try render("access")
    }
}
