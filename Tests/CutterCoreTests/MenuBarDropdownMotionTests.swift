import Foundation
import Testing

@testable import CutterCore

private typealias Motion = MenuBarDropdownMotion

/// Every sixtieth of a second from the start to a little past the end.
private func moments(upTo end: TimeInterval) -> [TimeInterval] {
    stride(from: 0, through: end + 0.05, by: 1.0 / 60).map { $0 }
}

@Suite struct MenuBarDropdownMotionTests {
    // MARK: - The spring

    @Test func theSpringStartsAtRestAndArrives() {
        #expect(Motion.spring(0) == 0)
        #expect(Motion.spring(-1) == 0)
        #expect(abs(Motion.spring(Motion.enterDuration) - 1) < 0.005)
        #expect(abs(Motion.spring(2) - 1) < 0.000_001)
    }

    /// Crisp: most of the way in a tenth of a second.
    @Test func theSpringIsQuick() {
        #expect(Motion.spring(0.1) > 0.75)
        #expect(Motion.spring(0.2) > 0.97)
        #expect(Motion.springResponse >= 0.22)
        #expect(Motion.springResponse <= 0.28)
    }

    /// Alive, and never bouncy: it passes its place by less than a hundredth, once.
    @Test func theSpringDoesNotBounce() {
        let values = stride(from: 0.0, through: 1.0, by: 0.001).map { Motion.spring($0) }
        let highest = values.max() ?? 0
        #expect(highest > 1)
        #expect(highest < 1.01)
        // Up to its highest it only rises.
        let peak = values.firstIndex(of: highest) ?? 0
        #expect(zip(values[..<peak], values[1...peak]).allSatisfy { $0 <= $1 })
        // And after that it never comes back below its place by anything to see.
        #expect(values[peak...].allSatisfy { $0 > 0.9999 })
    }

    @Test func easingOutRunsFromNoughtToOne() {
        #expect(Motion.easeOut(0) == 0)
        #expect(Motion.easeOut(1) == 1)
        #expect(Motion.easeOut(-3) == 0)
        #expect(Motion.easeOut(7) == 1)
        #expect(Motion.easeOut(0.5) > 0.5)
    }

    // MARK: - Coming in

    /// A little small, a little high and not there; then its own size, in its place.
    @Test func itComesInFromSmallAndHigh() {
        let start = Motion.enterStart(reduceMotion: false)
        #expect(start.opacity == 0)
        #expect(start.scale >= 0.90)
        #expect(start.scale <= 0.92)
        #expect(start.lift >= 6)
        #expect(start.lift <= 8)

        let first = Motion.pose(.entering, from: start, elapsed: 0, reduceMotion: false)
        #expect(first.pose == start)
        #expect(!first.isDone)

        let last = Motion.pose(.entering, from: start, elapsed: Motion.enterDuration, reduceMotion: false)
        #expect(last.pose == Motion.shown)
        #expect(last.isDone)
    }

    /// It is fully there well before it has stopped moving, and what is left of the
    /// motion when it stops is too small to see.
    @Test func itIsThereBeforeItHasSettled() {
        let start = Motion.enterStart(reduceMotion: false)
        let faded = Motion.pose(.entering, from: start, elapsed: Motion.fadeInDuration, reduceMotion: false).pose
        #expect(faded.opacity == 1)
        #expect(faded.scale < 1)
        #expect(Motion.fadeInDuration < Motion.enterDuration / 2)

        let nearlyDone = Motion.pose(.entering, from: start, elapsed: Motion.enterDuration - 0.001, reduceMotion: false).pose
        #expect(abs(nearlyDone.scale - 1) < 0.001)
        #expect(abs(nearlyDone.lift) < 0.05)
    }

    /// On the way in it is never larger than itself by anything to see, never below
    /// its place by a tenth of a point, and never more or less than there.
    @Test func comingInStaysWithinItself() {
        let start = Motion.enterStart(reduceMotion: false)
        for moment in moments(upTo: Motion.enterDuration) {
            let pose = Motion.pose(.entering, from: start, elapsed: moment, reduceMotion: false).pose
            #expect(pose.scale <= 1.001)
            #expect(pose.scale >= start.scale)
            #expect(pose.lift >= -0.1)
            #expect(pose.lift <= start.lift)
            #expect(pose.opacity >= 0)
            #expect(pose.opacity <= 1)
        }
    }

    // MARK: - Going away

    /// A quick tuck back up: shorter than coming in, and less of it.
    @Test func itLeavesQuicklyWithASmallTuck() {
        let end = Motion.leaveEnd(reduceMotion: false)
        #expect(end.opacity == 0)
        #expect(end.scale == 0.95)
        #expect(end.lift == 4)
        #expect(Motion.leaveDuration >= 0.12)
        #expect(Motion.leaveDuration <= 0.15)
        #expect(Motion.leaveDuration < Motion.enterDuration / 2)

        let first = Motion.pose(.leaving, from: Motion.shown, elapsed: 0, reduceMotion: false)
        #expect(first.pose == Motion.shown)
        #expect(!first.isDone)
        let last = Motion.pose(.leaving, from: Motion.shown, elapsed: Motion.leaveDuration, reduceMotion: false)
        #expect(last.pose == end)
        #expect(last.isDone)

        // It only ever fades on the way out.
        var before: CGFloat = 1
        for moment in moments(upTo: Motion.leaveDuration) {
            let pose = Motion.pose(.leaving, from: Motion.shown, elapsed: moment, reduceMotion: false).pose
            #expect(pose.opacity <= before)
            #expect(pose.scale <= 1)
            #expect(pose.scale >= end.scale)
            before = pose.opacity
        }
    }

    // MARK: - Turning round

    /// Turned round half-way, it goes on from how it was drawn then: nothing jumps.
    @Test func turnedRoundItGoesOnFromWhereItWas() {
        let halfIn = Motion.pose(.entering, from: Motion.enterStart(reduceMotion: false), elapsed: 0.05, reduceMotion: false).pose
        #expect(halfIn.opacity > 0)
        #expect(halfIn.opacity < 1)
        #expect(Motion.pose(.leaving, from: halfIn, elapsed: 0, reduceMotion: false).pose == halfIn)
        #expect(Motion.pose(.leaving, from: halfIn, elapsed: 1, reduceMotion: false).pose == Motion.leaveEnd(reduceMotion: false))

        let halfOut = Motion.pose(.leaving, from: Motion.shown, elapsed: 0.05, reduceMotion: false).pose
        #expect(halfOut.opacity > 0)
        #expect(halfOut.opacity < 1)
        #expect(Motion.pose(.entering, from: halfOut, elapsed: 0, reduceMotion: false).pose == halfOut)
        #expect(Motion.pose(.entering, from: halfOut, elapsed: 1, reduceMotion: false).pose == Motion.shown)
    }

    // MARK: - Reduce Motion

    /// With Reduce Motion the list fades and does nothing else: its own size and in
    /// its place at every moment, both ways.
    @Test func withReduceMotionItOnlyFades() {
        let start = Motion.enterStart(reduceMotion: true)
        #expect(start == Motion.Pose(opacity: 0, scale: 1, lift: 0))
        #expect(Motion.leaveEnd(reduceMotion: true) == Motion.Pose(opacity: 0, scale: 1, lift: 0))

        var opacities: [CGFloat] = []
        for moment in moments(upTo: Motion.reducedFadeInDuration) {
            let pose = Motion.pose(.entering, from: start, elapsed: moment, reduceMotion: true).pose
            #expect(pose.scale == 1)
            #expect(pose.lift == 0)
            opacities.append(pose.opacity)
        }
        #expect(opacities.first == 0)
        #expect(opacities.last == 1)
        #expect(opacities.contains { $0 > 0 && $0 < 1 })

        for moment in moments(upTo: Motion.reducedFadeOutDuration) {
            let pose = Motion.pose(.leaving, from: Motion.shown, elapsed: moment, reduceMotion: true).pose
            #expect(pose.scale == 1)
            #expect(pose.lift == 0)
        }
        #expect(Motion.pose(.entering, from: start, elapsed: Motion.reducedFadeInDuration, reduceMotion: true).isDone)
        #expect(Motion.pose(.leaving, from: Motion.shown, elapsed: Motion.reducedFadeOutDuration, reduceMotion: true).isDone)
    }

    // MARK: - Where it grows from

    /// Under the middle of the icon: the middle of the sheet when the sheet is
    /// centred under it.
    @Test func itGrowsFromUnderTheIcon() {
        // An icon whose middle is at 1218, and a sheet 300 wide centred under it.
        #expect(Motion.anchorX(iconMidX: 1218, sheetMinX: 1068, sheetWidth: 300) == 150)
    }

    /// Near the edge of a display the sheet is kept on the display, and the point
    /// follows the icon off the sheet's middle.
    @Test func nearAnEdgeItGrowsFromWhereTheIconIs() {
        // The sheet stopped 8 pt short of a display 1600 wide; the icon is further right.
        #expect(Motion.anchorX(iconMidX: 1558, sheetMinX: 1292, sheetWidth: 300) == 266)
        // And against a left edge.
        #expect(Motion.anchorX(iconMidX: 58, sheetMinX: 8, sheetWidth: 300) == 50)
    }

    /// It stays on the straight part of the top edge: never in a rounded corner, and
    /// never off the sheet.
    @Test func itNeverGrowsFromACorner() {
        #expect(Motion.anchorX(iconMidX: 1596, sheetMinX: 1292, sheetWidth: 300) == 274)
        #expect(Motion.anchorX(iconMidX: 2000, sheetMinX: 1292, sheetWidth: 300) == 274)
        #expect(Motion.anchorX(iconMidX: 10, sheetMinX: 8, sheetWidth: 300) == 26)
        #expect(Motion.anchorX(iconMidX: -500, sheetMinX: 8, sheetWidth: 300) == 26)
        // A sheet too narrow for two corners grows from its middle.
        #expect(Motion.anchorX(iconMidX: 0, sheetMinX: 0, sheetWidth: 40) == 20)
    }

    /// Sized about a point, that point stays, and the rest comes towards it.
    @Test func sizingAboutAPointLeavesThePointWhereItIs() {
        let anchor = CGPoint(x: 266, y: 316)
        #expect(Motion.scaled(anchor, by: 0.5, about: anchor) == anchor)
        #expect(Motion.scaled(CGPoint(x: 0, y: 0), by: 0.5, about: anchor) == CGPoint(x: 133, y: 158))
        #expect(Motion.scaled(CGPoint(x: 300, y: 316), by: 0.5, about: anchor) == CGPoint(x: 283, y: 316))
        #expect(Motion.scaled(CGPoint(x: 12, y: 34), by: 1, about: anchor) == CGPoint(x: 12, y: 34))
    }
}
