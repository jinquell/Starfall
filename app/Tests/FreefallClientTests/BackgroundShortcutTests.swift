import ApplicationServices
import Foundation
import Testing
@testable import FreefallClient
@testable import FreefallCore

/// A Command shortcut for an app that is not in front goes through its menu:
/// TextEdit dropped a posted cmd+n and the line still said it was pressed.
@Suite struct BackgroundShortcutTests {
    func executor(front: pid_t = 7, web: Bool = false, item: Bool = true, presses: Bool = true) -> (Executor, RecordingPoster, () -> Int) {
        let poster = RecordingPoster()
        let e = Executor(mode: .background, poster: poster)
        e.resolveOpen = { _ in .app(path: "/tmp/FixtureApp.app") }
        e.performOpen = { _, _ in nil }
        e.runningPID = { _ in 42 }
        e.typesIntoSecureField = { false }
        e.frontmostPID = { front }
        e.webContentApp = { _ in web }
        e.drawsWebPages = { _ in false }
        e.shortcutItem = { pid, keys in item && pid == 42 && keys == ["cmd", "n"] ? .item(AXNode.application(pid: 42)) : .none }
        e.focusedWindow = { _ in nil }
        e.newWindowWait = 0
        var count = 0
        e.pressMenuItem = { _ in count += 1; return presses }
        _ = e.execute(.open(target: "FixtureApp"), mapping: nil)
        return (e, poster, { count })
    }

    @Test func aShortcutChoosesTheMenuItemAndPostsNothing() {
        let (e, poster, count) = executor()
        let out = e.execute(.press(keys: ["cmd", "n"]), mapping: nil)
        #expect(out.ok && out.via == "ax-menu" && count() == 1)
        #expect(poster.log.isEmpty)
    }

    @Test func anItemThatDoesNotConfirmIsReportedAndNotSentTwice() {
        let (e, poster, count) = executor(presses: false)
        let out = e.execute(.press(keys: ["cmd", "n"]), mapping: nil)
        #expect(out.observed["confirm"] == Executor.unconfirmed && count() == 1)
        #expect(poster.log.isEmpty)
    }

    @Test func theKeysArePostedInFrontOnAPageOrWithoutAnItem() {
        for (e, poster, count) in [executor(front: 42), executor(web: true), executor(item: false)] {
            _ = e.execute(.press(keys: ["cmd", "n"]), mapping: nil)
            #expect(count() == 0 && !poster.log.isEmpty)
        }
    }

    /// Help search opened nothing, and the words searched for were typed into the document.
    @Test func helpSearchIsRefusedBehindAnotherApp() {
        let (e, poster, _) = executor()
        let keys = Command.press(keys: ["cmd", "shift", "/"])
        #expect(e.execute(keys, mapping: nil).error?.hasPrefix("menu_not_available") == true && poster.log.isEmpty)
        let (front, posted, _) = executor(front: 42)
        #expect(front.execute(keys, mapping: nil).ok && !posted.log.isEmpty)
    }

    /// The next line's text went into the old document while the new one opened.
    @Test func aNewDocumentIsWaitedForBeforeTheNextLine() {
        let (e, _, count) = executor()
        let old = AXUIElementCreateApplication(90_131), new = AXUIElementCreateApplication(90_132)
        var reads = 0
        e.focusedWindow = { _ in
            if count() == 1 { reads += 1 }
            return reads > 2 ? new : old
        }
        e.newWindowWait = 30
        #expect(e.execute(.press(keys: ["cmd", "n"]), mapping: nil).ok && reads == 3)
        e.shortcutItem = { _, _ in .item(AXNode.application(pid: 42)) }
        _ = e.execute(.press(keys: ["cmd", "b"]), mapping: nil)
        #expect(count() == 2 && reads == 3)  // opens nothing: not waited for
    }

    /// TextEdit, busy opening, lost cmd+n: the text went into the document already open.
    @Test func menusNotReadYetAreReadAgainAndNeverCountAsPressed() {
        let (e, poster, count) = executor()
        var answers: [AXSearch.ShortcutItem] = [.unread, .none, .item(AXNode.application(pid: 42))]
        e.shortcutItem = { _, _ in answers.removeFirst() }
        #expect(e.execute(.press(keys: ["cmd", "n"]), mapping: nil).via == "ax-menu" && count() == 1)
        e.shortcutItem = { _, _ in .unread }
        e.shortcutWait = 0
        let out = e.execute(.press(keys: ["cmd", "n"]), mapping: nil)
        #expect(!out.ok && out.error == Executor.shortcutUnread && count() == 1)
        #expect(poster.log.isEmpty)
    }

    /// TextEdit had just started and kept File > New off for longer than the usual wait.
    @Test func anAppThatJustStartedIsWaitedForLongerAndAStopEndsTheWait() {
        let (e, poster, count) = executor()
        e.shortcutWait = 0
        e.launchedMenuWait = 30
        var age: TimeInterval = 2, looks = 0
        e.processAge = { _ in age }
        e.shortcutItem = { _, _ in looks += 1; return looks > 2 ? .item(AXNode.application(pid: 42)) : .unread }
        #expect(e.execute(.press(keys: ["cmd", "n"]), mapping: nil).ok && count() == 1 && looks == 3)
        e.shortcutItem = { _, _ in looks += 1; if looks == 5 { e.stopWaiting() }; return .unread }
        #expect(e.execute(.press(keys: ["cmd", "n"]), mapping: nil).error == Executor.shortcutUnread && looks == 5)
        age = 60  // running for a while: not waited for
        #expect(!e.execute(.press(keys: ["cmd", "n"]), mapping: nil).ok && looks == 6 && count() == 1)
        #expect(poster.log.isEmpty)
    }

    /// `menu "File > New"` in TextEdit just opened behind the user's app: refused, and the task ended.
    @Test func aMenuItemStillOffIsLookedForAgainAndTheReasonIsSaid() {
        let (e, poster, count) = executor()
        let line = Command.menu(["File", "New"])
        var looks = 0
        e.menuLeaf = { path, pid, why in
            looks += 1
            guard looks > 2, pid == 42, path == ["File", "New"] else { why("\"New\" cannot be chosen now"); return nil }
            return AXNode.application(pid: 42)
        }
        let out = e.execute(line, mapping: nil, confirmed: true)
        #expect(out.ok && out.via == "ax-menu" && count() == 1 && looks == 3)
        e.shortcutWait = 0
        looks = 0
        #expect(e.execute(line, mapping: nil, confirmed: true).error
            == "menu_not_available: \"New\" cannot be chosen now; nothing was chosen")
        #expect(e.execute(line, mapping: nil).error == "menu unavailable or unconfirmed")  // never without the yes
        #expect(count() == 1 && poster.log.isEmpty)
    }

    /// Mail comes to the front by itself on New Message; letters the user was
    /// typing elsewhere went into its To field.
    @Test func anAppThatComesForwardWhenPressedGivesTheFrontBack() async throws {
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var front: pid_t = 7, back: [pid_t] = []
        }
        for (clicked, mode) in [(false, InputMode.background), (true, .background), (false, .drive)] {
            let (e, _, _) = executor()
            let box = Box()
            e.mode = mode
            e.frontmostPID = { box.lock.withLock { box.front } }
            e.userSwitched = { _ in clicked }
            e.activate = { pid in box.lock.withLock { box.back.append(pid); box.front = pid } }
            e.keepFront(from: 42)
            box.lock.withLock { box.front = 42 }  // the app comes forward
            let end = Date().addingTimeInterval(clicked || mode == .drive ? 0.3 : 5)
            while box.lock.withLock({ box.back.isEmpty }), Date() < end { try await Task.sleep(for: .milliseconds(10)) }
            #expect(box.lock.withLock { box.back } == (clicked || mode == .drive ? [] : [7]))
        }
    }

    @Test func thePressOfAShortcutIsWatched() async throws {
        let (e, _, _) = executor()
        final class Box: @unchecked Sendable { let lock = NSLock(); var front: pid_t = 7, back: pid_t? }
        let box = Box()
        e.frontmostPID = { box.lock.withLock { box.front } }
        e.userSwitched = { _ in false }
        e.activate = { pid in box.lock.withLock { box.back = pid } }
        e.pressMenuItem = { _ in box.lock.withLock { box.front = 42 }; return true }
        #expect(e.execute(.press(keys: ["cmd", "n"]), mapping: nil).ok)
        let end = Date().addingTimeInterval(5)
        while box.lock.withLock({ box.back == nil }), Date() < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(box.lock.withLock { box.back } == 7)
    }
}
