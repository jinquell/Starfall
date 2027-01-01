import AppKit
import Testing
@testable import FreefallApp

/// Cmd+, opens Settings: the app menu carries it, as in every Mac app.
@MainActor @Test func theAppMenuOpensSettings() throws {
    _ = NSApplication.shared
    let before = NSApp.mainMenu
    defer { NSApp.mainMenu = before }
    let delegate = AppDelegate()
    delegate.installMenu()
    let items = NSApp.mainMenu?.items.first?.submenu?.items ?? []
    let settings = try #require(items.first { $0.keyEquivalent == "," })
    #expect(settings.keyEquivalentModifierMask == .command)
    #expect(settings.target === delegate && settings.action == #selector(AppDelegate.openSettingsWindow))
}

@MainActor @Test func dockAndStatusMenuOfferWidgetFocusFirst() throws {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    let dock = try #require(delegate.applicationDockMenu(app))
    for menu in [dock, delegate.statusMenu()] {
        let first = try #require(menu.items.first)
        #expect(first.target === delegate)
        #expect(first.action == #selector(AppDelegate.focusWidget))
        #expect(menu.items.contains { $0.action == #selector(AppDelegate.openSettingsWindow) })
    }
}

@MainActor @Test func aManualPauseSurvivesRelaunchAndBlocksNewWork() {
    let name = UUID().uuidString
    let d = UserDefaults(suiteName: name)!
    defer { d.removePersistentDomain(forName: name) }
    d.set("payment", forKey: "starfall.manualPause")
    let state = AppState(store: d)
    state.connect()
    state.ask("FAKE_ONLY")
    state.startListening()
    state.setLive(true)
    #expect(state.manualStep?.kind == .payment && state.session == nil)
    #expect(state.pendingText.isEmpty && !state.listening && !state.live)
    let panel = ManualPanel()
    #expect(panel.ring.ignoresMouseEvents && panel.ring.sharingType == .none)
    #expect(!panel.ring.canBecomeKey)
}

#if DEBUG
@MainActor @Test func protectedReleaseRequiresFreshConfirmation() async throws {
    let name = UUID().uuidString
    let d = UserDefaults(suiteName: name)!
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    defer { d.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: file) }
    d.set("payment", forKey: "starfall.manualPause")
    let old = try #require(AppState(store: d, testPauseFile: file).manualStep?.id)
    d.removePersistentDomain(forName: name)
    let s = AppState(store: d, testPauseFile: file)
    s.quietSessions = true
    let id = try #require(s.manualStep?.id)
    var reply: ((Bool) -> Void)?
    var successes = 0
    s.mockAuthentication = { reply = $0 }
    var valid = true
    func attempt(_ token: UUID) {
        s.requestManualRelease(token, safe: { valid }) { if $0 { successes += 1 } }
    }
    attempt(old)
    #expect(reply == nil)
    attempt(id)
    let late = try #require(reply)
    if ProcessInfo.processInfo.environment["STARGLINT_PAUSE_WAIT"] == "1" {
        for _ in 0..<31 {
            s.connect()
            s.ask("FAKE")
            try await Task.sleep(for: .seconds(1))
            #expect(s.manualStep?.kind == .payment && s.session == nil && s.pendingText.isEmpty)
        }
    } else { late(false) }
    attempt(id)
    late(true)
    valid = false
    reply?(true)
    valid = true
    attempt(id)
    reply?(false)
    #expect(s.manualStep?.kind == .payment && successes == 0)
    attempt(id)
    reply?(true)
    reply?(true)
    #expect(s.manualStep == nil && successes == 1 && s.pendingText.isEmpty && s.session == nil)
    #expect(AppState(store: d, testPauseFile: file).manualStep == nil)
}
#endif

/// A test run wrote its own leftover lock into the installed app's file.
@Test @MainActor func aTestRunHasNoWayToTheInstalledAppsLock() {
    #expect(AppState.realPauseFile == nil)
}
