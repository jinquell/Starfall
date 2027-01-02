import AppKit
import SwiftUI
import Testing
@testable import FreefallApp
import FreefallCore

/// The widget's marks. With WIDGET_SHEET set to a file it also
/// writes a picture of them.
@MainActor struct WidgetLookTests {
    @Test func recoveryAndCommandFeedback() {
        let state = modelState(UUID().uuidString)
        state.pendingText = ["서울에서 부산", PendingText(text: "history", replay: true)]
        state.failPending("offline")
        #expect(state.draft == "서울에서 부산")
        state.pendingText = ["old"]
        state.failPending("offline")
        #expect(state.draft == "서울에서 부산")
        #expect(AppState.actionLabel("type secret", ok: true, simulated: true) == "모의 실행 · 텍스트 입력 완료")
        #expect(AppState.actionLabel("click 10 10", ok: false, simulated: false) == "클릭 실패")
    }

    @Test func eachAssistantHasItsMark() {
        #expect(ModelMark(provider: "ChatGPT plan", claudeWidget: true) == .claude)
        #expect(ModelMark(provider: "ChatGPT plan", claudeWidget: false) == .chatgpt)
        #expect(ModelMark(provider: "Anthropic", claudeWidget: false) == .claude)
        #expect(ModelMark(provider: "Gemini", claudeWidget: false) == .gemini)
        #expect(ModelMark(provider: "Local", claudeWidget: false) == .local)
        #expect(ModelMark(provider: "Custom", claudeWidget: false) == .other("C"))
    }

    @Test func theMenuOffersWhatThisMacCanUse() throws {
        let suite = "ai.freefall.app.assistant-menu-tests"
        let store = UserDefaults(suiteName: suite)!
        store.removePersistentDomain(forName: suite)
        store.set("OpenAI", forKey: "provider")
        store.set("gpt-6-luna", forKey: "model")
        let state = AppState(store: store)
        defer { for k in ["starfall.claudeWidget", "starfall.claudeModel"] { UserDefaults.standard.removeObject(forKey: k) } }
        state.brainIsRunning = { false }
        state.keyIsSaved = { $0 == "GEMINI_API_KEY" || $0 == "OPENAI_API_KEY" }
        state.chatgptSignIn = .chatgpt
        (state.claudeWidget, state.claudeModel, state.localModel) = (false, "", nil)
        func others() -> [String] { AssistantMenu.choices(state)[1].map { String($0.title.prefix { $0 != " " }) } }
        #expect(others() == ["OpenAI", "Gemini", "ChatGPT"])
        state.localModel = "qwen3-vl:4b-instruct"
        #expect(others() == ["OpenAI", "Gemini", "Local", "ChatGPT"])
        #expect(AssistantMenu.choices(state).joined().filter(\.chosen).map(\.title) == ["OpenAI · gpt-6-luna"])
        AssistantMenu.choices(state)[0][1].pick()
        #expect(state.claudeWidget && state.claudeModel == "haiku" && state.provider == "OpenAI")
        #expect(AssistantMenu.choices(state).joined().filter(\.chosen).count == 1)
        AssistantMenu.choices(state)[1][0].pick()
        #expect(!state.claudeWidget && state.model == "gpt-6-luna")
        #expect(AssistantMenu.rows(state) {}.allSatisfy { !$0.title.isEmpty })
    }

    private func modelState(_ suite: String) -> AppState {
        let store = UserDefaults(suiteName: suite)!
        store.removePersistentDomain(forName: suite)
        store.set(ChatGPTPlan.providerName, forKey: "provider")
        store.set("default", forKey: "model")
        let state = AppState(store: store)
        state.brainIsRunning = { false }
        state.lookForModels = {}
        state.keyIsSaved = { $0 == "OPENAI_API_KEY" }
        (state.claudeWidget, state.claudeModel) = (false, "")
        (state.chatgptSignIn, state.chatgptAccount) = (.chatgpt, "me@example.com")
        state.chatgptModels = [.init(id: "gpt-6.1-terra", name: "GPT-6.1 Terra"), .init(id: "gpt-6-sol", name: "GPT-6-Sol")]
        state.agentAccounts = [.claude: .signedIn]
        return state
    }

    @Test func oneRowIsInUseAndAnUnreadyOneDoesNotTakeOver() {
        defer { for k in ["starfall.claudeWidget", "starfall.claudeModel"] { UserDefaults.standard.removeObject(forKey: k) } }
        let state = modelState("ai.freefall.app.model-settings-tests")
        typealias M = ModelSettings
        #expect(M.inUse(state) == .provider(ChatGPTPlan.providerName) && M.ready(M.inUse(state), state))
        #expect(!M.ready(.provider("Local"), state) && !M.ready(.provider("Gemini"), state) && M.ready(.provider("OpenAI"), state))
        AssistantMenu.chatgptModels(state)[1].pick()
        #expect(state.model == "gpt-6-sol" && AssistantMenu.chatgptModels(state).map(\.chosen) == [false, true])
        M.use(.claude, state)
        #expect(state.claudeWidget && AssistantMenu.chatgptModels(state).allSatisfy { !$0.chosen })
        M.use(.provider(ChatGPTPlan.providerName), state)
        #expect(!state.claudeWidget && state.model == "gpt-6-sol")  // the model picked before is kept
        state.localModels = ["holo-3", "llava"]
        M.use(.provider("Local"), state)
        #expect(state.provider == "Local" && state.model == "holo-3")
        #expect(M.suggested(BrainLaunch.provider(named: "OpenAI")).contains("gpt-6.1-terra"))
    }

    @Test func modelSettingsSheet() throws {
        guard let folder = ProcessInfo.processInfo.environment["SETTINGS_SHEET"] else { return }
        defer { for k in ["starfall.claudeWidget", "starfall.claudeModel"] { UserDefaults.standard.removeObject(forKey: k) } }
        for (name, ai) in [("chatgpt", ModelSettings.AI.provider(ChatGPTPlan.providerName)), ("claude", .claude), ("local", .provider("Local")),
                           ("openai", .provider("OpenAI")), ("gemini", .provider("Gemini"))] {
            let state = modelState("ai.freefall.app.model-settings-sheet")
            if ModelSettings.ready(ai, state) { ModelSettings.use(ai, state) }
            let host = NSHostingView(rootView: Form { ModelSettings(state: state, opened: ai) }.formStyle(.grouped).frame(width: 530, height: 640))
            host.frame = NSRect(x: 0, y: 0, width: 530, height: 640)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder + "/set_" + name + ".png"))
        }
    }

    @MainActor @Test func voiceSettingsSheet() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SETTINGS_SHEET"] else { return }
        let state = modelState("ai.freefall.app.voice-settings-sheet")
        state.speechModel = LocalSpeechModel.apple.id
        let host = NSHostingView(rootView: SettingsPage(kind: .voice, state: state))
        host.frame = NSRect(x: 0, y: 0, width: 700, height: 1000)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        try await Task.sleep(for: .seconds(2))
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder + "/set_voice.png"))
    }

    @Test func sheet() throws {
        guard let path = ProcessInfo.processInfo.environment["WIDGET_SHEET"] else { return }
        let marks: [ModelMark] = [.claude, .chatgpt, .gemini, .local, .other("O")]
        let sheet = HStack(spacing: 0) {
            ForEach([Color(white: 0.15), Color(white: 0.93)], id: \.self) { back in
                VStack(alignment: .leading, spacing: 14) {
                    HStack { ForEach(0..<5, id: \.self) { ModelIcon(mark: marks[$0], size: 20) } }
                    HStack { ForEach(0..<5, id: \.self) { ModelIcon(mark: marks[$0], size: 64) } }
                }.padding(16).background(back)
            }
        }
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 2
        let image = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        try #require(image.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }

    /// The widget's glass over a busy page, as the window server draws it.
    @Test func glass() async throws {
        #expect(!CloseMark().path(in: CGRect(x: 0, y: 0, width: 14, height: 14)).isEmpty)
        #expect(!StopMark().path(in: CGRect(x: 0, y: 0, width: 14, height: 14)).isEmpty)
        guard let path = ProcessInfo.processInfo.environment["GLASS_SHEET"] else { return }
        let state = modelState("ai.freefall.app.glass-tests")
        func bar(_ hover: Bool, _ icon: String = "mic.fill") -> some View {
            let ui = ComposerState()
            (ui.hover, ui.icon, ui.title) = (hover, icon, "작업 중")
            return ConversationBar(state: state, ui: ui, close: {}, edit: {}, pick: {}, mic: {}).frame(width: icon == "mic.fill" ? 250 : 128)
        }
        let card = AnswerCardModel()
        card.text = "가장 최근 동영상에 좋아요를 눌렀습니다."
        var stop = Nebula(mood: .acting)
        for _ in 0..<40 { stop.advance(0.03, mood: .acting, voice: 0) }
        let sheet = VStack(spacing: 12) {
            HStack(spacing: 24) { bar(false); bar(true) }
            HStack(spacing: 24) {
                ForEach([0.0, 1.0], id: \.self) { s in Canvas { Nebula.draw(&$0, size: $1, nebula: stop, stop: s) }.frame(width: 112, height: 104) }
                bar(false, "stop.fill")
            }
            AnswerCard(model: card) {}.frame(width: 560, height: 76)
        }.padding(24).background {
            HStack(spacing: 0) {
                LinearGradient(colors: [.orange, .pink, .purple], startPoint: .top, endPoint: .bottom)
                    .overlay(Text(String(repeating: "오늘의 최신 영상 라면 월드컵 ", count: 40)).font(.system(size: 15)).foregroundStyle(.white))
                Color.white.overlay(Text(String(repeating: "문서 본문입니다. The quick brown fox. ", count: 40)).font(.system(size: 14)).foregroundStyle(.black))
            }
        }
        let host = NSHostingView(rootView: sheet)
        let window = GlassPanel(contentRect: NSRect(origin: CGPoint(x: 60, y: 60), size: host.fittingSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        #expect(window.responds(to: Selector(("_hasActiveAppearance"))))
        window.hidesOnDeactivate = false
        window.orderBack(nil)
        try await Task.sleep(nanoseconds: 1_200_000_000)
        typealias Shot = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let shot = unsafeBitCast(try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")), to: Shot.self)
        let image = try #require(shot(.null, 8, UInt32(window.windowNumber), 1)).takeRetainedValue()
        window.orderOut(nil)
        try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }

    @Test func answerCards() throws {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 900)
        let texts = ["트랙패드 설정을 보고 있습니다.", "트랙패드의 탭하여 클릭하기가 꺼져 있어서 켜고, 확인까지 마쳤습니다.",
                     "맥을 처음 쓰시기 편하도록 설정을 살펴보고 두 가지를 바꿨습니다. 트랙패드의 탭하여 클릭하기는 꺼져 있어서 켰습니다. Dock은 자동으로 숨겨져 있어서 항상 보이게 했습니다. 배터리 잔량(%)은 이미 표시되고 있어 그대로 두었습니다. 글자가 작게 보이시면 화면 크기도 키워 드릴까요?"]
        var top: CGFloat = 10
        var shots: [(NSBitmapImageRep, CGFloat)] = []
        for text in texts {
            let model = AnswerCardModel(), words = AnswerLayout.sentences(text), fit = AnswerLayout.card(words, in: screen)
            (model.text, model.scrolls) = (words, fit.scrolls)
            let host = NSHostingView(rootView: AnswerCard(model: model) {})
            host.sizingOptions = []
            host.frame = NSRect(origin: .zero, size: fit.size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            // The words need no more room than the card has.
            let ideal = NSHostingView(rootView: AnswerCard(model: model) {}.frame(width: fit.size.width).fixedSize(horizontal: false, vertical: true)).fittingSize
            #expect(ideal.height <= fit.size.height + 1)
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            shots.append((rep, top))
            top += fit.size.height + 14
        }
        guard let path = ProcessInfo.processInfo.environment["ANSWER_CARDS"] else { return }
        let size = NSSize(width: 1260, height: top)
        let out = NSImage(size: size, flipped: true) { all in
            NSColor(white: 0.75, alpha: 1).setFill()
            all.fill()
            for (r, y) in shots {
                r.draw(in: NSRect(x: 10, y: y, width: r.size.width, height: r.size.height), from: .zero, operation: .sourceOver,
                       fraction: 1, respectFlipped: true, hints: nil)
            }
            return true
        }
        let tiff = try #require(out.tiffRepresentation), picture = try #require(NSBitmapImageRep(data: tiff))
        try #require(picture.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }

    /// The real widget views, laid out by AppKit in a window that is never shown.
    @Test func bars() throws {
        guard let path = ProcessInfo.processInfo.environment["WIDGET_BARS"] else { return }
        let store = UserDefaults(suiteName: "ai.freefall.app.listening-watch-tests")!
        let state = AppState(store: store)
        let ui = ComposerState()
        defer { UserDefaults.standard.removeObject(forKey: "starfall.claudeWidget") }
        var shots: [NSBitmapImageRep] = []
        for (icon, size, busy) in [("mic.fill", NSSize(width: 250, height: 58), false), ("mic.fill", NSSize(width: 250, height: 58), true),
                                   ("waveform", NSSize(width: 128, height: 126), true),
                                   ("stop.fill", NSSize(width: 128, height: 126), true)] {
            ui.icon = icon
            ui.title = icon == "waveform" ? "듣는 중" : "작업 중"
            state.claudeWidget = busy
            ui.hover = icon == "mic.fill" && busy
            let host = NSHostingView(rootView: ConversationBar(state: state, ui: ui, close: {}, edit: {}, pick: {}, mic: {}).background(Color(white: 0.8)))
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            shots.append(rep)
        }
        let out = NSImage(size: NSSize(width: 640, height: 280), flipped: true) { _ in
            NSColor(white: 0.8, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 640, height: 280).fill()
            for (i, r) in shots.enumerated() {
                r.draw(in: NSRect(x: CGFloat(i % 2) * 320 + 8, y: CGFloat(i / 2) * 90 + 4, width: r.size.width, height: r.size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            return true
        }
        let tiff = try #require(out.tiffRepresentation), picture = try #require(NSBitmapImageRep(data: tiff))
        try #require(picture.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}

extension WidgetLookTests {
    @Test func composerPreview() async throws {
        guard let path = ProcessInfo.processInfo.environment["STARGLINT_COMPOSER_PREVIEW"] else { return }
        func sample(_ draft: String, _ level: Double, orb: Bool = false) -> some View {
            let state = modelState(UUID().uuidString)
            state.draft = draft
            state.overlay.model.setMicLevel(level)
            let ui = ComposerState()
            ui.icon = orb ? "waveform" : "compose"
            ui.title = "듣는 중"
            ui.editing = !orb
            return ConversationBar(state: state, ui: ui, close: {}, edit: {}, pick: {}, mic: {}, solid: true)
                .frame(width: orb ? 128 : ComposerLayout.width(draft))
        }
        let rows: [AssistantMenu.Row] = [
            .init(title: "Claude · 기본", mark: .claude, pick: {}),
            .init(title: "Claude Sonnet · 균형", mark: .claude, pick: {}),
            .init(title: "ChatGPT · 기본", mark: .chatgpt, chosen: true, separator: true, pick: {}),
            .init(title: "Local · " + String(repeating: "긴 모델 이름 ", count: 5) + "4B", mark: .local, pick: {}),
            .init(title: "모델 더 보기…", separator: true, pick: {})
        ]
        let menu = ModelPickerList(rows)
        let idle = modelState(UUID().uuidString)
        idle.draft = "서울에서 부산"
        let hovered = ComposerState()
        hovered.hover = true
        let sheet = VStack(spacing: 14) {
            Text("기본 상태와 닫기 버튼").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 14) {
                ConversationBar(state: idle, ui: ComposerState(), close: {}, edit: {}, pick: {}, mic: {}, solid: true).frame(width: 250)
                ConversationBar(state: idle, ui: hovered, close: {}, edit: {}, pick: {}, mic: {}, solid: true).frame(width: 250)
            }
            Text("첫 명령 대기").font(.system(size: 13, weight: .semibold))
            sample("", 0.32)
            Text("긴 문장 입력").font(.system(size: 13, weight: .semibold))
            sample("서울에서 부산까지 가는 오전 열차를 찾아줘", 0.87)
            Text("후속 음성 대기").font(.system(size: 13, weight: .semibold))
            sample("", 0.67, orb: true)
            Text("모델 선택").font(.system(size: 13, weight: .semibold))
            VStack(spacing: 2) {
                ConversationBar(state: idle, ui: ComposerState(), close: {}, edit: {}, pick: {}, mic: {}, solid: true)
                    .frame(width: 250)
                ModelPickerView(list: menu, solid: true) { _ in }.frame(width: 250, height: 162)
            }
        }.padding(.vertical, 32).frame(width: 580)
        .background(LinearGradient(colors: [Color(red: 0.11, green: 0.14, blue: 0.22),
                                           Color(red: 0.22, green: 0.19, blue: 0.32)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .environment(\.colorScheme, .dark)
        let w = SelfTest.window(sheet)
        try await Task.sleep(for: .milliseconds(700))
        SelfTest.png(w, to: URL(fileURLWithPath: path))
        w.orderOut(nil)
    }
}

@MainActor @Test func pickerFitsAndAcceptsKeyboardSelection() throws {
    let long = String(repeating: "아주 긴 모델 이름 ", count: 40)
    let rows: [AssistantMenu.Row] = [.init(title: "A", chosen: true, pick: {}), .init(title: long, pick: {})]
    let list = ModelPickerList(Array(repeating: rows, count: 15).flatMap { $0 })
    for screen in [CGRect(x: -1280, y: 10, width: 1280, height: 800), CGRect(x: 0, y: 0, width: 230, height: 400)] {
        for d in WidgetDock.allCases {
            let anchor = d.rect(in: screen, expanded: false)
            let r = list.rect(anchor: anchor, screen: screen)
            #expect(screen.insetBy(dx: 8, dy: 8).contains(r) && !anchor.intersects(r) && r.width <= 250)
        }
    }
    list.move(-1)
    #expect(list.cursor == 29)
    list.move(1)
    #expect(list.cursor == 0)
    guard ProcessInfo.processInfo.environment["STARGLINT_COMPOSER_PANEL"] == "1" else { return }
    let panel = ModelPickerPanel()
    let screen = try #require(NSScreen.main).visibleFrame
    let anchor = WidgetDock.bottomRight.rect(in: screen, expanded: false)
    var picks = [String]()
    panel.show(rows: rows, anchor: anchor, screen: screen) { row in picks.append(row?.title ?? "") }
    for key: UInt16 in [125, 36] {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key))
        panel.sendEvent(event)
    }
    #expect(picks == [long] && !panel.opened)
}

@Test func dropletIsInsidePanelAndClearOfText() {
    let bounds = CGRect(x: 0, y: 0, width: 250, height: 58)
    let hit = WidgetOutline.closeArea(in: bounds)
    #expect(hit.width == 30 && hit.maxX < 36 && hit.maxY == bounds.maxY)
    let closed = WidgetOutline(drop: 0).path(in: bounds)
    #expect(!closed.contains(CGPoint(x: 8, y: 8)))
    for i in 0...10 {
        let p = WidgetOutline(drop: CGFloat(i)/10).path(in: bounds)
        #expect(bounds.insetBy(dx: 1, dy: 1).contains(p.boundingRect))
    }
    let open = WidgetOutline(drop: 1).path(in: bounds)
    #expect(open.contains(CGPoint(x: 8, y: 8)))
    for i in 0...40 {
        let t = CGFloat(i)/40
        #expect(open.contains(CGPoint(x: 15 + 90*t, y: 15 + 14*t)))
    }
}
