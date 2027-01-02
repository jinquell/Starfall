import AppKit
import Combine
import FreefallClient
import SwiftUI

enum WidgetDock: String, CaseIterable {
    case topLeft = "왼쪽 상단", top = "상단 중앙", topRight = "오른쪽 상단"
    case left = "왼쪽 중앙", right = "오른쪽 중앙"
    case bottomLeft = "왼쪽 하단", bottom = "하단 중앙", bottomRight = "오른쪽 하단"

    func rect(in frame: CGRect, expanded: Bool, active: Bool = false, horizontal: CGFloat? = nil, editorWidth: CGFloat = 250) -> CGRect {
        let margin: CGFloat = 12
        let width = min(active ? 128 : (expanded ? editorWidth : 250), max(0, frame.width - 2 * margin))
        let height: CGFloat = active ? 126 : 58
        let x, y: CGFloat
        switch self {
        case .topLeft, .left, .bottomLeft: x = frame.minX + margin
        case .topRight, .right, .bottomRight: x = frame.maxX - margin - width
        default: x = (frame.midX - width/2).rounded()
        }
        switch self {
        case .topLeft, .top, .topRight: y = frame.maxY - height - margin
        case .bottomLeft, .bottom, .bottomRight: y = frame.minY + margin
        default: y = (frame.midY - height/2).rounded()
        }
        let center = horizontal.map { frame.minX + frame.width * $0 - width/2 } ?? x
        let left = max(frame.minX + margin, min(center, frame.maxX - margin - width))
        return CGRect(x: left.rounded(), y: y, width: width, height: height)
    }
}

enum ComposerLayout {
    static let fontSize: CGFloat = 14
    static let gap: CGFloat = 4
    static let picker: CGFloat = 30
    static let pickerHit: CGFloat = 34

    static func pickerArea(in frame: CGRect) -> CGRect {
        let center = frame.maxX - 11 - action - gap - picker / 2
        return CGRect(x: center - pickerHit / 2, y: frame.midY - pickerHit / 2, width: pickerHit, height: pickerHit)
    }
    static let action: CGFloat = 38
    static let send: CGFloat = 24
    static let closeInset: CGFloat = 14
    static let waveform: CGFloat = 34
    static let caret: CGFloat = 8

    static func measure(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: fontSize)]).width)
    }

    static func prompt(listening: Bool, available: CGFloat) -> String {
        let full = sfText(listening ? "Speak or type" : "How can I help?")
        return measure(full) + caret <= available ? full : sfText("Type here")
    }

    static func width(_ text: String, listening: Bool = true) -> CGFloat {
        let padding: CGFloat = 16 + 3 + (listening ? 12 : 4)
        let controls = action + send + (listening ? waveform + 3 * gap : closeInset + picker + 4 * gap)
        return min(492, max(250, measure(text) + padding + controls + caret))
    }
}

enum AnswerLayout {
    static let font = NSFont.systemFont(ofSize: 23, weight: .semibold)
    static let inset = NSSize(width: 30, height: 20)
    static let closeRoom: CGFloat = 26

    /// One sentence per line; a line wraps only when it is wider than the card may get.
    static func sentences(_ text: String) -> String {
        var result: [String] = []
        for paragraph in text.split(whereSeparator: { $0.isNewline }) {
            let source = String(paragraph)
            source.enumerateSubstrings(in: source.startIndex..<source.endIndex, options: .bySentences) { sentence, _, _, _ in
                let line = (sentence ?? "").trimmingCharacters(in: .whitespaces)
                if !line.isEmpty { result.append(line) }
            }
        }
        return result.joined(separator: "\n")
    }

    /// The card for `text`: as wide as its longest line, as tall as all of
    /// them, up to a part of the screen; beyond that it scrolls.
    static func card(_ text: String, in frame: CGRect) -> (size: NSSize, scrolls: Bool) {
        let side = 2 * inset.width + closeRoom, widest = min(1240, frame.width * 0.8) - side
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 6
        let r = (text as NSString).boundingRect(with: NSSize(width: widest, height: .greatestFiniteMagnitude),
                                                options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                attributes: [.font: font, .paragraphStyle: style])
        let tall = ceil(r.height) + 2 * inset.height + 6, most = floor(frame.height * 0.5)
        return (NSSize(width: min(ceil(r.width), widest) + side + 6, height: min(tall, most)), tall > most)
    }

    static func shows(_ title: String) -> Bool {
        title != "듣는 중" && title != "내 요청"
    }

    static func rect(frame: CGRect, point: CGPoint?, widget: CGRect, size: CGSize) -> CGRect {
        let safe = frame.insetBy(dx: 8, dy: 8)
        func centered(_ x: CGFloat, _ y: CGFloat) -> CGRect {
            CGRect(x: min(max(safe.minX, x - size.width/2), safe.maxX - size.width),
                   y: y, width: size.width, height: size.height)
        }
        let bar = widget.insetBy(dx: -6, dy: -6)
        if let point, frame.contains(point) {
            for y in [point.y - 36 - size.height, point.y + 36] {
                var candidate = centered(point.x, y)
                if candidate.intersects(bar) {
                    candidate.origin.y = y < point.y ? bar.minY - size.height - 4 : bar.maxY + 4
                }
                if abs(candidate.midY - point.y) < size.height/2 + 96,
                   !candidate.contains(point), safe.contains(candidate), !candidate.intersects(bar) { return candidate }
            }
        }
        var fallback = centered(frame.midX, safe.minY + 32)
        if fallback.intersects(bar) { fallback.origin.y = bar.maxY + 8 }
        fallback.origin.y = min(fallback.minY, safe.maxY - size.height)
        return fallback
    }
}

final class AnswerCardModel: ObservableObject {
    @Published var text = ""
    @Published var scrolls = false
}

/// The answer, or what Claude does right now, on one card.
struct AnswerCard: View {
    @ObservedObject var model: AnswerCardModel
    let dismiss: () -> Void
    private var words: some View {
        Text(verbatim: model.text)
            .font(Font(AnswerLayout.font as CTFont)).lineSpacing(6).foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, AnswerLayout.inset.width)
            .padding(.trailing, AnswerLayout.inset.width + AnswerLayout.closeRoom)
            .padding(.vertical, AnswerLayout.inset.height)
            .id(model.text).transition(.opacity)
    }
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if model.scrolls { ScrollView { words } } else { words }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            Button(action: dismiss) {
                CloseMark().fill(.white.opacity(0.85)).frame(width: 15, height: 15)
                    .frame(width: 40, height: 40).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(8).accessibilityLabel(sfText("Dismiss all")).help(sfText("Dismiss all"))
        }
        .modifier(CardGlass())
    }
}

/// A panel whose glass is always the live one. macOS draws glass in a window
/// that is not active as a flat grey: no bending, no lit rim, no tint. This
/// panel never takes the keyboard, so it would always look that way. Should a
/// later macOS stop asking, only the flat look comes back.
class GlassPanel: NSPanel {
    @objc(_hasActiveAppearance) func drawsActiveGlass() -> Bool { true }
}

private final class OrbPanel: GlassPanel {
    var nebula = false
    var initialListening = false
    var editing = false
    override func resignKey() {
        super.resignKey()
        if editing { closeText?() }
    }
    override var canBecomeKey: Bool { editing }
    var typeText: (() -> Void)?
    var pickModel: (() -> Void)?
    var pressModel: ((Bool) -> Void)?
    var closeText: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { closeText?() }
    var hideWidget: (() -> Void)?
    var tapped: (() -> Void)?
    private var start: CGPoint?
    private var dragging = false
    private var originX: CGFloat = 0
    var moved: ((CGFloat) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if editing {
            if event.type == .keyDown && (firstResponder as? NSTextView)?.hasMarkedText() != true {
                if event.keyCode == 53 { closeText?(); return }
                if !initialListening && event.keyCode == 125 && event.modifierFlags.contains(.option) {
                    pickModel?()
                    return
                }
            }
            super.sendEvent(event)
            return
        }
        switch event.type {
        case .leftMouseDown:
            start = convertPoint(toScreen: event.locationInWindow)
            pressModel?(!nebula && !initialListening && ComposerLayout.pickerArea(in: frame).contains(convertPoint(toScreen: event.locationInWindow)))
            originX = frame.minX
            dragging = false
        case .leftMouseDragged, .leftMouseUp:
            guard let start else { return }
            let p = convertPoint(toScreen: event.locationInWindow)
            let dx = p.x - start.x, dy = p.y - start.y
            if hypot(dx, dy) >= 5 { dragging = true }
            if dragging || event.type == .leftMouseUp { pressModel?(false) }
            if dragging, let f = (screen ?? NSScreen.main)?.visibleFrame {
                let x = min(max(f.minX + 12, originX + dx), f.maxX - frame.width - 12)
                setFrameOrigin(CGPoint(x: x.rounded(), y: frame.minY))
                if event.type == .leftMouseUp {
                    self.start = nil
                    moved?((frame.midX - f.minX) / f.width)
                }
                return
            }
            if event.type == .leftMouseUp {
                self.start = nil
                if nebula {
                    if !dragging { tapped?() }
                    return
                }
                if !dragging && !initialListening && WidgetOutline.closeArea(in: frame).contains(start) {
                    hideWidget?()
                    return
                }
                if !dragging && abs(start.y - frame.midY) <= 20 {
                    let dx = start.x - frame.midX
                    if initialListening {
                        if dx >= 76 { tapped?() } else { typeText?() }
                        return
                    }
                    let area = ComposerLayout.pickerArea(in: frame)
                    if area.contains(start) {
                        if area.contains(p) { pickModel?() }
                    } else if start.x >= area.maxX && start.x < frame.maxX - 8 {
                        tapped?()
                    } else if start.x < area.minX && start.x > frame.minX + 8 {
                        typeText?()
                    }
                }
            }
        default: super.sendEvent(event)
        }
    }
}

/// Keep the compact control independent of pointer and per-frame pose updates.
final class VoiceWidget {
    private let panel = OrbPanel(contentRect: NSRect(x: 0, y: 0, width: 250, height: 58),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var updates: AnyCancellable?
    private let state: AppState
    private let presentation = ComposerState()
    private let picker = ModelPickerPanel()
    private var layoutUpdates = Set<AnyCancellable>()
    private var visibilityGeneration = 0

    #if DEBUG
    var testPanel: NSPanel { panel }
    var testIcon: String { presentation.icon }
    var testPicker: ModelPickerPanel { picker }
    func testPickButton() { panel.pickModel?() }
    func testMicrophoneButton() { panel.tapped?() }
    #endif

    func reveal() {
        state.showWidget = true
        updateVisibility()
        panel.orderFrontRegardless()
        if panel.editing { panel.makeKey() }
        else if state.initialListening || (presentation.icon == "mic.fill" && !state.canStop) { edit() }
    }

    private func updateVisibility() {
        if state.manualStep == nil && (state.showWidget || presentation.icon != "mic.fill") {
            visibilityGeneration &+= 1
            panel.ignoresMouseEvents = false
            if !panel.isVisible { presentation.visible = false; place(); panel.orderFrontRegardless() }
            presentation.visible = true
        } else {
            picker.dismiss()
            closeEditor()
            presentation.hover = false
            guard presentation.visible else { return }
            presentation.visible = false
            panel.ignoresMouseEvents = true
            visibilityGeneration &+= 1
            let token = visibilityGeneration
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { panel.orderOut(nil); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                guard let self, self.visibilityGeneration == token else { return }
                self.panel.orderOut(nil)
            }
        }
    }
    private var horizontal: CGFloat? {
        (UserDefaults.standard.object(forKey: "starfall.horizontal") as? NSNumber).map { CGFloat($0.doubleValue) }
    }
    private func fitEditor(_ text: String) {
        guard panel.editing, !panel.nebula, let f = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let target = state.widgetDock.rect(in: f, expanded: true, horizontal: horizontal, editorWidth: ComposerLayout.width(text, listening: state.initialListening))
        if target != panel.frame { resize(target) }
    }
    private func place() {
        picker.dismiss()
        guard let frame = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        panel.setFrame(state.widgetDock.rect(in: frame, expanded: panel.editing, active: panel.nebula, horizontal: horizontal, editorWidth: ComposerLayout.width(state.draft, listening: state.initialListening)), display: true)
        layoutCaptions()
    }
    private func resize(_ frame: CGRect) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.setFrame(frame, display: true)
            return
        }
        // Retarget while text is changing without blocking the field editor.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        }
    }
    private func closeEditor() {
        guard panel.editing else { return }
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() {
            let composed = editor.string
            editor.unmarkText()
            state.draft = composed
        }
        panel.editing = false
        presentation.editing = false
        panel.resignKey()
        if let f = (panel.screen ?? NSScreen.main)?.visibleFrame { resize(state.widgetDock.rect(in: f, expanded: false, active: panel.nebula, horizontal: horizontal)) }
    }
    private func edit() {
        guard !panel.editing, state.manualStep == nil, state.overlay.model.confirm == nil,
              state.initialListening || (!state.live && !state.listening && !state.conversation && !panel.nebula) else { return }
        panel.editing = true
        fitEditor(state.draft)
        panel.makeKeyAndOrderFront(nil)
        presentation.editing = true
    }
    private var subtitles: AnyCancellable?
    private let captionPanel: NSPanel = {
        let window = GlassPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.animationBehavior = .none
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.sharingType = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return window
    }()
    private let card = AnswerCardModel()
    private var working = false  // the card shows progress, not an answer
    private var answerScreen: NSScreen?

    private func dismissCaptions() {
        working = false
        captionPanel.orderOut(nil)
    }

    private func layoutCaptions(animated: Bool = false) {
        let current = NSScreen.screens.first { $0 == answerScreen }
        guard let frame = (current ?? panel.screen ?? NSScreen.main)?.visibleFrame, !card.text.isEmpty else { return }
        let fit = AnswerLayout.card(card.text, in: frame)
        card.scrolls = fit.scrolls
        let to = AnswerLayout.rect(frame: frame, point: nil, widget: panel.frame, size: fit.size)
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            captionPanel.setFrame(to, display: true)
            return
        }
        NSAnimationContext.runAnimationGroup { step in
            step.duration = 0.3
            step.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            captionPanel.animator().setFrame(to, display: true)
        }
    }

    private func display(_ caption: AppState.Caption?) {
        guard let caption else {  // a new turn, or stopped: what it was doing is over
            if working { dismissCaptions() }
            return
        }
        guard AnswerLayout.shows(caption.title) else { return }
        let text = AnswerLayout.sentences(caption.text)
        guard !text.isEmpty else { return }
        working = caption.title == "진행"
        let point = caption.point.map { CGPoint(x: $0.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - $0.y) }
        answerScreen = point.flatMap { p in NSScreen.screens.first { $0.frame.contains(p) } } ?? panel.screen ?? NSScreen.main
        if captionPanel.contentView as? NSHostingView<AnswerCard> == nil {
            let host = NSHostingView(rootView: AnswerCard(model: card) { [weak self] in self?.dismissCaptions() })
            host.sizingOptions = []
            captionPanel.contentView = host
        }
        // The card on screen grows or shrinks to the new words.
        let shown = captionPanel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(shown ? .easeOut(duration: 0.2) : nil) { card.text = text }
        layoutCaptions(animated: shown)
        captionPanel.orderFrontRegardless()
    }

    init(_ state: AppState) {
        self.state = state
        presentation.visible = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.hideWidget = { [weak self] in
            guard let self, self.presentation.icon == "mic.fill" else { return }
            self.state.showWidget = false
        }
        state.$manualStep.receive(on: DispatchQueue.main).sink { [weak self] step in
            if step != nil { self?.dismissCaptions() }
            self?.updateVisibility()
        }.store(in: &layoutUpdates)
        state.$showWidget.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateVisibility() }.store(in: &layoutUpdates)
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false  // the glass casts its own
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.sharingType = .none
        panel.isMovableByWindowBackground = false
        panel.isMovable = false
        panel.closeText = { [weak self] in self?.closeEditor() }
        panel.moved = { [weak self] fraction in
            UserDefaults.standard.set(Double(fraction), forKey: "starfall.horizontal")
            self?.place()
        }
        state.$widgetDock.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            UserDefaults.standard.removeObject(forKey: "starfall.horizontal")
            self?.place()
        }
            .store(in: &layoutUpdates)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.place() }.store(in: &layoutUpdates)
        state.$draft.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }
            self.fitEditor((self.panel.firstResponder as? NSTextView)?.string ?? self.state.draft)
        }.store(in: &layoutUpdates)
        NotificationCenter.default.publisher(for: NSText.didChangeNotification).sink { [weak self] notification in
            guard let self, let editor = notification.object as? NSTextView, editor.window === self.panel else { return }
            self.fitEditor(editor.string)
        }.store(in: &layoutUpdates)
        let model = state.overlay.model
        updates = state.$listening.combineLatest(model.$state, model.$confirm.map { $0 != nil }.removeDuplicates(), state.$live)
            .combineLatest(state.$claudeTicket, state.$submittedTurn.combineLatest(state.$settlingSpeech), state.$conversation)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                // Read one current snapshot after all @Published changes for the turn.
                let listening = self.state.listening, live = self.state.live, ticket = self.state.claudeTicket
                let phase = model.state, confirming = model.confirm != nil
                let composing = (self.panel.firstResponder as? NSTextView)?.hasMarkedText() == true
                let initial = self.state.initialListening && (!self.state.settlingSpeech || composing || !self.state.draft.isEmpty)
                let busy = ticket != nil || phase == .thinking || phase == .working || phase == .waiting || (self.state.conversation && !listening)
                let title = confirming ? "승인 대기" : live ? "Live" : listening ? "듣는 중" :
                    phase == .thinking ? "생각 중" : phase == .working ? "작업 중" :
                    phase == .waiting ? "입력 대기" : busy ? "생각 중" : phase == .error ? "다시 시도" : "음성 명령"
                let icon = confirming ? "hand.raised.fill" : initial ? "compose" : listening || live ? "waveform" :
                    busy ? "stop.fill" : "mic.fill"
                let orb = icon != "mic.fill" && !initial
                let changed = self.panel.nebula != orb
                self.panel.nebula = orb
                let changedMode = self.panel.initialListening != initial
                self.panel.initialListening = initial
                if changedMode && !orb { self.fitEditor(self.state.draft) }
                if orb || initial { self.picker.dismiss() }
                if orb && self.panel.editing { self.closeEditor() }
                if changed { self.presentation.hover = false }
                self.presentation.icon = icon
                self.presentation.title = title
                if changed, self.panel.isVisible, let frame = (self.panel.screen ?? NSScreen.main)?.visibleFrame {
                    self.resize(self.state.widgetDock.rect(in: frame, expanded: false, active: self.panel.nebula, horizontal: self.horizontal))
                }
                self.updateVisibility()
                self.panel.typeText = { [weak self] in if initial || !busy { self?.edit() } }
            }
        panel.pressModel = { [weak self] in self?.presentation.modelPressed = $0 }
        panel.pickModel = { [weak self] in
            guard let self, self.presentation.icon == "mic.fill", !self.state.canStop,
                  self.state.manualStep == nil, self.state.overlay.model.confirm == nil,
                  let screen = self.panel.screen ?? NSScreen.main else { return }
            if self.picker.opened { self.picker.dismiss(); return }
            let restore = self.panel.editing
            let anchor = self.panel.frame
            self.closeEditor()
            let rows = AssistantMenu.rows(self.state) {
                NSApp.sendAction(#selector(AppDelegate.openSettingsWindow), to: nil, from: nil)
            }
            self.picker.show(rows: rows, anchor: anchor, screen: screen.visibleFrame) { [weak self] row in
                guard let self, !self.state.canStop, self.state.manualStep == nil,
                      self.state.overlay.model.confirm == nil, self.presentation.icon == "mic.fill" else { return }
                if let row, !row.chosen { row.pick() }
                if restore && (row == nil || row?.mark != nil) { self.edit() }
            }
            if !self.state.quietSessions { AssistantMenu.refresh(self.state) }
        }
        if state.manualStep == nil && !state.quietSessions { AssistantMenu.refresh(state) }
        panel.tapped = { [weak self] in
            guard let self, self.state.overlay.model.confirm == nil else { return }
            if self.state.conversation || self.state.listening || self.state.live || self.presentation.icon == "stop.fill" {
                self.state.stop()
            }
            else {
                self.state.beginConversation()
                if self.state.initialListening { self.edit() }
            }
        }
        let bar = ConversationBar(state: state, ui: presentation, close: { [weak self] in self?.closeEditor() },
                                  edit: { [weak self] in self?.panel.typeText?() },
                                  pick: { [weak self] in self?.panel.pickModel?() },
                                  mic: { [weak self] in self?.panel.tapped?() })
        let host = NSHostingView(rootView: bar)
        host.sizingOptions = []
        panel.contentView = host
        subtitles = state.$subtitle.receive(on: DispatchQueue.main).sink { [weak self] in self?.display($0) }
        place()
        updateVisibility()
    }
}

final class ComposerState: ObservableObject {
    @Published var hover = false
    @Published var modelPressed = false
    @Published var editing = false
    @Published var icon = "mic.fill"
    @Published var visible = true
    @Published var title = "말하기"
}

private struct ModelPressStyle: ButtonStyle {
    let tracking: Bool
    let reduceMotion: Bool
    func makeBody(configuration: Configuration) -> some View {
        let down = tracking || configuration.isPressed
        return configuration.label
            .background(.primary.opacity(down ? 0.12 : 0), in: Circle())
            .scaleEffect(down && !reduceMotion ? 0.91 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: down ? 0.08 : 0.15), value: down)
            .frame(width: ComposerLayout.pickerHit, height: ComposerLayout.pickerHit)
            .contentShape(Rectangle())
            .padding(.horizontal, (ComposerLayout.picker - ComposerLayout.pickerHit) / 2)
    }
}

struct ConversationBar: View {
    @ObservedObject var state: AppState
    @ObservedObject var ui: ComposerState
    let close: () -> Void
    let edit: () -> Void
    let pick: () -> Void
    let mic: () -> Void
    var solid = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func submit() {
        guard ui.editing, !orb else { return }
        state.submitDraft(marked: (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true)
        if state.draft.isEmpty { close() }
    }
    @Namespace private var surface
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @ViewState private var modelHover = false

    @ViewBuilder private var controls: some View {
        if orb {
            NebulaControl(model: state.overlay.model, title: sfText(state.listening && state.hearing ? "인식 중" : ui.title),
                          listening: ui.icon == "waveform", canStop: ui.icon != "hand.raised.fill",
                          stop: mic, solid: solid, surface: surface)
                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.92)))
        } else {
            composer
        }
    }

    var body: some View {
        Group {
            if #available(macOS 26.0, *), !opaque && !solid && !reduceMotion {
                GlassEffectContainer(spacing: 0) { controls }
            } else { controls }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.08), value: ui.icon)
        .frame(height: orb ? 126 : 58)
        .scaleEffect(x: ui.visible || reduceMotion ? 1 : 0.32, y: ui.visible || reduceMotion ? 1 : 0.68)
        // A short diagonal descent into place, reversed when dismissed.
        .offset(x: ui.visible || reduceMotion ? 0 : 12, y: ui.visible || reduceMotion ? 0 : -9)
        .opacity(ui.visible ? 1 : 0)
        .accessibilityHidden(!ui.visible)
        .animation(reduceMotion ? nil : (ui.visible ? .spring(duration: 0.28, bounce: 0.14) : .easeIn(duration: 0.16)), value: ui.visible)
    }

    private var orb: Bool { ui.icon != "mic.fill" && ui.icon != "compose" }
    private var mark: ModelMark { ModelMark(provider: state.provider, claudeWidget: state.claudeWidget) }

    private var assistant: String { AssistantMenu.currentName(state) }

    private var pickerButton: some View {
        Button(action: pick) {
            ZStack {
                ModelIcon(mark: mark, size: 16)
                    .id(assistant)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.84)))
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.17), value: assistant)
            .frame(width: 28, height: 28)
            .background(.primary.opacity(modelHover ? 0.15 : 0.055), in: Circle())
            .overlay(Circle().strokeBorder(.primary.opacity(contrast == .increased ? 0.6 : modelHover ? 0.24 : 0.11)))
        }
        .buttonStyle(ModelPressStyle(tracking: ui.modelPressed, reduceMotion: reduceMotion))
        .onHover { over in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { modelHover = over }
        }
        .help(assistant + " · " + sfText("Choose model") + "  ⌥↓")
        .accessibilityLabel(sfText("Choose model") + ", " + assistant)
    }

    private var composer: some View {
        HStack(spacing: ComposerLayout.gap) {
            if ui.icon == "compose" {
                ListeningWave(model: state.overlay.model).frame(width: ComposerLayout.waveform, height: 24)
            } else if ui.icon == "mic.fill" {
                Color.clear.frame(width: ComposerLayout.closeInset, height: 32).accessibilityHidden(true)
            }
            // The editor takes only the space left by the controls. Its intrinsic
            // width (including marked text) must not push the picker off the bar.
            GeometryReader { proxy in
                let hint = ComposerLayout.prompt(listening: ui.icon == "compose", available: proxy.size.width)
                Group {
                    if ui.editing {
                        TextField("", text: $state.draft, prompt: Text(verbatim: hint))
                            .accessibilityLabel(sfText("How can I help?"))
                            .textFieldStyle(.plain).focused($focused).onSubmit(submit)
                            .onAppear { DispatchQueue.main.async { focused = true } }
                    } else {
                        Button(action: edit) {
                            Text(verbatim: state.draft.isEmpty ? hint : state.draft)
                                .foregroundStyle(.primary.opacity(0.85))
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.help(sfText("Click to type"))
                    }
                }
                .font(.system(size: ComposerLayout.fontSize)).lineLimit(1)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
            }
            .frame(height: 32).clipped()
            .transaction { $0.animation = nil }
            if ui.editing && !state.draft.isEmpty {
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 24))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(scheme == .dark ? Color.black : .white,
                                         scheme == .dark ? Color(red: 0.62, green: 0.87, blue: 1) : Color(red: 0.11, green: 0.23, blue: 0.62))
                }.help(sfText("Send"))
                    .frame(width: ComposerLayout.send).accessibilityLabel(sfText("Send"))
            }
            // Beside the microphone: this is who the words go to.
            if ui.icon == "mic.fill" {
                pickerButton.fixedSize()
            }
            Button(action: mic) {
                Image(systemName: ui.icon == "compose" ? "stop.fill" : "mic").font(.system(size: 17, weight: .regular)).foregroundStyle(.primary)
                    .opacity(ui.hover ? 1 : 0.8)
                    .scaleEffect(ui.hover ? 1.06 : 1)
                    .frame(width: ComposerLayout.action, height: 38).contentShape(Rectangle())
            }.disabled(state.live || ui.icon == "hand.raised.fill")
             .accessibilityLabel(sfText(ui.icon == "compose" ? "Stop" : ui.title)).help(ui.icon == "mic.fill" ? sfText("Start conversation") : sfText("Stop"))
        }
        .buttonStyle(.plain).padding(.leading, ui.icon == "compose" ? 12 : 4).padding(.trailing, 3).frame(maxWidth: .infinity).frame(height: 40)
        .padding(.horizontal, 8).frame(height: 58)
        .overlay(alignment: .topLeading) {
            if ui.icon == "mic.fill" {
                Button { state.showWidget = false } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.primary)
                        .scaleEffect(ui.hover || reduceMotion ? 1 : 0.8)
                        .offset(x: ui.hover || reduceMotion ? 0 : 4, y: ui.hover || reduceMotion ? 0 : 5)
                        .opacity(ui.hover ? 1 : 0)
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(sfText("Hide widget")).help(sfText("Hide widget"))
            }
        }
        .modifier(WidgetGlass(shape: WidgetOutline(drop: ui.hover && ui.icon == "mic.fill" ? 1 : 0), solid: solid, surface: surface))
        // A single non-animating hit rectangle spans the capsule and the lobe.
        .contentShape(Rectangle())
        .onHover { over in
            withAnimation(reduceMotion ? nil : .easeOut(duration: over ? 0.16 : 0.13)) {
                ui.hover = over
            }
        }
    }
}

private struct ListeningWave: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var model: BuddyModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.15 : 1.0 / 24)) { _ in
            let level = CGFloat(sqrt(model.rawLevel))
            HStack(spacing: 2) {
                ForEach(0..<9, id: \.self) { i in
                    let weight: CGFloat = [0.28, 0.62, 0.93, 0.52, 1, 0.72, 0.41, 0.81, 0.32][i]
                    Capsule().frame(width: 2, height: 3 + weight * (2 + 18 * level))
                }
            }
            .foregroundStyle(LinearGradient(colors: scheme == .dark
                ? [.cyan, Color(red: 0.77, green: 0.7, blue: 1)]
                : [Color(red: 0.02, green: 0.32, blue: 0.54), .indigo], startPoint: .leading, endPoint: .trailing))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: level)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("듣는 중")
    }
}

private final class NebulaMotion: ObservableObject { @Published var hovering = false }
private struct NebulaControl: View {
    @ObservedObject var model: BuddyModel
    let title: String
    let listening: Bool
    let canStop: Bool
    let stop: () -> Void
    var solid = false
    let surface: Namespace.ID
    @StateObject private var flag = NebulaMotion()
    var body: some View {
        Button(action: { if canStop { stop() } }) {
            VStack(spacing: 0) {
                ZStack {
                    NebulaView(model: model, listening: listening, stopping: flag.hovering && canStop)
                }.frame(width: 112, height: 104).contentShape(Circle())
                Text(verbatim: title).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    .contentTransition(.opacity)
                    .animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.2), value: title)
                    .padding(.horizontal, 9).frame(height: 20).modifier(WidgetGlass(shape: Capsule(), solid: solid, surface: surface))
            }
        }.buttonStyle(.plain)
         .onHover { flag.hovering = $0 }
         .accessibilityLabel(title).help(canStop ? title + " · " + sfText("Click to stop") : title)
    }
}

/// The 8 × 9 pt glass margin doubles as room for a small raised close control.
/// The path has the same topology at rest and on hover. No overlapping circles.
struct WidgetOutline: Shape {
    var drop: CGFloat
    var animatableData: CGFloat {
        get { drop }
        set { drop = newValue }
    }
    static func closeArea(in frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: frame.maxY - 30, width: 30, height: 30)
    }
    func path(in rect: CGRect) -> Path {
        let w = rect.width, t = min(1, max(0, drop))
        func pt(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat = 0, _ dy: CGFloat = 0) -> CGPoint {
            CGPoint(x: rect.minX + x + dx*t, y: rect.minY + y + dy*t)
        }
        var p = Path()
        p.move(to: pt(40, 9))
        p.addLine(to: pt(w-28, 9))
        p.addCurve(to: pt(w-8, 29), control1: pt(w-17, 9), control2: pt(w-8, 18))
        p.addCurve(to: pt(w-28, 49), control1: pt(w-8, 40), control2: pt(w-17, 49))
        p.addLine(to: pt(28, 49))
        p.addCurve(to: pt(8, 29), control1: pt(17, 49), control2: pt(8, 40))
        p.addCurve(to: pt(9.5, 21.3, -5, 0), control1: pt(8, 26.3, 0, -0.6), control2: pt(8.5, 23.7, -2.5, 0.3))
        p.addCurve(to: pt(14, 14.7, -12, 0), control1: pt(10.5, 18.8, -7.5, 0.2), control2: pt(12, 16.5, -10, 0.5))
        p.addCurve(to: pt(28, 9, -13, -7), control1: pt(17.6, 11.2, -15.6, -3.8), control2: pt(22.5, 9, -14.8, -7))
        p.addCurve(to: pt(40, 9), control1: pt(32, 9, -9, -7), control2: pt(36, 9, -7, 0))
        p.closeSubpath()
        return p
    }
}

/// One material per surface. The model button is a control inside the bar,
/// not another sheet of glass sampling the bar underneath it.
struct WidgetGlass<S: Shape>: ViewModifier {
    let shape: S
    var solid = false
    var surface: Namespace.ID? = nil
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let bold = contrast == .increased
        Group {
            if solid || opaque || bold {
                content.background(Color(white: scheme == .dark ? 0.115 : 0.98), in: shape)
            } else if #available(macOS 26.0, *) {
                let tint = scheme == .dark ? Color.black.opacity(0.16) : Color.white.opacity(0.12)
                if let surface, !reduceMotion {
                    content.glassEffect(.regular.tint(tint).interactive(), in: shape)
                        .glassEffectID("conversation", in: surface)
                } else {
                    content.glassEffect(.regular.tint(tint), in: shape)
                }
            } else {
                content.background(.regularMaterial, in: shape)
            }
        }
        .overlay {
            if bold || solid || opaque {
                shape.stroke(.primary.opacity(bold ? 0.72 : 0.22), lineWidth: bold ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The answer card's glass, dark enough for white words over any page.
private struct CardGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        if #available(macOS 26.0, *), !opaque, contrast != .increased {
            content.clipShape(shape).glassEffect(.regular.tint(.black.opacity(0.55)), in: shape).environment(\.colorScheme, .dark)
        } else {
            content.background(Color(white: 0.10), in: shape).overlay(shape.strokeBorder(.white.opacity(contrast == .increased ? 0.72 : 0.22)))
        }
    }
}
