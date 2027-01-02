import AppKit
import Combine
import SwiftUI

/// The same tip (2, 1) is used for the layer sprite and the working overlay.
private struct StarglintPointer: View {
    static let tip = CGPoint(x: 2, y: 1)
    static let size = CGSize(width: 22, height: 26)
    var body: some View {
        let path = Path { p in
            p.move(to: Self.tip)
            p.addLine(to: CGPoint(x: 3.7, y: 17.4))
            p.addQuadCurve(to: CGPoint(x: 5.5, y: 18), control: CGPoint(x: 3.9, y: 19.6))
            p.addLine(to: CGPoint(x: 8.3, y: 14.4))
            p.addQuadCurve(to: CGPoint(x: 10.6, y: 13.1), control: CGPoint(x: 9.1, y: 13.1))
            p.addLine(to: CGPoint(x: 16.5, y: 12.9))
            p.addQuadCurve(to: CGPoint(x: 17, y: 11.2), control: CGPoint(x: 18.8, y: 12.9))
            p.closeSubpath()
        }
        ZStack {
            // A short, static wake stays behind the notch, never over the hotspot.
            ZStack {
                Ellipse().fill(LinearGradient(colors: [.cyan.opacity(0.86), .indigo.opacity(0.65), .clear],
                                              startPoint: .top, endPoint: .bottom))
                    .frame(width: 9, height: 18).blur(radius: 1.9)
                Ellipse().fill(LinearGradient(colors: [.white.opacity(0.88), .cyan.opacity(0.56), .clear],
                                              startPoint: .top, endPoint: .bottom))
                    .frame(width: 3, height: 13).blur(radius: 0.95).offset(y: -1.5)
            }.rotationEffect(.degrees(-34)).position(x: 12.5, y: 17.5)
            path.stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            path.fill(LinearGradient(colors: [Color(red: 0.05, green: 0.64, blue: 1), .indigo],
                                     startPoint: .topLeading, endPoint: .bottom))
        }.frame(width: Self.size.width, height: Self.size.height)
         .shadow(color: .black.opacity(0.34), radius: 1, y: 1)
    }
}

/// Transparent panel covering one screen at screen-saver level. Click-through
/// everywhere except over a pill (stop, cancel, now): `OverlayController`
/// turns mouse events on only while the pointer is over one. Never activates
/// Freefall. `sharingType = .none` keeps it out of ScreenCaptureKit unless the
/// user lets the model see Freefall.
final class OverlayPanel: NSPanel {
    let displayID: CGDirectDisplayID
    private var renderedTime: Double?
    private var sprite: CALayer?
    private var usingSprite = false

    func render(model: BuddyModel, origin: CGPoint, size: CGSize, root: () -> OverlayRootView) {
        let idle = model.state == .idle && model.confirm == nil && model.bubble == nil &&
            model.flight == nil && model.tracePath == nil && model.ink.isEmpty &&
            model.ripple == nil && model.burstStart == nil && model.pose.trail.isEmpty
        if !idle {
            if usingSprite {
                sprite = nil
                renderedTime = nil
                contentView = OverlayHost(rootView: root())
                usingSprite = false
            }
            return
        }
        if !usingSprite {
            // Keep the window stationary. Only the idle sprite's layer moves.
            let surface = NSView(frame: CGRect(origin: .zero, size: size))
            surface.layer = CALayer()
            surface.wantsLayer = true
            let icon = NSHostingView(rootView: StarglintPointer().frame(width: 56, height: 56))
            icon.frame = CGRect(x: 0, y: 0, width: 56, height: 56)
            icon.wantsLayer = true
            surface.addSubview(icon)
            contentView = surface
            guard let layer = icon.layer else {
                renderedTime = nil
                contentView = OverlayHost(rootView: root())
                return
            }
            sprite = layer
            usingSprite = true
            model.pillRect = nil
        }
        guard let layer = sprite, renderedTime != model.pose.time || layer.isHidden == model.visible else { return }
        renderedTime = model.pose.time
        let tip = model.pose.tip
        let center = CGPoint(x: tip.x - origin.x + 9,
                             y: size.height - (tip.y - origin.y + 12))
        let hidden = !model.visible || !CGRect(origin: .zero, size: size).insetBy(dx: -32, dy: -32).contains(center)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if layer.isHidden != hidden { layer.isHidden = hidden }
        if !hidden {
            layer.setAffineTransform(CGAffineTransform(translationX: center.x - 28, y: center.y - 28))
        }
        CATransaction.commit()
    }

    init(screen: NSScreen, displayID: CGDirectDisplayID) {
        self.displayID = displayID
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        sharingType = .none
        setFrame(screen.frame, display: false)
    }
    /// Drive mode lets clicks through this window only while it ignores mouse events.
    override var ignoresMouseEvents: Bool {
        didSet {
            OwnWindows.set(windowNumber, ignoresMouseEvents: ignoresMouseEvents)
            OwnWindows.setKind(windowNumber, "overlay")
        }
    }
    override var canBecomeKey: Bool { true }  // Esc on the confirmation pill
    override var canBecomeMain: Bool { false }

    /// Input Freefall posted itself never reaches the pill: the agent cannot
    /// answer its own question.
    override func sendEvent(_ event: NSEvent) {
        if Self.dropsInjected(event.type, event.cgEvent) { return }
        super.sendEvent(event)
    }

    static func dropsInjected(_ type: NSEvent.EventType, _ event: CGEvent?) -> Bool {
        InjectedInput.dropsAtOwnWindow(type, event)
    }
}

/// The panel is never the key window, so its buttons must take the first click.
final class OverlayHost: NSHostingView<OverlayRootView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct PillFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let n = nextValue()
        if !n.isNull { value = n }
    }
}

/// The fixed capsule's frame (companion off).
struct CapsuleFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let n = nextValue()
        if !n.isNull { value = n }
    }
}

/// The Stop button's frame on the label pill or capsule.
struct StopFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let n = nextValue()
        if !n.isNull { value = n }
    }
}

/// Everything drawn on one screen: ink, trail, ripple, buddy, bubble, pill.
struct OverlayRootView: View {
    @ObservedObject var model: BuddyModel
    /// Quartz origin of this screen (global points, top-left).
    let origin: CGPoint
    let size: CGSize
    /// Every screen (this one at `index`), for where the pill goes.
    var screens: [PillPlacement.Screen] = []
    var index = 0
    @ViewState private var pillSize = PillPlacement.defaultSize

    func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - origin.x, y: p.y - origin.y) }

    /// Whether this screen draws the confirmation (the widget shows progress).
    /// Only the screen that owns it (PillPlacement.owner: the tip's screen,
    /// else the nearest) does, also with the companion hidden or its tip off
    /// every screen: a question nobody sees only times out.
    static func drawsPill(asking: Bool, owns: Bool) -> Bool { asking && owns }

    var body: some View {
        let pose = model.pose
        let tip = local(pose.tip)
        let center = CGPoint(x: tip.x + Theme.Buddy.tipToCenter.width, y: tip.y + Theme.Buddy.tipToCenter.height)
        let onThisScreen = CGRect(origin: .zero, size: size).insetBy(dx: -60, dy: -60).contains(tip)
        let ownsPill = PillPlacement.owner(tip: pose.tip, screens: screens).map { $0 == index } ?? true
        let visible = screens.indices.contains(index)
            ? screens[index].visible.offsetBy(dx: -origin.x, dy: -origin.y) : CGRect(origin: .zero, size: size)
        let pillCenter = PillPlacement.center(body: center, size: pillSize, visible: visible)
        ZStack(alignment: .topLeading) {
            Color.clear
            if !model.ink.isEmpty { InkLayer(inks: model.ink, origin: origin, time: pose.time) }
            if let r = model.ripple {
                let k = max(0, (pose.time - r.time) / 0.6)
                StarglintSpark().stroke(Theme.Palette.canopyHi, lineWidth: 1.6)
                    .frame(width: 24, height: 32)
                    .scaleEffect(0.4 + 1.2 * k)
                    .opacity(max(0, 0.7 * (1 - k)))
                    .position(local(r.point))
                    .allowsHitTesting(false)
            }
            if model.visible && onThisScreen {
                StarglintPointer()
                    .scaleEffect(pose.scale, anchor: UnitPoint(x: 2.0 / 22, y: 1.0 / 26))
                    .position(x: tip.x + 9, y: tip.y + 12)
                    .allowsHitTesting(false)
                if let b = model.bubble {
                    let flip = center.x + 24 + 240 > size.width
                    let w: CGFloat = 264, h: CGFloat = 140
                    // Tail tip sits 16 pt from the body centre (bubble edge 24 pt).
                    let x = flip ? center.x - 16 - w / 2 : center.x + 16 + w / 2
                    SpeechBubble(bubble: b, time: pose.time, tailOnLeft: !flip)
                        .frame(width: w, height: h, alignment: flip ? .trailing : .leading)
                        .position(x: x, y: center.y)
                        .allowsHitTesting(false)
                }
            }
            if Self.drawsPill(asking: model.confirm != nil, owns: ownsPill) {
                PillContent(model: model, time: pose.time)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: PillFrameKey.self, value: g.frame(in: .named("overlay")))
                    })
                    .frame(width: 600, height: 60)
                    .position(pillCenter)
            }
        }
        .coordinateSpace(name: "overlay")
        .frame(width: size.width, height: size.height)
        .onPreferenceChange(PillFrameKey.self) { r in
            if !r.isNull { pillSize = r.size }
            // Only the screen that shows the pill clears it, so a screen that
            // just gave the pill to another never drops its click rect.
            if r.isNull && !ownsPill { return }
            model.pillRect = r.isNull ? nil : r.offsetBy(dx: origin.x, dy: origin.y)
        }
        .accessibilityHidden(model.confirm == nil)
    }
}

/// All ink on one screen, drawn in one canvas. Shapes are clipped to their
/// `clip` rects (the target app's windows); labels are not, so a label next
/// to a window edge stays readable.
struct InkLayer: View {
    let inks: [BuddyModel.Ink]
    let origin: CGPoint
    let time: Double

    var body: some View {
        Canvas { ctx, size in
            for ink in inks {
                var c = ctx
                c.opacity = ink.opacity(at: time)
                let r = ink.rect.offsetBy(dx: -origin.x, dy: -origin.y)
                if let clip = ink.clip, ink.shape != "label" {
                    var p = Path()
                    for w in clip { p.addRect(w.offsetBy(dx: -origin.x, dy: -origin.y)) }
                    c.clip(to: p)
                }
                switch ink.shape {
                case "circle":
                    c.stroke(Path(ellipseIn: r), with: .color(ink.color), lineWidth: 3)
                case "highlight":
                    let p = Path(roundedRect: r.insetBy(dx: -3, dy: -3), cornerRadius: 6)
                    c.fill(p, with: .color(ink.color.opacity(0.14)))
                    c.stroke(p, with: .color(ink.color), lineWidth: 2.5)
                case "arrow":
                    guard let e = ink.end else { continue }
                    Self.arrow(&c, from: r.origin, to: CGPoint(x: e.x - origin.x, y: e.y - origin.y), color: ink.color)
                case "label":
                    Self.label(&c, ink.text ?? "", near: r, size: size, color: ink.color)
                case "text":
                    c.draw(c.resolve(Text(ink.text ?? "").font(Theme.Typography.headline).foregroundColor(ink.color)),
                           at: CGPoint(x: r.midX, y: r.midY))
                default:  // rect (inspect)
                    c.stroke(Path(roundedRect: r, cornerRadius: 6), with: .color(ink.color),
                             style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                }
            }
        }
        .allowsHitTesting(false)
    }

    static func arrow(_ c: inout GraphicsContext, from a: CGPoint, to b: CGPoint, color: Color) {
        let angle = atan2(b.y - a.y, b.x - a.x), head: CGFloat = 14
        var line = Path()
        line.move(to: a)
        line.addLine(to: CGPoint(x: b.x - cos(angle) * head * 0.6, y: b.y - sin(angle) * head * 0.6))
        c.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        var tip = Path()
        tip.move(to: b)
        tip.addLine(to: CGPoint(x: b.x - cos(angle - .pi / 7) * head, y: b.y - sin(angle - .pi / 7) * head))
        tip.addLine(to: CGPoint(x: b.x - cos(angle + .pi / 7) * head, y: b.y - sin(angle + .pi / 7) * head))
        tip.closeSubpath()
        c.fill(tip, with: .color(color))
    }

    /// A bubble below the target (above it near the bottom edge), kept on screen.
    static func label(_ c: inout GraphicsContext, _ text: String, near r: CGRect, size: CGSize, color: Color) {
        guard !text.isEmpty else { return }
        let t = c.resolve(Text(text).font(Theme.Typography.headline).foregroundColor(.white))
        let m = t.measure(in: CGSize(width: 280, height: 60))
        let w = m.width + 20, h = m.height + 10
        let below = r.maxY + 10 + h < size.height
        let x = min(max(8, r.midX - w / 2), size.width - w - 8)
        let y = below ? r.maxY + 10 : r.minY - 10 - h
        let box = CGRect(x: x, y: y, width: w, height: h)
        c.fill(Path(roundedRect: box, cornerRadius: h / 2), with: .color(color))
        c.draw(t, in: box.insetBy(dx: 10, dy: 5))
    }
}

/// Confirmation pill when a confirm is pending, else the label pill.
struct PillContent: View {
    @ObservedObject var model: BuddyModel
    let time: Double
    /// Which confirmation view this is, for the rest a click on Allow needs.
    var control: BuddyModel.ConfirmControl = .pill

    /// What the pill's one slot shows.
    enum Slot: Equatable { case confirm, label, empty }

    static func slot(for model: BuddyModel) -> Slot {
        if model.confirm != nil { return .confirm }
        if model.state != .idle && !model.labelText.isEmpty { return .label }
        return .empty
    }

    var body: some View {
        Group {
            if let c = model.confirm {
                ConfirmPill(summary: c.summary, remaining: c.remaining(at: time), total: c.total,
                            hovering: c.hoverStart != nil, armed: c.armed(at: time),
                            onApprove: { model.answerConfirm(true, source: $0, from: control) },
                            onCancel: { model.answerConfirm(false) })
                    // Every move, so a move Starglint posts restarts the rest Now needs.
                    .onContinuousHover { phase in
                        if case .active = phase { model.hoverConfirm(true, on: control) } else { model.hoverConfirm(false, on: control) }
                    }
            }
        }
        .animation(Theme.Motion.snappy, value: model.state)
    }
}

/// Owns the overlay windows and steps the model on display refresh.
public final class OverlayController {
    public let model: BuddyModel
    /// The drawing layer: shapes, ink and the answer card (DrawOverlay.swift).
    public let drawing = DrawOverlayController()
    var panels: [OverlayPanel] = []
    var timer: CADisplayLink?
    /// Every screen as the last rebuild saw it (for the pill's place).
    var screenFrames: [PillPlacement.Screen] = []
    var observer: NSObjectProtocol?
    var readPointer: () -> CGPoint = { Displays.pointer }
    var lastPointer: CGPoint = .zero
    var fastUntil: Double = 0
    private static let activeInterval = 1.0 / 60
    private var idleWake: AnyCancellable?
    private var stepping = false

    public init(model: BuddyModel = BuddyModel()) {
        self.model = model
    }

    public func presentConfirmation() {
        guard model.confirm != nil else { return }
        // Only a controller already shown by the app owns windows. A headless
        // session must never create panels or a display timer on a request.
        if observer != nil && (panels.isEmpty || timer == nil) { show() }
        for panel in panels { panel.orderFrontRegardless() }
        drawNow()
    }

    public func show() {
        drawing.show()
        rebuild()
        timer?.invalidate()
        guard let screen = NSScreen.main else { return }
        let t = screen.displayLink(target: self, selector: #selector(refreshFrame(_:)))
        let ceiling = Float(min(screen.maximumFramesPerSecond, 120))
        if ceiling >= 60 {
            t.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: ceiling, preferred: ceiling)
        }
        t.add(to: .main, forMode: .common)
        timer = t
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                self?.drawing.rebuild()
                self?.rebuild()
            }
        }
    }

    public func hide() {
        idleWake = nil
        timer?.invalidate()
        timer = nil
        panels.forEach { $0.orderOut(nil) }
        OwnWindows.setTakingClicks([])
        drawing.hide()
    }

    /// Times `drawNow` ran (tests check it runs before slow work).
    public private(set) var draws = 0

    /// Draws every panel now and hands the frame to the window server, so a
    /// state just set is on screen before slow work that follows on the main
    /// thread (the talk key opening the microphone). Without it, the frame
    /// waits until that work returns to the run loop.
    public func drawNow() {
        draws += 1
        for p in panels {
            p.contentView?.layoutSubtreeIfNeeded()
            p.displayIfNeeded()
        }
        CATransaction.flush()
    }

    /// Let the model see Freefall: include the overlay in screen capture.
    public func setVisibleToCapture(_ on: Bool) {
        visibleToCapture = on
        panels.forEach { $0.sharingType = on ? .readOnly : .none }
    }

    /// True when the user lets the model see Freefall: then anything on the
    /// pill can reach the model through a frame.
    public private(set) var visibleToCapture = false

    /// Window numbers to exclude from capture by id (belt and braces).
    public var windowNumbers: [Int] { panels.map(\.windowNumber) }

    func rebuild() {
        sleeping = false
        for p in panels {
            p.orderOut(nil)
            OwnWindows.set(p.windowNumber, ignoresMouseEvents: false)  // the number may go to another window of ours
        }
        let all = NSScreen.screens
        let primaryHeight = all.first?.frame.height ?? 0
        let ids = all.map { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID() }
        let screens = zip(all, ids).map { screen, id in
            PillPlacement.Screen(bounds: CGDisplayBounds(id),
                                 visible: PillPlacement.quartz(appKit: screen.visibleFrame, primaryHeight: primaryHeight))
        }
        screenFrames = screens
        panels = zip(all, ids).enumerated().map { i, pair in
            let (screen, id) = pair
            let p = OverlayPanel(screen: screen, displayID: id)
            let b = CGDisplayBounds(id)
            let host = OverlayHost(rootView: root(i, bounds: b))
            p.contentView = host
            p.orderFrontRegardless()
            OwnWindows.set(p.windowNumber, ignoresMouseEvents: p.ignoresMouseEvents)
            return p
        }
    }

    private func root(_ i: Int, bounds b: CGRect) -> OverlayRootView {
        OverlayRootView(model: model, origin: b.origin, size: b.size, screens: screenFrames, index: i)
    }

    private var sleeping = false
    private var previousFrame = 0.0
    @objc private func refreshFrame(_ link: CADisplayLink) {
        let listeningOnly = model.state == .listening && !model.followPointer
        let rest = !model.followPointer && (model.state == .idle || listeningOnly) && model.confirm == nil &&
            model.bubble == nil && model.flight == nil && model.tracePath == nil &&
            model.ink.isEmpty && model.ripple == nil && model.burstStart == nil &&
            model.holdUntil == nil && drawing.store.items.isEmpty
        if rest != sleeping {
            sleeping = rest
            for panel in panels {
                if rest { panel.orderOut(nil) } else { panel.orderFrontRegardless() }
            }
            if rest { model.pillRect = nil; OwnWindows.setTakingClicks([]) }
        }
        if rest {
            if listeningOnly, link.timestamp - previousFrame >= 1.0 / 30 {
                previousFrame = link.timestamp
                model.advance(pointer: .zero, now: BuddyModel.now)
            }
            return
        }
        // Some external monitors ignore preferredFrameRateRange.
        if model.state == .idle && model.confirm == nil && link.timestamp - previousFrame < 0.0075 { return }
        // Nothing moves: step at the slow rate until the pointer does.
        let wait = nextInterval(), pointer = readPointer()
        if wait > Self.activeInterval, link.timestamp - previousFrame < wait,
           hypot(pointer.x - lastPointer.x, pointer.y - lastPointer.y) <= 0.5 { return }
        previousFrame = link.timestamp
        step()
    }

    /// Drawings, clicks and confirmations continue when hidden. Pointer
    /// motion needs the fast rate only while the buddy is visible.
    func nextInterval() -> Double {
        if model.wantsFastSteps { return Self.activeInterval }
        let visible = model.visible
        let fast = (visible && BuddyModel.now < fastUntil) || !drawing.store.items.isEmpty
        return Self.stepInterval(visible: visible, fast: fast)
    }

    /// 60 Hz while something animates, hidden buddy or not; otherwise the
    /// idle breath at 12 Hz, or 4 Hz when the buddy is hidden.
    static func stepInterval(visible: Bool, fast: Bool) -> Double {
        if fast { return activeInterval }
        return visible ? 1.0 / 12 : 0.25
    }

    func step() {
        let pointer = readPointer()
        let now = BuddyModel.now
        // The pointer moving wakes the 60 Hz spring for the follow animation.
        if hypot(pointer.x - lastPointer.x, pointer.y - lastPointer.y) > 0.5 { fastUntil = now + 0.4 }
        lastPointer = pointer
        let tip = model.pose.tip
        model.advance(pointer: pointer, now: now)
        let pose = model.pose
        // Returning from Guide or Working can move the tip while the pointer is still.
        if hypot(pose.tip.x - tip.x, pose.tip.y - tip.y) > 0.5 { fastUntil = now + 0.4 }
        drawing.step(pointer: pointer, now: pose.time)
        for (i, panel) in panels.enumerated() {
            let bounds = CGDisplayBounds(panel.displayID)
            panel.render(model: model, origin: bounds.origin, size: bounds.size) { root(i, bounds: bounds) }
        }
        // Clicks pass through except over a pill.
        let clickable = Self.clickRects(companionOn: model.visible, confirmPending: model.confirm != nil,
                                        yields: OwnWindows.pillYields, pill: model.pillRect,
                                        capsule: model.capsuleRect, stop: model.stopRect)
        // The pill takes clicks once the pointer reaches it, so drive mode
        // treats it as a window on top even while the panel lets clicks through.
        OwnWindows.setTakingClicks(clickable,
                                   kind: model.confirm != nil ? "confirmation pill" : (model.visible ? "pill" : "stop button"))
        let overPill = clickable.contains { $0.contains(pointer) }
        model.pointerPolled(overPill: overPill,
                            overControls: Self.confirmControlMask(at: pointer, companionOn: model.visible,
                                                                  confirmPending: model.confirm != nil,
                                                                  pill: model.pillRect, capsule: model.capsuleRect))
        for p in panels where p.ignoresMouseEvents == overPill {
            p.ignoresMouseEvents = !overPill
        }
        IndicatorWatch.publish(acting: model.confirm != nil, shown: indicatorSeen())
    }

    /// The part of the overlay that takes clicks (Quartz global points). With
    /// the companion on, the whole pill, as before. With it off, only the
    /// capsule's Stop button, so an agent click next to it still lands; a
    /// confirmation takes its whole capsule (Approve and Cancel). A status
    /// pill yields for a moment while Freefall clicks; a confirmation never.
    static func clickRect(companionOn: Bool, confirmPending: Bool, yields: Bool,
                          pill: CGRect?, capsule: CGRect?, stop: CGRect?) -> CGRect? {
        if yields && !confirmPending { return nil }
        let r = companionOn ? pill : (confirmPending ? capsule : stop)
        return paddedClickRect(r)
    }

    /// `r` with the 2 pt margin a click area gets, or nil when there is no
    /// frame yet: a null or empty rect never becomes a 4 x 4 point target.
    static func paddedClickRect(_ r: CGRect?) -> CGRect? {
        guard let r, !r.isNull, !r.isEmpty else { return nil }
        return r.insetBy(dx: -2, dy: -2)
    }

    /// Every part of the overlay that takes clicks: `clickRect`, plus, with
    /// the companion off and a confirmation pending, the pill drawn under the
    /// pointer (`drawsPill` always draws a question). Before, only the capsule
    /// took clicks then, so Allow in that pill never got hover or a click
    /// (public #3561). Without a confirmation, or with the companion on, this
    /// is `clickRect` alone. Each part is listed once.
    static func clickRects(companionOn: Bool, confirmPending: Bool, yields: Bool,
                           pill: CGRect?, capsule: CGRect?, stop: CGRect?) -> [CGRect] {
        var out = [clickRect(companionOn: companionOn, confirmPending: confirmPending, yields: yields,
                             pill: pill, capsule: capsule, stop: stop)].compactMap { $0 }
        if confirmPending, !companionOn, let p = paddedClickRect(pill), !out.contains(p) { out.append(p) }
        return out
    }

    /// Which confirmation controls `pointer` is on, as `ConfirmControl` bits:
    /// the capsule (companion off only) and the pill. 0 with no confirmation.
    static func confirmControlMask(at pointer: CGPoint, companionOn: Bool, confirmPending: Bool,
                                   pill: CGRect?, capsule: CGRect?) -> UInt8 {
        guard confirmPending else { return 0 }
        var mask: UInt8 = 0
        if !companionOn, paddedClickRect(capsule)?.contains(pointer) == true {
            mask |= BuddyModel.ConfirmControl.capsule.rawValue
        }
        if paddedClickRect(pill)?.contains(pointer) == true { mask |= BuddyModel.ConfirmControl.pill.rawValue }
        return mask
    }

    /// The pill or capsule is on screen the way the user sees it: its panel
    /// ordered in, opaque enough, not covered, and the view drawn.
    func indicatorSeen() -> Bool {
        guard let r = model.visible ? model.pillRect : model.capsuleRect else { return false }
        let mid = CGPoint(x: r.midX, y: r.midY)
        guard let i = PillPlacement.owner(tip: mid, screens: screenFrames), panels.indices.contains(i) else { return false }
        let p = panels[i]
        return ActivityIndicator.seen(.init(orderedIn: p.isVisible, alpha: Double(p.alphaValue),
                                            occlusionVisible: p.occlusionState.contains(.visible), drawn: true))
    }
}
