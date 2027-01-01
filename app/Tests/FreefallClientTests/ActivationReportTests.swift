import AppKit
import Foundation
import Testing
@testable import FreefallClient
@testable import FreefallCore

private final class ActivatedFixtureApp: NSRunningApplication, @unchecked Sendable {
    override var localizedName: String? { "Activated Fixture 7d1f" }
    override var processIdentifier: pid_t { 4646 }
    override var bundleIdentifier: String? { "ai.freefall.activated-fixture-7d1f" }
    override var bundleURL: URL? { nil }
}

/// Another app came to the front: the client reports state at once, busy or
/// not (publishState skips its ticks while a command runs, so during a task
/// `frontmost_app` lagged and the brain refused keys on a stale name, case
/// real-031). The report carries a focus read in the app it now reads,
/// tagged with the last command it finished, and is deduplicated as any
/// report is. Offline: no AX, no capture.
@Suite struct ActivationReportTests {
    final class Sent: @unchecked Sendable {
        private let lock = NSLock()
        private var envs: [Envelope] = []
        func add(_ e: Envelope) { lock.lock(); envs.append(e); lock.unlock() }
        var states: [Envelope] { lock.lock(); defer { lock.unlock() }; return envs.filter { $0.type == EventType.clientState } }
    }

    @MainActor
    func activate(_ s: ClientSession) async throws {
        var done = false
        s.appActivated { done = true }
        for _ in 0..<1500 where !done { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(done)
    }

    @MainActor @Test func anActivationReportsTheNewFocusTaggedWithTheLastCommand() async throws {
        var cfg = SessionConfig()
        cfg.captureEnabled = false
        cfg.inputTap = false
        cfg.mode = .drive
        let s = ClientSession(config: cfg)
        let app: NSRunningApplication = ActivatedFixtureApp()
        s.appForAX = { _, _ in app }
        s.readFocusNow = { _ in ("AXTextField", "Address and search bar", "", nil) }
        s.readFocusContainer = { _ in nil }
        s.focusReadTrusted = { true }
        s.lastRanCmd = "c_000000000007"
        let sent = Sent()
        s.connection.sentTap = { sent.add($0) }
        // The report's own periodic focus read (publishState) stays off: on a
        // Mac where this test process may read AX it would read the real app,
        // land on the main queue at any time and add a second guard entry.
        s.readingFocus = true
        let reads = s.focusGuard.reads.count
        try await activate(s)
        let env = try #require(sent.states.last)
        guard case .object(let o) = env.data, case .object(let f)? = o["ax_focus"] else {
            Issue.record("no ax_focus in the report")
            return
        }
        #expect(f["role"] == .string("AXTextField") && f["title"] == .string("Address and search bar"))
        #expect(f["after_cmd"] == .string("c_000000000007"))
        #expect(f["bundle"] == .string("ai.freefall.activated-fixture-7d1f"))
        #expect(s.focusGuard.reads.count == reads + 1)  // the read the gate may use guards Return
        // The same again changes nothing the report carries: nothing more is sent.
        // Except what the user's own pointer or front app changed meanwhile:
        // the report carries both, and this runs on a Mac in use.
        let count = sent.states.count
        try await activate(s)
        func own(_ e: Envelope?) -> [String: JSONValue]? {
            guard case .object(var o)? = e?.data else { return nil }
            for k in ["pointer", "frontmost_app", "frontmost_bundle", "keys_bundle"] { o[k] = nil }
            return o
        }
        let again = sent.states
        if again.count > count {
            #expect(again.last?.data != again[count - 1].data, "the same report went out twice")
            #expect(own(again.last) == own(again[count - 1]))
        }
    }

    @MainActor @Test func theSessionWatchesActivationsOnceAndStopsOnClose() {
        var cfg = SessionConfig()
        cfg.captureEnabled = false
        cfg.inputTap = false
        let s = ClientSession(config: cfg)
        s.watchActivations()
        let first = s.activationObserver
        s.watchActivations()
        #expect(first != nil && s.activationObserver === first)
        s.close()
        #expect(s.activationObserver == nil)
    }
}
