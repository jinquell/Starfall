import Foundation
import FreefallCore
import Testing
@testable import FreefallClient

/// A drawing takes several strokes planned on one frame. The ink of the
/// strokes before must not make the next one stale; any other change still does.
@Suite struct OwnStrokeStaleTests {
    @MainActor func session() -> ClientSession {
        var config = SessionConfig()
        config.mode = .dryRun
        let s = ClientSession(config: config)
        s.latest = Mapping(shotW: 1280, shotH: 800,
                           display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1280, heightPt: 800, scale: 1))
        s.history.record(seq: 1, ts: s.clock.now() - 10, changedRect: nil)
        return s
    }

    @MainActor func run(_ s: ClientSession, _ line: String) async -> String? {
        var got: ExecOutcome?
        s.events.commandDone = { _, out in got = out }
        s.queue = [WireCommand(cmdID: "c_1", line: line, frameSeq: 1, mode: "dry-run")]
        s.pump()
        let end = Date().addingTimeInterval(30)
        while got == nil && Date() < end { try? await Task.sleep(nanoseconds: 10_000_000) }
        return got.map { $0.error ?? ($0.ok ? "ok" : "failed") }
    }

    @MainActor func change(_ s: ClientSession, _ seq: UInt32, _ rects: [[Int]]) {
        let x = rects.map { $0[0] }.min()!, y = rects.map { $0[1] }.min()!
        let r = rects.map { $0[0] + $0[2] }.max()!, b = rects.map { $0[1] + $0[3] }.max()!
        s.history.record(seq: seq, ts: s.clock.now(), changedRect: [x, y, r - x, b - y], changedRects: rects)
    }

    @MainActor @Test func theNextStrokeStartsWhereTheLastOneEnded() async {
        let s = session()
        #expect(await run(s, "drag 430 350 700 350") == "ok")
        change(s, 2, [[425, 345, 280, 10]])
        #expect(await run(s, "drag 700 350 700 560") == "ok")
        // The ink, and the Undo button far above, in one picture.
        change(s, 3, [[695, 345, 10, 220], [200, 20, 30, 20]])
        #expect(await run(s, "drag 700 560 430 560") == "ok")
    }

    @MainActor @Test func aCurveGoesOnNextToItsOwnInk() async {
        let s = session()
        for line in ["move 600 200", "hold mouse left", "move 620 220"] { #expect(await run(s, line) == "ok") }
        change(s, 2, [[595, 195, 30, 30]])
        #expect(await run(s, "move 624 226") == "ok")
    }

    @MainActor @Test func anyOtherChangeStillStopsTheStroke() async {
        let s = session()
        #expect(await run(s, "drag 430 350 700 350") == "ok")
        change(s, 2, [[425, 345, 280, 10], [650, 380, 100, 100]])  // a panel opened beside the ink
        #expect(await run(s, "drag 700 350 700 560") == "stale_target")
    }

    @MainActor @Test func aClickOnTheInkIsStillStale() async {
        let s = session()
        #expect(await run(s, "drag 430 350 700 350") == "ok")
        change(s, 2, [[425, 345, 280, 10]])
        #expect(await run(s, "click 700 350") == "stale_target")
    }

    @MainActor @Test func aMovingBannerDoesNotStopAScroll() async {
        let s = session()
        change(s, 2, [[0, 0, 1280, 800]])
        #expect(await run(s, "scroll 750 650 0 613") == "ok")
        #expect(await run(s, "click 750 650") == "stale_target")
    }
}
