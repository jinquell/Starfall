import AppKit
import FreefallClient

/// Starfall up to 0.3.8 kept its records in Freefall's folders. The first start
/// after that brings them into Starfall's own, once.
enum OwnFolders {
    static let doneKey = "starfall.ownFolders"
    static let keysDoneKey = "starfall.ownKeychain"
    /// Sockets, tokens, locks and an unfinished update stay: they belong to a run, not to the user.
    static let items: [(from: String, to: String, names: [String])] = [
        (".freefall", ".starfall",
         ["memory.json", "app-notes.json", "tasks.sqlite-wal", "tasks.sqlite-shm", "tasks.sqlite", "cli-consent.json", "catalog", "runs"]),
        (".config/freefall", ".config/starfall", ["config.toml"]),
        ("Library/Application Support/Freefall", "Library/Application Support/Starfall",
         ["history.json", "manual-accessibility.json", "models"]),
        ("Library/Logs/Freefall", "Library/Logs/Starfall", ["brain.log", "brain.1.log", "brain.2.log", "brain.3.log"]),
    ]

    static var freefallInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "ai.freefall.app") != nil
    }

    /// The API keys, once. A Starfall never set up before leaves Freefall's alone.
    static func adoptKeys(_ store: UserDefaults, from old: String = KeychainStore.freefallService) {
        guard !store.bool(forKey: keysDoneKey) else { return }
        if !store.bool(forKey: "onboarded") || KeychainStore.adopt(from: old) { store.set(true, forKey: keysDoneKey) }
    }

    /// `keep`: Freefall is installed too and may still use the originals, so they are copied.
    /// A failure leaves the original where it is and is tried again at the next start.
    static func adopt(_ store: UserDefaults, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                      keep: Bool = freefallInstalled) {
        guard !store.bool(forKey: doneKey) else { return }
        // Never set up: whatever is in Freefall's folders is Freefall's.
        guard store.bool(forKey: "onboarded") else { return store.set(true, forKey: doneKey) }
        if store.string(forKey: "brainURL") == "ws://127.0.0.1:8765/v1/session" { store.removeObject(forKey: "brainURL") }
        let files = FileManager.default
        var failed = false
        for item in items {
            let from = home.appendingPathComponent(item.from), to = home.appendingPathComponent(item.to)
            for name in item.names {
                let old = from.appendingPathComponent(name), new = to.appendingPathComponent(name)
                guard files.fileExists(atPath: old.path), !files.fileExists(atPath: new.path) else { continue }
                do {
                    try files.createDirectory(at: to, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    if keep {
                        // Through a second name, so a copy cut short is never taken for the record.
                        let part = to.appendingPathComponent(name + ".part")
                        try? files.removeItem(at: part)
                        try files.copyItem(at: old, to: part)
                        try files.moveItem(at: part, to: new)
                    } else {
                        try files.moveItem(at: old, to: new)
                    }
                } catch {
                    failed = true
                    NSLog("Starfall could not bring over %@: %@", name, error.localizedDescription)
                }
            }
        }
        if !failed { store.set(true, forKey: doneKey) }
    }
}
