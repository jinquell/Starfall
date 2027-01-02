import AppKit
import Testing
@testable import FreefallApp
@testable import FreefallClient
import FreefallCore

@MainActor @Test func browserLoginLab() async throws {
    guard let value = ProcessInfo.processInfo.environment["LAB_PID"], let pid = Int32(value) else { return }
    let app = try #require(Apps.find("LoginLab"))
    try #require(app.processIdentifier == pid && app.bundleIdentifier == "ai.starglint.loginlab")
    let root = AXNode.application(pid: pid)
    let route = ProcessInfo.processInfo.environment["LAB_ROUTE"]
    let rail = route == "ticket" || route == "theme"
    if !rail, !app.isActive, let url = app.bundleURL {
        let opened = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        try #require(opened.processIdentifier == pid)
    }
    try await Task.sleep(for: .milliseconds(450))
    try #require(rail || Apps.frontmost?.processIdentifier == pid)
    let w = try #require(root.windows.first { $0.title == "Starglint · LoginLab" })
    var area = w.first { $0.role == "AXWebArea" }
    for _ in 0..<6 where area == nil {
        try await Task.sleep(for: .milliseconds(350))
        area = w.first { $0.role == "AXWebArea" }
    }
    let web = try #require(area)
    if rail {
        func find(_ role: String, _ name: String) -> AXNode? {
            web.first { $0.role == role && ($0.title == name || $0.label == name) }
        }
        let theme = find("AXPopUpButton", "테마열차 선택")
        if route == "theme" {
            try #require(theme != nil)
            print("LAB theme detected")
            return
        }
        try #require(theme == nil && find("AXButton", "열차 조회하기") != nil)
        let button = try #require(find("AXButton", "출발역 선택"))
        try #require(button.pid == pid)
        let executor = Executor(mode: .background, targetApp: "ai.starglint.loginlab")
        func press(_ node: AXNode) throws {
            try #require(node.pid == pid && !app.isTerminated)
            let snap = try #require(ElementReader.snapshot(node))
            let result = executor.executeElement(.pressElement(n: 1), node: node, expected: snap,
                                                 mapping: nil, axOnly: true)
            print("LAB press", result.ok, result.error ?? result.via)
            try #require(result.ok)
        }
        try press(button)
        try await Task.sleep(for: .seconds(1))
        let station = try #require(find("AXLink", "대전"))
        try #require(station.pid == pid)
        try press(station)
        try await Task.sleep(for: .milliseconds(800))
        try #require(find("AXTextField", "출발역")?.value == "대전")
        try press(try #require(find("AXButton", "도착역 선택")))
        try await Task.sleep(for: .seconds(1))
        try press(try #require(find("AXLink", "서울")))
        try await Task.sleep(for: .milliseconds(800))
        try #require(find("AXTextField", "출발역")?.value == "대전")
        try #require(find("AXTextField", "도착역")?.value == "서울")
        print("LAB general ticket form verified, 대전 → 서울")
        return
    }
    var fields = [AXNode]()
    _ = web.first { n in if n.isText { fields.append(n) }; return false }
    try #require(fields.count == 2)
    let expected = Set((ProcessInfo.processInfo.environment["LAB_CHOICES"] ?? "").split(separator:",").map(String.init))
    for (i,n) in fields.enumerated() {
        let rect = try #require(n.frame)
        print("LAB field",i,"secure",n.isSecure,"role",n.role,"subrole",n.subrole)
        #expect(n.isSecure)
        let d = try #require(Displays.containing(CGPoint(x:rect.midX,y:rect.midY)))
        let m = Displays.mapping(for:d)
        let shot = try #require(m.toShot(rect.midX,rect.midY))
        try #require(Apps.frontmost?.processIdentifier == pid)
        try #require(AXNode.systemWide.element(at: CGPoint(x: rect.midX, y: rect.midY))?.pid == pid)
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let state = AppState(store:defaults)
        let client = ClientSession(config: SessionConfig())
        state.session=client
        state.wire(client)
        client.frames[10]=m
        // No commands, credentials or simulated sensitive classification. Only
        // the point is supplied. Starglint must identify the field locally.
        client.handle(Envelope(type: EventType.safetyStarted, ts: 0,
            data: ["cmd_id":"test","frame_seq":10,"target":["x":.number(Double(shot.x)),"y":.number(Double(shot.y))]]))
        client.handle(Envelope(type: EventType.safetyFinished, ts: 1,
            data: ["cmd_id":"test","outcome":"allow"]))
        let received = state.manualStep
        let step = try #require(received)
        let choices = step.visibleLoginChoices().compactMap { $0.quickProvider }
        print("LAB verified",step.verifiedFrame() == rect,"choices",choices)
        #expect(step.verifiedFrame() == rect && Set(choices) == expected)
        let panel=ManualPanel()
        defer { panel.hide() }
        panel.present(step) { Issue.record("unexpected resume") }
        try await Task.sleep(for:.milliseconds(470))
        print("LAB visible rings",panel.highlights.filter{$0.isVisible}.count,"posted",client.executor.postedCount)
        #expect(panel.highlights.count == max(1,expected.count) && panel.highlights.allSatisfy{$0.isVisible && $0.ignoresMouseEvents})
        for field in fields {
            let bounds = try #require(field.frame.flatMap(ManualPanel.cocoa))
            #expect(!panel.card.frame.intersects(bounds))
        }
        if expected.isEmpty {
            #expect(panel.loginInstruction.contains("직접 입력") && !panel.loginInstruction.contains("간편 로그인"))
        } else {
            #expect(expected.allSatisfy { panel.loginInstruction.contains($0) })
        }
        state.connect()
        if state.manualStep != nil { state.ask("LAB") }
        client.resumeInput()
        #expect(state.session == nil && client.sealed && client.stopped && state.pendingText.isEmpty && client.executor.postedCount == 0)
        if i == 0 {
            panel.hide()
            try await Task.sleep(for: .milliseconds(220))
        }
        if i == 1 {
            let frame = try #require(w.frame)
            var p = CGPoint(x:frame.minX-30,y:frame.minY)
            let move = try #require(AXValueCreate(.cgPoint,&p))
            try #require(w.set(kAXPositionAttribute,move))
            try await Task.sleep(for:.milliseconds(460))
            #expect(panel.highlights.allSatisfy{!$0.isVisible} && state.manualStep != nil)
        }
    }
}
