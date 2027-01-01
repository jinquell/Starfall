import CoreGraphics
import Foundation
import Testing
@testable import FreefallClient
@testable import FreefallCore

/// Mail's compose body reports AXValue "" whatever it shows, so every line
/// typed into it failed with typed_text_not_seen (cases mail-004, mail-005).
/// The check after typing reads its text (WebAreaText) instead.
@Suite struct MailBodyLandedTests {
    static let m = Mapping(shotW: 1000, shotH: 1000, display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1000, heightPt: 1000, scale: 1))
    static let bodyFrame = CGRect(x: 100, y: 300, width: 800, height: 500)
    static let typedText = "Hello from test"

    /// The probe on a test Mac: an AXWebArea "message body", AXValue "",
    /// the text in its marker range (`webText`, polled).
    static func body(webText: @escaping () -> String?) -> FocusedInput {
        FocusedInput(role: "AXWebArea", editable: true, frame: bodyFrame, name: "message body",
                     readValue: { "" }, readWebText: webText)
    }

    func executor(_ poster: RecordingPoster, focus: FocusedInput) -> Executor {
        let ex = Executor(mode: .drive, poster: poster)
        ex.frontmostPID = { 42 }
        ex.readFocus = { _ in .element(focus) }
        ex.readElementAt = { _, _ in .element(focus) }
        ex.focusSleep = { _ in }
        ex.typesIntoSecureField = { false }
        return ex
    }

    func typed(_ poster: RecordingPoster) -> Bool { poster.log.contains { $0.0.kind == .unicode || $0.0.kind == .keyDown } }

    @Test func theProbeShapeLands() {
        var polls = 0
        // One read before typing (the empty body), then the typed text.
        let f = Self.body { polls += 1; return polls > 1 ? Self.typedText : "" }
        let poster = RecordingPoster()
        let out = executor(poster, focus: f).execute(.type(text: Self.typedText), mapping: Self.m)
        #expect(out.ok, "\(out.error ?? "")")
        #expect(typed(poster) && out.observed["focus_verified"] == "true")
        #expect(out.observed.values.allSatisfy { !$0.contains(Self.typedText) })
    }

    @Test func theTextShowingLateStillLands() {
        var polls = 0
        let f = Self.body { polls += 1; return polls > 20 ? "\(Self.typedText)\n" : "\n" }
        #expect(executor(RecordingPoster(), focus: f).execute(.type(text: Self.typedText), mapping: Self.m).ok)
    }

    @Test func readButMissingIsNotSeenAndNeverQuotesTheText() {
        // The keys went to another window: the body never changes.
        let f = Self.body { "\n" }
        let poster = RecordingPoster()
        let out = executor(poster, focus: f).execute(.type(text: Self.typedText), mapping: Self.m)
        #expect(!out.ok && out.error?.hasPrefix("typed_text_not_seen") == true)
        #expect(typed(poster))
        #expect(out.error?.contains(Self.typedText) == false)
        #expect(out.observed.values.allSatisfy { !$0.contains(Self.typedText) })
    }

    @Test func unreadableIsNotSeen() {
        let f = Self.body { nil }
        let out = executor(RecordingPoster(), focus: f).execute(.type(text: Self.typedText), mapping: Self.m)
        #expect(!out.ok && out.error?.hasPrefix("typed_text_not_seen") == true)
        #expect(out.error?.contains(Self.typedText) == false)
    }

    /// A reply quotes the message: text already in the body must show once more.
    @Test func textAlreadyInTheBodyMustShowOnceMore() {
        let quoted = "\n\nOn Monday someone wrote:\n\(Self.typedText)"
        var polls = 0
        let unchanged = Self.body { polls += 1; return polls > 1 ? "\n" + quoted : quoted }
        #expect(executor(RecordingPoster(), focus: unchanged).execute(.type(text: Self.typedText), mapping: Self.m)
            .error?.hasPrefix("typed_text_not_seen") == true)
        polls = 0
        let landed = Self.body { polls += 1; return polls > 1 ? Self.typedText + quoted : quoted }
        #expect(executor(RecordingPoster(), focus: landed).execute(.type(text: Self.typedText), mapping: Self.m).ok)
    }

    /// A review case: a body unread before typing but read after. A
    /// signature or quoted reply already holding the line must not pass as
    /// landed, so without the before read it is not seen, even with the text there.
    @Test func textUnreadBeforeTypingIsNotSeenEvenWhenItShowsAfter() {
        let signature = "\(Self.typedText)\n--\nSent from a test Mac"
        var polls = 0
        let f = Self.body { polls += 1; return polls > 1 ? signature : nil }
        let poster = RecordingPoster()
        let out = executor(poster, focus: f).execute(.type(text: Self.typedText), mapping: Self.m)
        #expect(!out.ok && out.error?.hasPrefix("typed_text_not_seen") == true)
        #expect(typed(poster) && polls == 1)  // read once before typing, never polled after
        #expect(out.error?.contains(Self.typedText) == false)
    }

    /// Only the compose body is read this way: a web area without a text
    /// reader (any other app) keeps the value check, which cannot read it.
    @Test func otherWebAreasKeepTheValueCheck() {
        let page = FocusedInput(role: "AXWebArea", editable: true, frame: Self.bodyFrame, name: "page", readValue: { nil })
        #expect(executor(RecordingPoster(), focus: page).execute(.type(text: Self.typedText), mapping: Self.m).ok)
    }

    @Test func typeLandWaitZeroTurnsTheCheckOff() {
        let ex = executor(RecordingPoster(), focus: Self.body { nil })
        ex.typeLandWait = 0
        #expect(ex.execute(.type(text: Self.typedText), mapping: Self.m).ok)
    }

    @Test func aSecureBodyIsNeverRead() {
        var reads = 0
        let f = FocusedInput(role: "AXWebArea", editable: true, isSecure: true, frame: Self.bodyFrame, name: "message body",
                             readWebText: { reads += 1; return nil })
        let ex = executor(RecordingPoster(), focus: f)
        _ = ex.execute(.type(text: "x"), mapping: Self.m, confirmed: true)
        #expect(reads == 0)
    }

    // MARK: static-text fallback

    struct Node {
        var role: String
        var value: String?
        var kids: [Node] = []
    }

    static func gather(_ n: Node, limit: Int = WebAreaText.searchLimit) -> String? {
        WebAreaText.staticText(n, role: { $0.role }, value: { $0.value }, children: { $0.kids }, limit: limit)
    }

    @Test func staticTextsJoinInDocumentOrder() {
        let tree = Node(role: "AXWebArea", value: "", kids: [
            Node(role: "AXGroup", kids: [Node(role: "AXStaticText", value: "Hello "), Node(role: "AXStaticText", value: "from")]),
            Node(role: "AXStaticText", value: " test"),
        ])
        #expect(Self.gather(tree) == Self.typedText)
    }

    @Test func noStaticTextIsUnreadable() {
        #expect(Self.gather(Node(role: "AXWebArea", value: "", kids: [Node(role: "AXGroup")])) == nil)
    }

    @Test func theWalkStopsAtItsLimit() {
        let tree = Node(role: "AXWebArea", kids: (0..<50).map { _ in Node(role: "AXGroup") } + [Node(role: "AXStaticText", value: "late")])
        #expect(Self.gather(tree, limit: 10) == nil)
        #expect(Self.gather(tree, limit: 60) == "late")
    }

    /// Mail behind another app names nothing focused while its body has focus.
    @Test func theOnlyBodyOfTheWindowIsFoundAndTwoAreNone() {
        let tree = [0: [1, 2], 1: [3], 2: [4, 5]]
        func find(_ bodies: Set<Int>, limit: Int = 300) -> Int? {
            MailComposeBody.body(in: 0, isBody: { bodies.contains($0) }, children: { tree[$0] ?? [] }, limit: limit)
        }
        #expect(find([4]) == 4 && find([]) == nil && find([3, 4]) == nil && find([5], limit: 3) == nil)
    }

    /// Behind another app the body takes the keys on some tries and drops
    /// them on others, and the line said ok either way.
    @Test func inBackgroundMailComesForwardOnlyWhenTheKeysWereDropped() {
        // takesAt: the post the body takes; 0 never, -1 a part of the first.
        // Confirmed only when every line shows, blank lines aside.
        for (takesAt, text, shows) in [(1, "One\n\nTwo\n", "One\n\n\nTwo"), (1, "One\nTwo", "One\nTw"), (1, "One\nTwo", "OneTwo"),
                                       (1, Self.typedText, Self.typedText), (2, Self.typedText, Self.typedText),
                                       (2, "First line\nSecond", "First line\nSecond"),
                                       (0, Self.typedText, ""), (-1, Self.typedText, "Hel")] {
            let poster = RecordingPoster()
            let perPost = EventPlannerCount.keys(of: text)
            let body = Self.body {
                let posts = poster.log.filter { $0.0.kind == .unicode || $0.0.kind == .keyDown }.count / perPost
                return takesAt != 0 && posts >= abs(takesAt) ? shows : ""
            }
            let ex = executor(poster, focus: body)
            ex.mode = .background
            ex.resolveOpen = { _ in .app(path: "/tmp/FixtureApp.app") }
            ex.performOpen = { _, _ in nil }
            ex.runningPID = { _ in 42 }
            ex.webContentApp = { _ in false }
            ex.drawsWebPages = { _ in false }
            ex.mailBody = { $0 == 42 ? (body, {}) : nil }
            ex.mailComposeBody = { _ in true }
            ex.showsWindow = { _ in false }
            ex.sinceUserKey = { 1_000 }
            ex.userDragging = { false }
            ex.settleBeforeGivingBack = 0
            var front: pid_t = 7, asked: [pid_t] = []
            ex.frontmostPID = { front }
            ex.activate = { asked.append($0); front = $0 }
            _ = ex.execute(.open(target: "FixtureApp"), mapping: nil)
            (front, asked) = (7, [])
            let out = ex.execute(.type(text: text), mapping: nil)
            #expect(out.ok == (takesAt > 0), "\(takesAt) \(out.error ?? "")")
            let whole = shows.split(separator: "\n") == text.split(separator: "\n")
            #expect(!out.ok || (out.observed["confirm"] == nil) == whole, "\(text) \(shows)")
            #expect(asked == (takesAt == 1 || takesAt == -1 ? [] : [42, 7]), "\(takesAt) \(asked)")
            #expect(out.ok || out.error?.hasPrefix("typed_text_not_seen") == true)
        }
    }

    /// A tab from the subject that Mail dropped left the message in the subject.
    @Test func aDroppedTabStillLeavesTheSubject() {
        // works: what moves the keyboard. tab, ax (behind), front (only in front), none.
        for (works, asks) in [("tab", []), ("ax", []), ("front", [42, 7]), ("none", [42, 7])] as [(String, [pid_t])] {
            let poster = RecordingPoster()
            let ex = Executor(mode: .background, poster: poster)
            ex.resolveOpen = { _ in .app(path: "/tmp/FixtureApp.app") }
            ex.performOpen = { _, _ in nil }
            ex.runningPID = { _ in 42 }
            ex.typesIntoSecureField = { false }
            ex.webContentApp = { _ in false }
            ex.drawsWebPages = { _ in false }
            ex.showsWindow = { _ in false }
            ex.sinceUserKey = { 1_000 }
            ex.userDragging = { false }
            ex.settleBeforeGivingBack = 0
            ex.focusSleep = { _ in }
            var front: pid_t = 7, asked: [pid_t] = [], inSubject = true
            ex.frontmostPID = { front }
            ex.activate = { asked.append($0); front = $0 }
            _ = ex.execute(.open(target: "FixtureApp"), mapping: nil)
            (front, asked) = (7, [])
            ex.inMailSubject = { _ in
                if works == "tab", poster.log.contains(where: { $0.0.kind == .keyDown && $0.0.key == "tab" }) { inSubject = false }
                return inSubject
            }
            ex.focusMailBody = { _ in if works == "ax" || (works == "front" && front == 42) { inSubject = false } }
            let out = ex.execute(.press(keys: ["tab"]), mapping: nil)
            #expect(out.ok == (works != "none"), "\(works) \(out.error ?? "")")
            #expect(asked == asks, "\(works) \(asked)")
            #expect(poster.log.filter { $0.0.kind == .keyDown }.count == 1, "the tab goes out once")
        }
    }
}

private enum EventPlannerCount {
    /// Key and text events one post of `text` makes.
    static func keys(of text: String) -> Int {
        let poster = RecordingPoster()
        let ex = Executor(mode: .background, poster: poster)
        ex.runningPID = { _ in 42 }
        ex.resolveOpen = { _ in .app(path: "/tmp/FixtureApp.app") }
        ex.performOpen = { _, _ in nil }
        ex.typesIntoSecureField = { false }
        ex.webContentApp = { _ in false }
        ex.drawsWebPages = { _ in false }
        ex.frontmostPID = { 42 }
        _ = ex.execute(.open(target: "FixtureApp"), mapping: nil)
        _ = ex.execute(.type(text: text), mapping: nil)
        return max(1, poster.log.filter { $0.0.kind == .unicode || $0.0.kind == .keyDown }.count)
    }
}
