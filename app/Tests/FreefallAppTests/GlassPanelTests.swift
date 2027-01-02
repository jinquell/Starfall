import AppKit
import FreefallCore
import ScreenCaptureKit
import SwiftUI
import Testing
@testable import FreefallApp

/// Only the opaque test panel participates in the capture. The background
/// belongs to this window, so neither desktop pixels nor other windows enter it.
private struct GlassBackdrop: View {
    let dark: Bool
    var body: some View {
        ZStack {
            LinearGradient(colors: dark ? [Color(red: 0.08, green: 0.09, blue: 0.21), .black]
                                         : [Color(red: 0.95, green: 0.97, blue: 1), Color(red: 0.73, green: 0.82, blue: 1)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            ForEach(0..<6) { i in
                let colors: [Color] = [.indigo, .cyan, .blue, .purple, .pink, .orange]
                let hue = colors[i]
                Ellipse().fill(LinearGradient(colors: [hue.opacity(dark ? 0.64 : 0.45), hue.opacity(0.02)],
                                                startPoint: .top, endPoint: .bottom))
                    .overlay(Ellipse().stroke(.white.opacity(0.34), lineWidth: 1))
                    .frame(width: 1100, height: 310)
                    .rotationEffect(.degrees(-35 + Double(i) * 5))
                    .offset(x: CGFloat(i % 2 == 0 ? -60 : 70), y: CGFloat(i * 113 - 245))
            }
        }.clipped()
    }
}

@MainActor private func specimen(_ draft: String, mode: String, level: Double = 0,
                                 hover: Bool = false, solid: Bool = false) -> some View {
    let suite = UUID().uuidString
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    store.set("Local", forKey: "provider")
    store.set("background", forKey: "mode")
    let state = AppState(store: store, memory: MemoryStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(suite)))
    state.quietSessions = true
    state.draft = draft
    state.overlay.model.setMicLevel(level)
    let ui = ComposerState()
    ui.icon = mode
    ui.title = "듣는 중"
    ui.editing = mode == "compose"
    ui.hover = hover
    return ConversationBar(state: state, ui: ui, close: {}, edit: {}, pick: {}, mic: {}, solid: solid)
        .frame(width: mode == "waveform" ? 128 : ComposerLayout.width(draft))
}

@MainActor private func glassScene(_ dark: Bool, solid: Bool) -> some View {
    let rows: [AssistantMenu.Row] = [
        .init(title: "Claude · 기본", mark: .claude, pick: {}),
        .init(title: "Claude Sonnet · 균형", mark: .claude, pick: {}),
        .init(title: "ChatGPT · 기본", mark: .chatgpt, separator: true, pick: {}),
        .init(title: "로컬 모델 · 긴 이름 표시 테스트 · 4B", mark: .local, chosen: true, pick: {}),
        .init(title: "모델 더 보기…", separator: true, pick: {})
    ]
    return VStack(spacing: 16) {
        HStack {
            Image(systemName: "sparkle").font(.system(size: 22, weight: .medium))
            Text("Starglint").font(.system(size: 23, weight: .semibold, design: .rounded))
            Spacer()
            Text(dark ? "다크 모드" : "라이트 모드").font(.system(size: 13, weight: .medium))
        }.padding(.horizontal, 40).padding(.bottom, 8)
        HStack(spacing: 18) {
            specimen("열차 시간표", mode: "mic.fill", solid: solid)
            specimen("열차 시간표", mode: "mic.fill", hover: true, solid: solid)
        }
        specimen("", mode: "compose", level: 0.37, solid: solid)
        specimen("서울에서 부산까지 가는 오전 열차를 찾아줘", mode: "compose", level: 0.93, solid: solid)
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 2) {
                specimen("서울에서 부산", mode: "mic.fill", solid: solid)
                ModelPickerView(list: ModelPickerList(rows), solid: solid) { _ in }.frame(width: 250, height: 162)
            }
            VStack(spacing: 14) {
                Text("후속 음성 대기").font(.system(size: 13, weight: .medium))
                specimen("", mode: "waveform", level: 0.56, solid: solid)
            }.frame(width: 250, height: 220)
        }
    }
    .frame(width: 600, height: 590)
    .background { GlassBackdrop(dark: dark).frame(width: 600, height: 590).clipped() }
    .environment(\.colorScheme, dark ? .dark : .light)
}

@MainActor @Test func captureGlassPanel() async throws {
    guard #available(macOS 14.4, *), let folder = ProcessInfo.processInfo.environment["STARGLINT_GLASS_PREVIEW"] else { return }
    // Pin the mock provider without persisting a preference in any app domain.
    let defaults = UserDefaults.standard
    let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    var args = previous
    args["starfall.claudeWidget"] = false
    defaults.setVolatileDomain(args, forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
    let root = URL(fileURLWithPath: folder)
    let screen = try #require(NSScreen.main).visibleFrame
    let frame = NSRect(x: screen.midX - 300, y: screen.midY - 295, width: 600, height: 590)
    for name in ["light", "dark", "solid"] {
        let dark = name != "light"
        let w = GlassPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        defer { w.orderOut(nil) }
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.isReleasedWhenClosed = false
        w.isOpaque = true
        w.backgroundColor = dark ? .black : .white
        w.hasShadow = false
        w.hidesOnDeactivate = false
        w.ignoresMouseEvents = true
        w.contentView = NSHostingView(rootView: glassScene(dark, solid: name == "solid"))
        w.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(920))
        let windows = try await SCShareableContent.currentProcess.windows
        let target = try #require(windows.first {
            $0.windowID == CGWindowID(w.windowNumber) && $0.owningApplication?.processID == getpid()
        })
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let cfg = SCStreamConfiguration()
        cfg.width = Int(frame.width * w.backingScaleFactor)
        cfg.height = Int(frame.height * w.backingScaleFactor)
        cfg.showsCursor = false
        cfg.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        #expect(image.width == cfg.width && image.height == cfg.height)
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: root.appendingPathComponent("Starglint-glass-" + name + ".png"))
    }
}
