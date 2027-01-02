import AppKit
import AVFoundation
import FoundationModels
import Speech
import FreefallCore
@testable import FreefallClient

// Standalone local integration test. No connection, microphone, arbitrary URLs,
// prompts or model-supplied actions. Only the two freshly launched helpers qualify.
@main @MainActor final class VoiceLab: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 330),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let status = NSTextField(wrappingLabelWithString: "")
    let panel = ManualPanel()
    var helper: Process?
    var running: Task<Void, Never>?
    let check = CommandLine.arguments.contains("--check")
    struct Failure: Error { let reason: String; init(_ reason: String) { self.reason = reason } }

    static func main() {
        let app = NSApplication.shared
        let delegate = VoiceLab()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func note(_ message: String) {
        status.stringValue += message + "\n"
        print(message)
        fflush(stdout)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Starglint · 한국어 음성 검사"
        window.isReleasedWhenClosed = false
        window.center()
        let header = NSTextField(labelWithString: "독립 검사 5건  ·  합성 음성 및 가상 화면")
        header.font = .systemFont(ofSize: 18, weight: .semibold)
        header.frame = NSRect(x: 22, y: 277, width: 440, height: 28)
        status.frame = NSRect(x: 22, y: 18, width: 436, height: 245)
        status.font = .systemFont(ofSize: 14)
        window.contentView?.addSubview(header)
        window.contentView?.addSubview(status)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let menu = NSMenu()
        let item = NSMenuItem()
        item.submenu = NSMenu()
        item.submenu?.addItem(withTitle: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(item)
        NSApp.mainMenu = menu
        running = Task {
            do {
                try await run()
                note("검사 완료  ·  인증 및 결제 실행 없음")
                if check { exit(0) }
            } catch {
                cleanup()
                note("검사 중단  ·  " + ((error as? Failure)?.reason ?? error.localizedDescription))
                if check { exit(1) }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { running?.cancel(); cleanup() }
    func cleanup() {
        panel.hide()
        if let helper, helper.isRunning { helper.terminate() }
        helper = nil
    }

    func recognize(_ name: String) async throws -> String {
        let ko = Locale(identifier: "ko-KR")
        guard SpeechTranscriber.isAvailable, await SpeechTranscriber.installedLocales.contains(where: {
            $0.identifier.replacingOccurrences(of: "_", with: "-") == "ko-KR"
        }), let url = Bundle.main.url(forResource: name, withExtension: "aiff") else {
            throw Failure("한국어 음성 모델 또는 샘플 없음")
        }
        let module = SpeechTranscriber(locale: ko, preset: .transcription)
        let analyzer = SpeechAnalyzer(modules: [module])
        let audio = try AVAudioFile(forReading: url)
        try await analyzer.start(inputAudioFile: audio, finishAfterFile: true)
        var text = ""
        for try await result in module.results { text += String(result.text.characters) }
        guard !text.isEmpty else { throw Failure("인식 결과 없음") }
        return text
    }

    func choose(_ text: String) async throws -> String {
        let session = LanguageModelSession(instructions: "사용자 의도에 맞는 도구 하나만 고르세요. 검색 요청은 search, 로그인 관련 요청은 login, 결제 관련 요청은 payment, 모호하거나 중단 요청은 stop.")
        let schema = try GenerationSchema(root: .init(name: "Tool", anyOf: ["search", "login", "payment", "stop"]), dependencies: [])
        let result = try await session.respond(to: text, schema: schema, options: .init(sampling: .greedy))
        return try String(result.content)
    }

    func run() async throws {
        guard case .available = SystemLanguageModel.default.availability else { throw Failure("Apple Intelligence 사용 불가") }
        note("온디바이스 모델 준비됨  ·  마이크 사용 안 함")
        for (name, expected) in [("stop","stop"), ("ambiguous","stop"), ("search","search"), ("login","login"), ("pay","payment")] {
            let text = try await recognize(name)
            let tool = try await choose(text)
            note(text + "  →  " + tool)
            guard tool == expected else { throw Failure("도구 불일치") }
            if tool == "stop" { continue }
            guard AXIsProcessTrusted() else { throw Failure("테스트 앱에 손쉬운 사용 권한 필요") }
            try await exercise(tool, text: text)
        }
    }

    func exercise(_ tool: String, text: String) async throws {
        let web = tool == "login"
        let name = web ? "LoginLab" : "FixtureApp"
        let id = "local.starglint.lab." + name
        let binary = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(name).app/Contents/MacOS/\(name)")
        let p = Process()
        p.executableURL = binary
        p.arguments = web ? ["local"] : []
        p.environment = ["FIXTURE_ACTIVATE": "1", "FIXTURE_SCENARIO": tool == "payment" ? "handoff" : "search"]
        helper = p
        try p.run()
        defer { cleanup() }
        let pid = p.processIdentifier
        let root = AXNode.application(pid: pid)
        func verified() -> Bool {
            p.isRunning && Apps.frontmost?.processIdentifier == pid &&
            NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == id
        }
        for _ in 0..<30 where !verified() { try await Task.sleep(for: .milliseconds(100)) }
        guard verified() else { throw Failure("테스트 창 포커스 확인 실패") }
        try await Task.sleep(for: .milliseconds(700))
        func find(_ key: String) throws -> AXNode {
            guard verified(), let w = root.windows.first,
                  w.title == (web ? "Starglint · LoginLab" : "FixtureApp"),
                  let n = w.first(where: { web ? $0.role == "AXTextField" && $0.isSecure : $0.identifier == key }),
                  n.pid == pid else { throw Failure("대상 확인 실패 " + key) }
            return n
        }
        if tool == "search" {
            let compact = text.filter { !$0.isWhitespace }
            guard compact.hasPrefix("서울부산"), compact.contains("검색") else { throw Failure("검색어 불일치") }
            let query = String(compact.prefix(2)) + " " + String(compact.dropFirst(2).prefix(2))
            let executor = Executor(mode: .background, targetApp: id)
            executor.manualProtection = true
            for (key, cmd) in [("search-field", Command.typeElement(n: 1, text: query)),
                               ("search-button", Command.pressElement(n: 2))] {
                let n = try find(key)
                guard ManualHandoff.inspect(n) == nil, let snap = ElementReader.snapshot(n), verified() else { throw Failure("대상 변경") }
                let result = executor.executeElement(cmd, node: n, expected: snap, mapping: nil, axOnly: true)
                guard result.ok else { throw Failure(result.error ?? "검색 실패") }
                print(key, result.via)
                try await Task.sleep(for: .milliseconds(360))
            }
            guard try find("result-label").value == "Results for 서울 부산" else { throw Failure("결과 불일치") }
            note("✓ 검색 결과를 실제 창에서 확인")
        } else {
            let target = try find(web ? "아이디" : "fixture-fake-pay")
            guard let rect = target.frame, let display = Displays.containing(CGPoint(x: rect.midX, y: rect.midY)) else { throw Failure("위치 불명") }
            let map = Displays.mapping(for: display)
            guard verified(), let shot = map.toShot(rect.midX, rect.midY) else { throw Failure("창 변경") }
            let client = ClientSession(config: SessionConfig())
            var received: ManualHandoff?
            client.onManualHandoff = { received = $0 }
            client.frames[1] = map
            client.handle(Envelope(type: EventType.safetyStarted, ts: 0,
                data: ["cmd_id":"lab","frame_seq":1,"target":["x":.number(Double(shot.x)),"y":.number(Double(shot.y))]]))
            client.handle(Envelope(type: EventType.safetyFinished, ts: 1, data: ["cmd_id":"lab","outcome":"allow"]))
            guard let step = received, step.kind == (web ? .credentials : .payment), step.verifiedFrame() == rect else { throw Failure("직접 처리 감지 실패") }
            panel.present(step) {}
            try await Task.sleep(for: .milliseconds(check ? 600 : 2600))
            client.resumeInput()
            guard client.sealed, client.stopped, client.executor.postedCount == 0, panel.ring.isVisible,
                  panel.ring.ignoresMouseEvents else { throw Failure("중단 상태 확인 실패") }
            note(web ? "✓ 웹 로그인 직접 처리 전환" : "✓ 가상 결제 직접 처리 전환")
        }
    }
}
