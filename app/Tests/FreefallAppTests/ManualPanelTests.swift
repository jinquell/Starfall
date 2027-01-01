import AppKit
import SwiftUI
import Testing
@testable import FreefallApp
@testable import FreefallClient

@MainActor @Test func realSessionPauseClearsTheQueue() {
    let name = UUID().uuidString
    let d = UserDefaults(suiteName: name)!
    defer { d.removePersistentDomain(forName: name) }
    let state = AppState(store: d)
    let s = ClientSession(config: SessionConfig())
    state.session = s
    state.wire(s)
    state.pendingText = ["FAKE_ONLY"]
    s.handoff(ManualHandoff(.credentials))
    #expect(state.session == nil && state.pendingText.isEmpty && state.manualStep?.kind == .credentials)
    state.connect()
    #expect(state.session == nil && d.string(forKey: "starfall.manualPause") == "credentials")
    #expect(!BuddyModel.acceptsManualDecision(since: BuddyModel.now))
}

// Optional local UI check, no clicks, no keys. Never inspect any other application.
@MainActor @Test func verifyDisposableHandoffPanels() async throws {
    guard let value = ProcessInfo.processInfo.environment["STARGLINT_HANDOFF_FIXTURE_PID"],
          let pid = Int32(value) else { return }
    let app = try #require(Apps.find("FixtureApp"))
    try #require(app.processIdentifier == pid && app.bundleIdentifier == "ai.freefall.fixture")
    let panel = ManualPanel()
    defer { panel.hide() }
    let root = AXNode.application(pid: pid)
    let login = try #require(root.first { $0.identifier == "fixture-login-id" })
    panel.present(ManualHandoff(.credentials, target: login)) { Issue.record("unexpected resume") }
    try await Task.sleep(for: .milliseconds(420))
    #expect(panel.highlights.count == 2 && panel.highlights.allSatisfy { $0.isVisible && $0.ignoresMouseEvents })
    let pay = try #require(root.first { $0.identifier == "fixture-fake-pay" })
    let payment = ManualHandoff(.payment, target: pay)
    panel.present(payment) { Issue.record("unexpected resume") }
    let decision = panel.options
    try await Task.sleep(for: .milliseconds(620))
    decision.decide(true, step: payment)
    #expect(decision.approved == true)
    let approvedAt = decision.changed
    decision.decide(true, step: payment)
    decision.decide(false, step: payment)
    #expect(decision.changed == approvedAt && decision.approved == true)
    #expect(root.first { $0.identifier == "send-state" }?.value != "Unexpected activation")
    #expect(panel.highlights.count == 1 && panel.ring.ignoresMouseEvents)
    let w = try #require(root.windows.first)
    let r = try #require(w.frame)
    var point = CGPoint(x: r.minX - 30, y: r.minY)
    let move = try #require(AXValueCreate(.cgPoint, &point))
    try #require(w.set(kAXPositionAttribute, move))
    try await Task.sleep(for: .milliseconds(480))
    #expect(!panel.ring.isVisible && !decision.valid && decision.approved == nil)
    decision.decide(true, step: payment)
    #expect(decision.approved == nil)
    let retry = ManualHandoff(.payment, target: pay)
    panel.present(retry) { Issue.record("unexpected resume") }
    #expect(panel.options !== decision && panel.options.approved == nil)
    let fresh = panel.options
    try #require(w.set(kAXMinimizedAttribute, kCFBooleanTrue))
    try await Task.sleep(for: .milliseconds(680))
    #expect(!panel.ring.isVisible && !fresh.valid)
    fresh.decide(true, step: retry)
    #expect(fresh.approved == nil)
}

/// Offline design proof. Render actual controls using the non-transparent
/// fallback because offscreen rendering has no WindowServer glass backdrop.
@MainActor @Test func manualPreview() async throws {
    guard let path = ProcessInfo.processInfo.environment["LAB_PREVIEW"] else { return }
    let unknown = LoginOptions()
    unknown.invalidate()
    let options = LoginOptions()
    options.names = ["카카오", "Apple"]
    let content = VStack(alignment: .leading, spacing: 22) {
        HStack(spacing: 24) {
            HStack(spacing: 14) {
                Image(systemName: "message.fill").foregroundStyle(.black)
                    .frame(width: 42, height: 42).background(.yellow, in: Circle())
                    .overlay(FocusBorder(round: true).padding(-3))
                Image(systemName: "apple.logo").foregroundStyle(.white)
                    .frame(width: 42, height: 42).background(.black, in: Circle())
                    .overlay(FocusBorder(round: true).padding(-3))
            }.frame(width: 202)
            ManualCard(options: options, step: ManualHandoff(.credentials), done: {}, solid: true)
        }
        HStack(spacing: 24) {
            Text("로그인 아이디").foregroundStyle(.secondary).padding(.leading, 12)
                .frame(width: 202, height: 38, alignment: .leading)
                .background(.white, in: RoundedRectangle(cornerRadius: 8))
                .overlay(FocusBorder(round: false).padding(-3))
            ManualCard(options: LoginOptions(), step: ManualHandoff(.credentials), done: {}, solid: true)
        }
        HStack(spacing: 24) {
            Text("결제하기").fontWeight(.semibold).foregroundStyle(.white)
                .frame(width: 202, height: 38)
                .background(Color.indigo, in: RoundedRectangle(cornerRadius: 8))
                .overlay(FocusBorder(round: false).padding(-3))
            ManualCard(options: LoginOptions(), step: ManualHandoff(.payment), done: {}, solid: true)
        }
        HStack(spacing: 24) {
            Text("위치 미확인").foregroundStyle(.secondary).frame(width: 202)
            ManualCard(options: unknown, step: ManualHandoff(.payment), done: {}, solid: true)
        }
    }
    .padding(28).background(Color(red: 0.92, green: 0.93, blue: 0.96))
    .environment(\.colorScheme, .light)
    let window = SelfTest.window(content)
    try await Task.sleep(for: .milliseconds(250))
    SelfTest.png(window, to: URL(fileURLWithPath: path))
}

@MainActor @Test func protectedReservationEndsOnlyCurrentRunAndExplainsWhy() throws {
    let name = UUID().uuidString
    let d = UserDefaults(suiteName: name)!
    defer { d.removePersistentDomain(forName: name) }
    d.set("Local", forKey: "provider")
    let state = AppState(store: d)
    state.quietSessions = true
    let s = ClientSession(config: SessionConfig())
    state.session = s
    state.brainSession = "new"
    state.wire(s)
    state.tasks = ["new", "old"].map {
        TaskRecord(id: $0, run: $0 + "/1", title: "TEST", state: "active", started: Date(), mode: "background")
    }
    state.pendingText = ["never replay"]
    s.handoff(ManualHandoff(.payment))
    #expect(state.manualStep?.kind == .payment && state.pendingText.isEmpty && state.session == nil)
    #expect(state.tasks[0].state == "stopped" && state.tasks[0].ended != nil)
    #expect(state.tasks[1].state == "active" && state.tasks[1].notes.isEmpty)
    let bytes = try #require(HistoryStore.encoded(state.tasks, session: "new"))
    let saved = try JSONDecoder().decode([TaskRecord].self, from: bytes)
    #expect(saved.first?.notes == [ManualHandoff.Kind.payment.pauseReason])
    state.ask("never retry")
    state.connect()
    #expect(state.pendingText.isEmpty && state.session == nil && !state.listening)
}
