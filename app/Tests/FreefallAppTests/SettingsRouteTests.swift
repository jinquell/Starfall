import AppKit
import FreefallCore
import ScreenCaptureKit
import Testing
@testable import FreefallApp

@MainActor @Test func settingsDriveConsentAndModelRoute() throws {
    let suite = UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    store.set("Local", forKey: "provider")
    store.set("drive", forKey: "mode")
    let state = AppState(store: store)
    state.keyIsSaved = { _ in false }
    state.lookForModels = {}
    state.quietSessions = true
    #expect(state.mode == .background && !state.driveConsent)
    #expect(state.driveNotice?.contains(sfText("Safety")) == true)
    state.driveConsent = true
    state.mode = .drive
    #expect(state.effectiveMode == .drive)
    state.driveConsent = false
    #expect(state.mode == .background)
    state.provider = "Demo"
    #expect(state.driveNotice?.contains(sfText("Models")) == true)
    var visits = 0
    let rows = AssistantMenu.rows(state) {
        #expect(state.settingsPane == .models)
        visits += 1
    }
    let more = try #require(rows.last)
    for pane in [SettingsView.Pane.general, .safety, .models] {
        state.settingsPane = pane
        more.pick()
    }
    #expect(visits == 3 && state.modelSettingsRequest == 3)
    #expect(!state.driveConsent)
    state.provider = ChatGPTPlan.providerName
    state.model = "mock-uncached"
    #expect(!state.claudeWidget)
    do {
        let selected = AssistantMenu.rows(state, settings: {}).filter(\.chosen)
        #expect(selected.count == 1 && selected.first?.title == state.model)
        state.driveConsent = true
        state.status = .unreachable("Drive requires Input Monitoring")
        #expect(state.driveNotice != nil)
        state.status = .connected
        #expect(state.driveNotice == nil)
    }
}

@MainActor @Test func settingsWindowPreview() async throws {
    guard #available(macOS 14.4, *),
          let folder = ProcessInfo.processInfo.environment["STARFALL_SETTINGS_PREVIEW"] else { return }
    let defaults = UserDefaults.standard
    let old = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    var args = old
    args[InterfaceLanguage.key] = "ko"
    defaults.setVolatileDomain(args, forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(old, forName: UserDefaults.argumentDomain) }
    let suite = UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    store.set("Local", forKey: "provider")
    store.set("ko", forKey: InterfaceLanguage.key)
    let state = AppState(store: store, memory: MemoryStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(suite)))
    state.quietSessions = true
    state.lookForModels = {}
    state.keyIsSaved = { _ in false }
    state.localModels = ["Vision 4B", "Vision 8B"]
    state.model = "Vision 4B"
    var window: NSWindow?
    defer { window?.orderOut(nil) }
    let rows = AssistantMenu.rows(state) {
        if window == nil {
            window = AppWindows.make("settings", state: state)
            window?.isReleasedWhenClosed = false
            window?.appearance = NSAppearance(named: .aqua)
            window?.ignoresMouseEvents = true
            window?.center()
        }
        window?.orderFrontRegardless()
    }
    let more = try #require(rows.last)
    more.pick()
    let w = try #require(window)
    for name in ["models", "general", "safety", "reopen", "repeat"] {
        switch name {
        case "general": state.settingsPane = .general
        case "safety": state.settingsPane = .safety
        case "reopen": w.close(); state.model = "Vision 8B"; more.pick()
        case "repeat": state.settingsPane = .general; try await Task.sleep(for: .milliseconds(430)); more.pick()
        default: break
        }
        try await Task.sleep(for: .milliseconds(730))
        #expect(w.isVisible && w === window)
        #expect(state.settingsPane?.rawValue.lowercased() == (["repeat","reopen"].contains(name) ? "models" : name))
        #expect(AssistantMenu.currentName(state).contains(state.model))
        #expect(AssistantMenu.rows(state, settings: {}).filter(\.chosen).map(\.title) == [AssistantMenu.currentName(state)])
        let windows = try await SCShareableContent.currentProcess.windows
        let target = try #require(windows.first {
            $0.windowID == CGWindowID(w.windowNumber) && $0.owningApplication?.processID == getpid()
        })
        let cfg = SCStreamConfiguration()
        cfg.width = Int(w.frame.width * w.backingScaleFactor)
        cfg.height = Int(w.frame.height * w.backingScaleFactor)
        cfg.showsCursor = false
        cfg.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: cfg)
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("Starfall-settings-" + name + ".png"))
    }
    #expect(!state.driveConsent)
    state.claudeModel = "sonnet"
    state.claudeWidget = true
    #expect(store.bool(forKey: "starfall.claudeWidget"))
    #expect(AssistantMenu.currentName(state) == "Claude Sonnet")
    #expect(state.driveNotice?.contains("Claude") == true)
}
