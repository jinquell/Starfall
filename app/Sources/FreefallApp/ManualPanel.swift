import AppKit
import SwiftUI
import FreefallClient

extension ManualHandoff.Kind {
    var pauseReason: String {
        switch self {
        case .credentials: return "로그인·인증 보호로 자동 조작을 멈췄습니다."
        case .payment: return "예약·구매·결제 가능성을 감지해 실행 전에 자동 조작을 멈췄습니다."
        case .signature: return "서명 보호로 자동 조작을 멈췄습니다."
        }
    }
}

/// A separate control surface, never an interactive view over the target.
final class ManualPanel {
    let ring = ManualPanel.extraRing()
    let card = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var watch: Timer?
    private(set) var highlights: [NSPanel] = []
    private var targets: [ManualHandoff] = []
    private(set) var options = LoginOptions()
    var loginInstruction: String { options.instruction }

    init() {
        card.backgroundColor = .clear
        card.isOpaque = false
        card.isReleasedWhenClosed = false
        card.hidesOnDeactivate = false
        card.sharingType = .none
        card.level = .floating
        card.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        card.animationBehavior = .none
        card.isMovableByWindowBackground = true
    }

    func hide() {
        watch?.invalidate()
        watch = nil
        highlights.forEach { $0.orderOut(nil) }
        highlights = []
        targets = []
        options.invalidate()
        ring.orderOut(nil)
        card.orderOut(nil)
    }

    func present(_ step: ManualHandoff, done: @escaping () -> Void) {
        hide()
        options = LoginOptions()
        let choices = step.visibleLoginChoices()
        targets = choices.isEmpty ? [step] : choices
        let rects = targets.compactMap { $0.verifiedFrame().flatMap(Self.cocoa) }
        if rects.count == targets.count { options.names = choices.compactMap { $0.quickProvider } }
        if rects.isEmpty { options.invalidate() }
        let frame = rects.first
        let screen = frame.flatMap { rect in NSScreen.screens.first { $0.visibleFrame.contains(rect) } }
        guard let area = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let host = NSHostingView(rootView: ManualCard(options: options, step: step, done: done))
        card.contentView = host
        let size = host.fittingSize
        var box = CGRect(x: area.midX - size.width / 2, y: area.maxY - size.height - 18,
                         width: size.width, height: size.height)
        // Keep the whole group clear, including the space between adjacent options.
        if let frame {
            let group = rects.reduce(frame) { $0.union($1) }
            var candidates = [CGPoint(x: group.maxX + 16, y: group.midY - size.height/2),
                              CGPoint(x: group.minX - size.width - 16, y: group.midY - size.height/2),
                              CGPoint(x: group.midX - size.width/2, y: group.maxY + 16),
                              CGPoint(x: group.midX - size.width/2, y: group.minY - size.height - 16)]
            // Horizontal login forms can put the password immediately beside the ID.
            if choices.isEmpty && step.kind == .credentials && group.width < 240 {
                candidates = Array(candidates.suffix(2)) + Array(candidates.prefix(2))
            }
            if let fit = candidates.map({ CGRect(origin: $0, size: size).integral })
                .first(where: { area.insetBy(dx: 8, dy: 8).contains($0) }) { box = fit }
            else if group.intersects(box) { box.origin.y = area.minY + 18 }
        }
        card.setFrame(box, display: true)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            card.alphaValue = 0
            card.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                card.animator().alphaValue = 1
            }
        } else { card.alphaValue = 1; card.orderFrontRegardless() }
        NSAccessibility.post(element: card, notification: .announcementRequested,
            userInfo: [.announcement: step.kind.pauseReason, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        guard screen != nil, rects.count == targets.count, rects.allSatisfy({ area.contains($0) && !box.intersects($0) }) else {
            options.invalidate()
            return
        }
        for (index, rect) in rects.enumerated() {
            let border = index == 0 ? ring : Self.extraRing()
            highlights.append(border)
            border.contentView = NSHostingView(rootView: FocusBorder(round: abs(rect.width - rect.height) < 3))
            border.setFrame(rect.insetBy(dx: -3, dy: -3), display: true)
            border.orderFrontRegardless()
        }
        watch = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: true) { [weak self] timer in
            guard let self, self.targets.compactMap({ $0.verifiedFrame().flatMap(Self.cocoa) }) == rects,
                  self.options.names.isEmpty || self.targets.compactMap({ $0.quickProvider }) == self.options.names else {
                timer.invalidate()
                self?.highlights.forEach { $0.orderOut(nil) }
                self?.targets = []
                self?.options.invalidate()
                return
            }
        }
    }

    private static func extraRing() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.sharingType = .none
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.animationBehavior = .none
        return panel
    }

    static func cocoa(_ r: CGRect) -> CGRect? {
        guard let top = NSScreen.screens.first?.frame.maxY else { return nil }
        return CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
    }
}

struct FocusBorder: View {
    let round: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        if round { outline(Circle()) } else { outline(RoundedRectangle(cornerRadius: 10, style: .continuous)) }
    }

    private func outline<S: InsettableShape>(_ shape: S) -> some View {
        shape.strokeBorder(.black.opacity(0.58), lineWidth: 3)
            .overlay(shape.inset(by: 0.55).strokeBorder(LinearGradient(
                colors: [Color(red: 0.45, green: 0.95, blue: 1), Color(red: 0.62, green: 0.52, blue: 1)],
                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: contrast == .increased ? 2.4 : 1.65))
            .accessibilityHidden(true)
    }
}

final class LoginOptions: ObservableObject {
    @Published var pending = false
    @Published var denied = false
    @Published var names: [String] = []
    @Published private(set) var valid = true
    @Published private(set) var approved: Bool?
    private(set) var changed = BuddyModel.now

    func invalidate() {
        guard valid else { return }
        changed = BuddyModel.now
        names = []
        approved = nil
        valid = false
    }

    func decide(_ allow: Bool, step: ManualHandoff) {
        guard valid, approved == nil, step.kind == .payment else { return }
        if allow {
            guard BuddyModel.acceptsManualDecision(since: changed) else { return }
            guard step.verifiedFrame() != nil else { invalidate(); return }
        }
        changed = BuddyModel.now
        approved = allow
    }

    var instruction: String {
        if !self.names.isEmpty {
            let names = self.names.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            return "간편 로그인 · " + (names.count <= 3 ? names.joined(separator: " · ") : "표시된 버튼") + "\n계정 선택과 인증은 직접 해 주세요."
        }
        return "아이디·비밀번호·인증번호는 채팅이나 음성 대신 원래 앱에 직접 입력하세요."
    }
}

struct ManualCard: View {
    @ObservedObject var options: LoginOptions
    let step: ManualHandoff
    var kind: ManualHandoff.Kind { step.kind }
    let done: () -> Void
    var solid = false
    private var deciding: Bool { kind == .payment && options.valid && options.approved == nil }
    @ViewState private var blocked = false
    @ViewState private var since = BuddyModel.now

    private var message: String {
        if blocked { return "로그인·결제 화면을 닫고 다시 시도하세요. 확인 전까지 계속 멈춰 있습니다." }
        if kind == .payment && !options.valid { return "예약·결제 가능성이 있어 멈췄습니다. 위치를 확인할 수 없어 실행하지 않았습니다." }
        if options.approved == false { return "자동 조작을 멈췄습니다. 원래 앱에서 예약·결제 화면을 닫아 주세요." }
        if options.approved == true { return "직접 진행을 선택했습니다. 원래 앱에서 최종 확인 후 민감한 화면을 닫으세요." }
        switch kind {
        case .credentials: return options.instruction
        case .payment: return "예약·결제 가능성이 있어 멈췄습니다. 대상과 금액을 확인하고 원래 앱에서 직접 진행하세요."
        case .signature: return "서명 내용을 확인하고 원래 앱에서 직접 서명하세요."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Canvas { context, size in
                    Nebula.draw(&context, size: size, nebula: Nebula(mood: .thinking))
                }.frame(width: 26, height: 24).accessibilityHidden(true)
                Text(kind == .payment ? "예약·결제 보호" : kind == .credentials ? "로그인·인증 보호" : "서명 보호").font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Label("사용자 차례", systemImage: "pause.fill").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
            }
            Text(message).font(.system(size: 12.5)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true).frame(minHeight: 45, alignment: .leading)
            Text(deciding ? "일시정지 · 승인해도 자동으로 누르지 않습니다." :
                options.denied ? "확인되지 않아 보호를 유지합니다. 민감한 화면을 닫고 다시 시도하세요." :
                "민감한 화면을 닫고 macOS 본인 확인 후 새 지시를 입력하세요. 이전 작업은 종료됐습니다.")
                .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.84))
                .fixedSize(horizontal: false, vertical: true).frame(minHeight: 31, alignment: .leading)
            HStack(spacing: 6) {
                if !deciding {
                    Label("화면·마이크 꺼짐", systemImage: "lock.fill").font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
                if deciding {
                    Button("진행 안 함") { options.decide(false, step: step) }
                    Button("직접 진행 승인") {
                        options.decide(true, step: step)
                    }.buttonStyle(.borderedProminent)
                } else {
                    Button(options.pending ? "확인 중…" : "해제·새 지시") {
                        guard BuddyModel.acceptsManualDecision(since: max(since, options.changed)) else { return }
                        guard step.verifiedFrame() == nil, ManualHandoff.safeToLeave() else { blocked = true; return }
                        done()
                    }.buttonStyle(.bordered)
                     .disabled(options.pending)
                     .accessibilityHint("macOS 본인 확인 후 보호를 해제합니다. 이전 작업은 재개하지 않습니다.")
                }
            }.controlSize(.small).buttonBorderShape(.capsule)
        }
        .padding(.horizontal, 15).padding(.vertical, 11).frame(width: 278)
        .foregroundStyle(.white)
        .modifier(ManualGlass(solid: solid))
        .environment(\.colorScheme, .dark)
    }
}

private struct ManualGlass: ViewModifier {
    let solid: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        if #available(macOS 26.0, *), !opaque, !solid, contrast != .increased {
            content.background(.black.opacity(0.50), in: shape)
                .glassEffect(.regular.tint(.black.opacity(0.46)), in: shape)
        } else {
            content.background(Color(white: 0.11), in: shape)
                .overlay(shape.strokeBorder(.white.opacity(contrast == .increased ? 0.72 : 0.22), lineWidth: 1))
        }
    }
}
