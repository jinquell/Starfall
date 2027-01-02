import Foundation
import Testing
@testable import FreefallClient
import FreefallCore

@MainActor struct ManualHandoffTests {
    @Test func aYesRunsAMenuLineButNeverOpensAPasswordField() {
        let menu = Command.menu(["파일", "신규"]), type = Command.type(text: "x")
        #expect(ClientSession.counts(confirmed: true, menu, handsOver: true))
        #expect(!ClientSession.counts(confirmed: nil, menu, handsOver: true))
        #expect(!ClientSession.counts(confirmed: true, type, handsOver: true))
        #expect(ClientSession.counts(confirmed: true, type, handsOver: false))
        #expect(ClientSession.menuHandoff(menu) == nil)
        #expect(ClientSession.menuHandoff(.menu(["계정", "결제하기"])) == .payment)
        #expect(ClientSession.menuHandoff(.menu(["File", "Log in"])) == .credentials)
    }

    @Test func sessionIsSealedBeforeNotifyingTheUser() {
        var config = SessionConfig()
        config.confirmations = false
        config.autoConfirm = true
        let s = ClientSession(config: config)
        var count = 0
        var logs: [String] = []
        s.events.log = { logs.append($0.text) }
        s.onManualHandoff = { [weak s] step in
            count += 1
            #expect(step.kind == .payment)
            #expect(s?.stopped == true && s?.mayTalk == false)
        }
        #expect(s.capabilities.contains("manual.handoff"))
        let event = Envelope(type: EventType.safetyFinished, ts: 0,
                             data: ["cmd_id": "test", "outcome": "block", "reason": "manual:payment"])
        s.handle(event)
        s.resumeInput()
        s.startLive()
        s.sendText("FAKE_ONLY")
        s.sendAudio(Data([1, 2]), seq: 1)
        s.handle(event)
        #expect(s.sealed && s.stopped && !s.mayTalk && s.capturer == nil)
        #expect(count == 1 && s.executor.postedCount == 0)
        #expect(!logs.joined().contains("FAKE_ONLY"))
    }

    @Test func noSecretReadOrWriteEvenWithConfirmation() {
        let e = Executor(mode: .background, poster: RecordingPoster())
        e.manualProtection = true
        e.typesIntoSecureField = { true }
        let result = e.execute(.type(text: "FAKE_ONLY"), mapping: nil, confirmed: true)
        #expect(result.error == "secure_field" && e.postedCount == 0)
        let field = Executor.AXTextField(isSecure: true,
            readValue: { Issue.record("unexpected read"); return nil },
            isSettable: { _ in true }, set: { _, _ in Issue.record("unexpected write"); return true })
        #expect(e.axType("FAKE_ONLY", field: field, planned: [])?.error == "secure_field")
    }

    @Test func explicitButtonsOnly() {
        #expect(ManualHandoff.quickName(role: "AXButton", label: "Sign in with a passkey") == "패스키")
        #expect(ManualHandoff.quickName(role: "AXButton", label: "패스키로 로그인") == "패스키")
        #expect(ManualHandoff.quickName(role: "AXButton", label: "Sign in with a passkey for FAKE") == nil)
        #expect(ManualHandoff.quickName(role: "AXButton", label: "카카오로 로그인") == "카카오")
        #expect(ManualHandoff.quickName(role: "AXLink", label: "Sign in with Apple") == "Apple")
        for label in ["Google", "사용자 계정", "Sign in with Apple as FAKE", "로그인 도움말"] {
            #expect(ManualHandoff.quickName(role: "AXButton", label: label) == nil)
        }
        #expect(ManualHandoff.quickName(role: "AXStaticText", label: "카카오로 로그인") == nil)
        #expect(ManualHandoff(.credentials).visibleLoginChoices().isEmpty)
    }

    @Test func railHelpOnlyExemptsExactNavigationLabels() {
        for name in ["예매 안내", "승차권 예매 방법"] {
            #expect(ManualHandoff.actionKind(role: "AXLink", names: [name, name]) == nil)
            #expect(ManualHandoff.actionKind(role: "AXButton", names: [name]) == .payment)
            #expect(ManualHandoff.actionKind(role: "AXLink", names: [name, "예약하기"]) == .payment)
        }
        for name in ["승차권 예매", "예약", "예약하기", "예매 안내 및 결제", "발권", "최종 결제"] {
            #expect(ManualHandoff.actionKind(role: "AXLink", names: [name]) == .payment)
        }
        #expect(ManualHandoff.actionKind(role: "AXLink", names: ["로그인"]) == .credentials)
    }

    @Test func unknownGeometryDoesNotMarkAnything() {
        #expect(ManualHandoff(.credentials).verifiedFrame() == nil)
        #expect(ManualHandoff.actionKind(role: "AXButton", names: ["로그인", "로그인"]) == .credentials)
        #expect(ManualHandoff.actionKind(role: "AXButton", names: ["Log in", "Account"]) == .credentials)
        #expect(ManualHandoff.actionKind(role: "AXButton", names: ["Pay", "Order total"]) == .payment)
        #expect(ManualHandoff.actionKind(role: "AXButton", names: ["Sign", "in"]) == .credentials)
        #expect(ManualHandoff.classify(role: "AXButton", secure: false, name: "최종 결제") == .payment)
        #expect(ManualHandoff.classify(role: "AXButton", secure: false, name: "열차 조회") == nil)
        #expect(ManualHandoff.classify(role: "AXTextField", secure: false, name: "인증 번호") == .credentials)
        for name in ["로그인 아이디", "회원번호", "login_id", "User name", "user-id", "아이디"] {
            #expect(ManualHandoff.classify(role: "AXTextField", secure: false, name: name) == .credentials)
        }
        #expect(ManualHandoff.classify(role: "AXTextField", secure: false, name: "열차 검색") == nil)
        #expect(ManualHandoff.category("always asks: credentials: password field") == .credentials)
    }
}

// Opt in only with the disposable FixtureApp running FIXTURE_SCENARIO=handoff.
@MainActor @Test func verifyDisposableHandoffTargets() throws {
    guard let value = ProcessInfo.processInfo.environment["STARGLINT_HANDOFF_FIXTURE_PID"],
          let pid = Int32(value) else { return }
    let app = try #require(Apps.find("FixtureApp"))
    try #require(app.processIdentifier == pid && app.bundleIdentifier == "ai.freefall.fixture")
    let root = AXNode.application(pid: pid)
    for (id, kind) in [("fixture-login-id", ManualHandoff.Kind.credentials), ("fixture-private", .credentials),
                       ("fixture-fake-pay", .payment)] {
        let n = try #require(root.first { $0.identifier == id })
        let step = try #require(ManualHandoff.inspect(n))
        #expect(step.kind == kind)
        let choices = step.visibleLoginChoices().compactMap { $0.quickProvider }
        if kind == .credentials { #expect(Set(choices) == ["네이버", "Google"]) }
        else { #expect(choices.isEmpty) }
        let f = try #require(n.frame)
        #expect(step.verifiedFrame() == f)
        let d = try #require(Displays.containing(CGPoint(x: f.midX, y: f.midY)))
        let m = Displays.mapping(for: d)
        let shot = try #require(m.toShot(f.midX, f.midY))
        let client = ClientSession(config: SessionConfig())
        client.frames[10] = m
        var received: ManualHandoff?
        client.onManualHandoff = { received = $0 }
        client.handle(Envelope(type: EventType.safetyStarted, ts: 0,
            data: ["cmd_id": "test", "frame_seq": 10, "target": ["x": .number(Double(shot.x)), "y": .number(Double(shot.y))]]))
        client.handle(Envelope(type: EventType.safetyFinished, ts: 1,
            data: ["cmd_id": "test", "outcome": "block", "reason": .string("manual:" + kind.rawValue)]))
        #expect(received?.verifiedFrame() == f && client.sealed && client.executor.postedCount == 0)
        if kind == .credentials { #expect(n.value == nil && n.summary["value"] == nil) }
        let (_, elements) = AXSearch.elements(of: app, mapping: m)
        #expect(elements.filter { $0.role == "AXSecureTextField" }.count >= 2)
        #expect(!String(describing: elements).contains("FAKE_ACCOUNT_ONLY"))
    }
}
