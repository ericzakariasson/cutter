import Foundation

/// How the list of hidden menu bar icons comes and goes.
///
/// Everything else of Cutter's appears and is gone at once. The list is the exception:
/// it drops in from under Cutter's icon on a short spring, a little small and a little
/// high at first, and leaves with a quick tuck back up. With Reduce Motion on it only
/// fades. The sums are here, apart from AppKit, so that they can be tested; what is
/// done with them is in `MenuBarDropdownController`.
public enum MenuBarDropdownMotion {
    /// How the sheet is drawn at one moment.
    public struct Pose: Equatable, Sendable {
        /// 0 is not there, 1 is fully there.
        public var opacity: CGFloat
        /// Its size, 1 being its own, about the point on its top edge under the icon.
        public var scale: CGFloat
        /// How many points above its resting place it is.
        public var lift: CGFloat

        public init(opacity: CGFloat, scale: CGFloat, lift: CGFloat) {
            self.opacity = opacity
            self.scale = scale
            self.lift = lift
        }
    }

    public enum Direction: Equatable, Sendable {
        case entering
        case leaving
    }

    /// At rest: fully there, its own size, in its place.
    public static let shown = Pose(opacity: 1, scale: 1, lift: 0)

    /// Where it comes in from. With Reduce Motion it is in its place from the start,
    /// and only fades.
    public static func enterStart(reduceMotion: Bool) -> Pose {
        reduceMotion ? Pose(opacity: 0, scale: 1, lift: 0) : Pose(opacity: 0, scale: 0.92, lift: 8)
    }

    /// Where it goes out to.
    public static func leaveEnd(reduceMotion: Bool) -> Pose {
        reduceMotion ? Pose(opacity: 0, scale: 1, lift: 0) : Pose(opacity: 0, scale: 0.95, lift: 4)
    }

    /// The spring that brings it in: how long one swing would take, and how firmly it
    /// is held back. Held back this much it goes past its place by half a percent and
    /// no more: it arrives with a little life and does not bounce.
    public static let springResponse: TimeInterval = 0.25
    public static let springDamping: Double = 0.86
    /// After this long the spring is within a third of a percent of its place, and
    /// coming in is over.
    public static let enterDuration: TimeInterval = 0.3
    /// It is fully there well before it has stopped moving.
    public static let fadeInDuration: TimeInterval = 0.12
    public static let leaveDuration: TimeInterval = 0.13
    /// With Reduce Motion: a fade and nothing else.
    public static let reducedFadeInDuration: TimeInterval = 0.12
    public static let reducedFadeOutDuration: TimeInterval = 0.1

    /// How far the spring has come after a time: 0 at the start, 1 at rest.
    public static func spring(_ elapsed: TimeInterval) -> CGFloat {
        guard elapsed > 0 else {
            return 0
        }
        let natural = 2 * Double.pi / springResponse
        let damped = natural * (1 - springDamping * springDamping).squareRoot()
        let decay = exp(-springDamping * natural * elapsed)
        let swing = cos(damped * elapsed) + (springDamping * natural / damped) * sin(damped * elapsed)
        return CGFloat(1 - decay * swing)
    }

    /// Fast at first, gentle at the end. 0 gives 0 and 1 gives 1.
    public static func easeOut(_ fraction: Double) -> CGFloat {
        let left = 1 - min(max(fraction, 0), 1)
        return CGFloat(1 - left * left * left)
    }

    /// How the sheet is drawn a while after it began to come in or to leave, starting
    /// from however it was drawn then. Starting from where it was is what lets a
    /// click turn it round half-way: it never jumps. `isDone` says when it has
    /// arrived.
    public static func pose(
        _ direction: Direction, from start: Pose, elapsed: TimeInterval, reduceMotion: Bool
    ) -> (pose: Pose, isDone: Bool) {
        func between(_ from: CGFloat, _ to: CGFloat, _ progress: CGFloat) -> CGFloat {
            from + (to - from) * progress
        }
        switch direction {
        case .entering:
            let fade = reduceMotion ? reducedFadeInDuration : fadeInDuration
            let total = reduceMotion ? reducedFadeInDuration : enterDuration
            guard elapsed < total else {
                return (shown, true)
            }
            // With Reduce Motion it is in its place at once, wherever it began.
            let moved = reduceMotion ? 1 : spring(elapsed)
            return (Pose(
                opacity: between(start.opacity, shown.opacity, easeOut(elapsed / fade)),
                scale: between(start.scale, shown.scale, moved),
                lift: between(start.lift, shown.lift, moved)
            ), false)
        case .leaving:
            let end = leaveEnd(reduceMotion: reduceMotion)
            let total = reduceMotion ? reducedFadeOutDuration : leaveDuration
            guard elapsed < total else {
                return (end, true)
            }
            let progress = easeOut(elapsed / total)
            return (Pose(
                opacity: between(start.opacity, end.opacity, progress),
                scale: reduceMotion ? start.scale : between(start.scale, end.scale, progress),
                lift: reduceMotion ? start.lift : between(start.lift, end.lift, progress)
            ), false)
        }
    }

    /// Where along the sheet's top edge it grows from, counted from the sheet's left
    /// edge: the point under the middle of Cutter's icon. Usually that is the middle
    /// of the sheet. Near the edge of a display the sheet is kept on the display and
    /// the icon is off its middle, and then the point follows the icon. It stays on
    /// the straight part of the edge, clear of the rounded corners.
    public static func anchorX(iconMidX: CGFloat, sheetMinX: CGFloat, sheetWidth: CGFloat, cornerInset: CGFloat = 26) -> CGFloat {
        let inset = min(cornerInset, sheetWidth / 2)
        return min(max(iconMidX - sheetMinX, inset), sheetWidth - inset)
    }

    /// What scaling about a point does to any other point: the point itself stays.
    /// Used to check the transform that is put on the sheet.
    public static func scaled(_ point: CGPoint, by scale: CGFloat, about anchor: CGPoint) -> CGPoint {
        CGPoint(x: anchor.x + (point.x - anchor.x) * scale, y: anchor.y + (point.y - anchor.y) * scale)
    }
}
