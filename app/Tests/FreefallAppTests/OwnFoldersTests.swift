import Foundation
import Testing
@testable import FreefallApp
import FreefallClient

private func check(onboarded: Bool, keep: Bool, _ body: (URL, UserDefaults) throws -> Void) throws {
    let domain = "ai.freefall.app.own-folders-tests.\(UUID().uuidString)"
    let store = try #require(UserDefaults(suiteName: domain))
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)")
    defer {
        store.removePersistentDomain(forName: domain)
        try? FileManager.default.removeItem(at: home)
    }
    store.set(onboarded, forKey: "onboarded")
    store.set("ws://127.0.0.1:8765/v1/session", forKey: "brainURL")
    for path in [".freefall/memory.json", ".freefall/tasks.sqlite", ".freefall/control-8765.token", ".config/freefall/config.toml",
                 "Library/Application Support/Freefall/history.json", "Library/Application Support/Freefall/models/m/a.onnx",
                 "Library/Logs/Freefall/brain.log"] { try write("old", home, path) }
    OwnFolders.adopt(store, home: home, keep: keep)
    try body(home, store)
}

private func write(_ text: String, _ home: URL, _ path: String) throws {
    let url = home.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
}

private func read(_ home: URL, _ path: String) -> String? {
    try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8)
}

private let moved = [".starglint/memory.json", ".starglint/tasks.sqlite", ".config/starglint/config.toml",
                     "Library/Application Support/Starglint/history.json", "Library/Application Support/Starglint/models/m/a.onnx",
                     "Library/Logs/Starglint/brain.log"]

@Test(arguments: [true, false]) func recordsComeOverOnce(keep: Bool) throws {
    try check(onboarded: true, keep: keep) { home, store in
        for path in moved { #expect(read(home, path) == "old", "\(path)") }
        #expect(read(home, ".starglint/control-8765.token") == nil, "a run's own files stay")
        #expect((read(home, ".freefall/memory.json") != nil) == keep)
        #expect(store.string(forKey: "brainURL") == nil, "the old default port is not kept as a choice")
        let mode = try FileManager.default.attributesOfItem(atPath: home.path + "/.starglint")[.posixPermissions] as? Int
        #expect(mode == 0o700)

        // What the user deletes in Starglint does not come back from Freefall's folder.
        try FileManager.default.removeItem(at: home.appendingPathComponent(".starglint/memory.json"))
        try write("Freefall's", home, ".freefall/memory.json")
        OwnFolders.adopt(store, home: home, keep: keep)
        #expect(read(home, ".starglint/memory.json") == nil)
    }
}

@Test func aNewStarglintLeavesFreefallsRecordsAlone() throws {
    try check(onboarded: false, keep: false) { home, store in
        for path in moved { #expect(read(home, path) == nil, "\(path)") }
        store.set(true, forKey: "onboarded")
        OwnFolders.adopt(store, home: home, keep: false)
        #expect(read(home, ".starglint/memory.json") == nil && read(home, ".freefall/memory.json") == "old")
    }
}

@Test func aFailedMoveIsTriedAgain() throws {
    try check(onboarded: false, keep: false) { home, store in
        store.set(true, forKey: "onboarded")
        store.set(false, forKey: OwnFolders.doneKey)
        try write("in the way", home, ".starglint")  // a file where the folder goes
        OwnFolders.adopt(store, home: home, keep: false)
        #expect(!store.bool(forKey: OwnFolders.doneKey) && read(home, ".freefall/memory.json") == "old")
        try FileManager.default.removeItem(at: home.appendingPathComponent(".starglint"))
        OwnFolders.adopt(store, home: home, keep: false)
        #expect(store.bool(forKey: OwnFolders.doneKey) && read(home, ".starglint/memory.json") == "old")
    }
}

/// The records, the ChatGPT sign-in and the lock of an app still called Starfall.
@Test(arguments: [true, false]) func aStarfallBecomesStarglintWithItsRecordsAndLock(settingsKept: Bool) throws {
    try check(onboarded: false, keep: false) { home, store in
        store.set(settingsKept, forKey: "onboarded")
        let app = "Library/Application Support/Starfall/"
        for path in [".starfall/memory.json", ".config/starfall/chatgpt.json", ".config/starfall/manual-pause",
                     ".config/starfall/settings.plist", app + "history.json", app + "lessons.db"] { try write("mine", home, path) }
        OwnFolders.rename(store, home: home)
        for path in [".starglint/memory.json", ".config/starglint/chatgpt.json", ".config/starglint/manual-pause",
                     ".config/starglint/settings.plist", "Library/Application Support/Starglint/history.json"] {
            #expect(read(home, path) == "mine", "\(path)")
        }
        #expect(read(home, ".config/starfall/chatgpt.json") == nil, "one sign-in, not two")
        #expect(read(home, app + "lessons.db") == "mine", "another app's file stays")
        try write("other", home, app + "models/x")
        OwnFolders.rename(store, home: home)
        #expect(read(home, app + "models/x") == "other", "once only")
    }
}

@Suite(.serialized) struct OwnKeysTests {
    @Test(arguments: [true, false]) func apiKeysComeOverOnce(onboarded: Bool) throws {
        let id = UUID().uuidString, domain = "ai.freefall.app.own-keys-tests.\(id)"
        let old = "ai.freefall.test.old.\(id)", new = "ai.freefall.test.new.\(id)"
        let store = try #require(UserDefaults(suiteName: domain))
        defer { store.removePersistentDomain(forName: domain) }
        func inService<T>(_ name: String, _ body: () -> T) -> T {
            let before = KeychainStore.service
            KeychainStore.service = name
            defer { KeychainStore.service = before }
            return body()
        }
        defer { for s in [old, new] { inService(s) { for a in ["A_KEY", "B_KEY"] { KeychainStore.delete(account: a) } } } }
        store.set(onboarded, forKey: "onboarded")
        #expect(inService(old) { KeychainStore.save("old-a", account: "A_KEY") && KeychainStore.save("old-b", account: "B_KEY") })
        #expect(inService(new) { KeychainStore.save("mine", account: "B_KEY") })
        inService(new) { OwnFolders.adoptKeys(store, from: old) }
        #expect(inService(new) { KeychainStore.read(account: "A_KEY") } == (onboarded ? "old-a" : nil))
        #expect(inService(new) { KeychainStore.read(account: "B_KEY") } == "mine", "Starglint's own key wins")
        #expect(inService(old) { KeychainStore.read(account: "A_KEY") } == "old-a", "the original stays")
        #expect(store.bool(forKey: OwnFolders.keysDoneKey))
    }
}
