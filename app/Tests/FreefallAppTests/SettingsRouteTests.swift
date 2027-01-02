import AppKit
@testable import FreefallClient
import FreefallCore
import SwiftUI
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
    #expect(state.driveNotice?.contains(sfText("Move my mouse and keyboard")) == true)
    state.driveConsent = true
    state.mode = .drive
    #expect(state.effectiveMode == .drive)
    state.driveConsent = false
    #expect(state.mode == .background)
    state.provider = "Demo"
    #expect(state.driveNotice?.contains(sfText("Demo cannot click. Choose a working model in Settings.")) == true)
    var visits = 0
    let rows = AssistantMenu.rows(state) {
        #expect(state.settingsPage == .models)
        visits += 1
    }
    let more = try #require(rows.last)
    for pane in [SettingsPage.Kind?.none, .advanced, .models] {
        state.settingsPage = pane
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

@MainActor private func plainState(_ store: UserDefaults) -> AppState {
    let state = AppState(store: store, memory: MemoryStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
    state.quietSessions = true
    state.lookForModels = {}
    state.keyIsSaved = { _ in false }
    state.claudeWidget = false
    state.agentAccounts = [.codex: .signedIn, .claude: .signedIn]
    state.chatgptSignIn = .chatgpt
    (state.provider, state.model) = (ChatGPTPlan.providerName, "default")
    return state
}

/// Picking the mouse and keyboard is the yes to Drive; picking the other takes it back.
@MainActor @Test func theWorkChoiceIsTheDriveConsent() throws {
    let suite = UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    let state = plainState(store)
    #expect(state.mode == .background && !state.driveConsent)
    state.chooseWork(.drive)
    #expect(state.effectiveMode == .drive && state.driveConsent && state.modeChosen)
    state.chooseWork(.background)
    #expect(state.mode == .background && !state.driveConsent && state.modeChosen)
}

/// Settings names what stops Starglint, and nothing it has not looked up yet.
@MainActor @Test func settingsShowsOnlyRealProblems() throws {
    let suite = UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    let state = plainState(store)
    func fixes(_ refused: Bool = false) -> [SettingsView.Problem.Fix] {
        SettingsView.problems(state, permissions: nil, microphoneRefused: refused).map(\.fix)
    }
    #expect(fixes().isEmpty && fixes(true) == [.page("Privacy_Microphone")])
    state.chatgptSignIn = .signedOut
    #expect(fixes() == [.setUpAI])
    state.agentAccounts = [:]
    #expect(fixes().isEmpty)
    state.status = .unreachable("stopped")
    #expect(fixes() == [.retry])
}

/// The headline over the drawing says who gets what.
@MainActor @Test func theDrawingNamesWhatIsSent() throws {
    let suite = UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    let state = plainState(store)
    #expect(SettingsSky.words(state).title.contains("ChatGPT"))
    state.shareOneApp(windowOwners: ["Starglint", "Mail", "Notes"], apps: ["Notes", "Mail"])
    #expect(state.captureMode == .app && state.privateApp == "Mail")
    state.shareOneApp(windowOwners: ["Notes"], apps: ["Notes", "Mail"])
    #expect(state.privateApp == "Mail")  // the one picked before is kept
    let one = SettingsSky.words(state).title
    #expect(one.contains("ChatGPT") && one.contains("Mail"))
    (state.provider, state.model, state.captureMode) = ("Local", "holo", .screen)
    #expect(SettingsSky.words(state).title == sfText("Your screen\nstays on this Mac"))
}

/// Draws every page to STARGLINT_SETTINGS_PREVIEW, in STARGLINT_PREVIEW_LANG and both looks.
@MainActor @Test func settingsWindowPreview() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let folder = env["STARGLINT_SETTINGS_PREVIEW"] else { return }
    let lang = env["STARGLINT_PREVIEW_LANG"] ?? "ko"
    let defaults = UserDefaults.standard
    let old = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    var args = old
    args[InterfaceLanguage.key] = lang
    defaults.setVolatileDomain(args, forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(old, forName: UserDefaults.argumentDomain) }
    let suite = UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    store.set(lang, forKey: InterfaceLanguage.key)
    let state = plainState(store)
    func draw(_ name: String, _ view: some View, dark: Bool = false) async throws {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        try await Task.sleep(for: .milliseconds(500))
        window.setContentSize(host.fittingSize)
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder + "/\(lang)-\(name).png"))
    }
    try await draw("main", SettingsView(state: state))
    try await draw("main-dark", SettingsView(state: state), dark: true)
    (state.captureMode, state.privateApp) = (.app, "Safari")
    state.status = .unreachable("stopped")
    try await draw("one-app-problem", SettingsView(state: state))
    for kind in [SettingsPage.Kind.advanced, .models, .voice, .memory, .notes, .keys, .engine, .sending] {
        try await draw(String(describing: kind), SettingsPage(kind: kind, state: state))
    }
    let all = AdvancedSettings(state: state).frame(width: 560, height: 1100)
    try await draw("advanced-all", all)
}
