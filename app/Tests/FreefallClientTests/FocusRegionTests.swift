import Foundation
import FreefallCore
import Testing
@testable import FreefallClient

/// The part of the screen a background Claude Code request sees.
@Suite struct FocusRegionTests {
    let wide = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 5120, heightPt: 1440, scale: 1)

    func region(_ windows: [(x: Double, y: Double, w: Double, h: Double)]) -> [Double]? {
        ScreenCapturer.focusRegion(windows: windows, in: wide).map { [$0.x, $0.y, $0.widthPt, $0.heightPt] }
    }

    @Test func onlyTheFrontWindowAndItsDialogs() {
        #expect(region([(100, 50, 1200, 900), (3000, 0, 2000, 1400)]) == [100, 50, 1200, 900])
        #expect(region([(500, 300, 300, 200), (100, 50, 1200, 900)]) == [100, 50, 1200, 900])
        #expect(region([(1200, 300, 180, 200), (100, 50, 1200, 900)]) == [100, 50, 1280, 900])
    }

    @Test func noWindowHere() {
        #expect(region([]) == nil)
        #expect(region([(6000, 0, 800, 600), (10, 10, 20, 20)]) == nil)
    }

    @Test func aPointQueryIsNotTheFocusQuery() {
        #expect(ClientSession.queryPoint(ClientSession.focusQuery) == nil)
        #expect(ClientSession.queryPoint("@10,20") == CGPoint(x: 10, y: 20))
    }

    /// An app in front with no window (Finder) is looked for once; one just
    /// opened until its window shows; neither once another app is wanted.
    @Test func windowIsWaitedForOnlyWhileTheAppIsOpeningAndWanted() async {
        func run(_ seconds: Double, shownAt: Int, wantedUntil: Int = .max) async -> (Bool, Int) {
            var looks = 0
            let current = await ScreenCapturer.poll(for: seconds, while: { looks < wantedUntil }) {
                looks += 1
                return looks >= shownAt
            }
            return (current, looks)
        }
        #expect(await run(0, shownAt: .max) == (true, 1))
        #expect(await run(4, shownAt: 3) == (true, 3))
        #expect(await run(4, shownAt: .max, wantedUntil: 2) == (false, 2))
    }
}
