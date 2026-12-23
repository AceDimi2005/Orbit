import CoreGraphics
import Foundation

/// A press Orbit's own screens react to while no stream has the controller.
enum PadPress: String, CaseIterable {
    case up, down, left, right
    /// Cross on a PlayStation controller, A on an Xbox one.
    case confirm
    /// Circle, or B.
    case back
    /// Square, or X: the shortcut of what is chosen (a game: stream it right away).
    case quick
    /// Triangle, or Y.
    case more
    case previousTab, nextTab
    /// The triggers: the previous or next launcher in Play.
    case previousFilter, nextFilter
    /// Options, or Menu.
    case menu

    var isDirection: Bool { self == .up || self == .down || self == .left || self == .right }
}

/// Which control a direction leads to, from where the controls are on the screen.
enum PadFocusMap {
    /// The place in `frames` of the control `direction` leads to from `current`, or nil when there is none that way.
    ///
    /// Left and right stay in the row: only controls beside `current` count. Up and down prefer a control in the same
    /// column, then the nearest one to the side, so leaving a full-width row still lands somewhere sensible.
    static func next(_ direction: PadPress, from current: CGRect, among frames: [CGRect]) -> Int? {
        var best: (index: Int, score: CGFloat)?
        for (index, frame) in frames.enumerated() {
            guard let score = score(direction, from: current, to: frame) else { continue }
            if best == nil || score < best!.score { best = (index, score) }
        }
        return best?.index
    }

    private static func score(_ direction: PadPress, from current: CGRect, to frame: CGRect) -> CGFloat? {
        guard !frame.isEmpty, frame != current else { return nil }
        let isVertical = direction == .up || direction == .down
        // Along the way of travel and across it, always growing in the direction of travel.
        let sign: CGFloat = direction == .down || direction == .right ? 1 : -1
        let from = isVertical ? Span(current.minY, current.maxY) : Span(current.minX, current.maxX)
        let to = isVertical ? Span(frame.minY, frame.maxY) : Span(frame.minX, frame.maxX)
        let fromAcross = isVertical ? Span(current.minX, current.maxX) : Span(current.minY, current.maxY)
        let toAcross = isVertical ? Span(frame.minX, frame.maxX) : Span(frame.minY, frame.maxY)

        let gap = sign > 0 ? to.low - from.high : from.low - to.high
        // Neighbours may touch or overlap a little (a close button over a picture), never by more than half.
        guard (to.middle - from.middle) * sign > 1, gap > -min(from.length, to.length) / 2 else { return nil }
        let shared = min(fromAcross.high, toAcross.high) - max(fromAcross.low, toAcross.low)
        if !isVertical {
            guard shared > min(fromAcross.length, toAcross.length) * 0.3 else { return nil }
        }
        let aside = max(0, -shared)
        return max(0, gap) + aside * 2 + abs(toAcross.middle - fromAcross.middle) * 0.05
    }

    /// Where to start on a screen: the first control from the top, then from the left. Controls whose tops are within
    /// a few points of each other are one row.
    static func first(among frames: [CGRect]) -> Int? {
        frames.indices.min { a, b in
            let one = frames[a], other = frames[b]
            return abs(one.minY - other.minY) > 12 ? one.minY < other.minY : one.minX < other.minX
        }
    }

    /// How far a scroll view must move, along one axis, so that `low...high` is inside `visibleLow...visibleHigh`
    /// with `margin` to spare. Zero when it already is.
    static func scroll(toShow low: CGFloat, _ high: CGFloat, in visibleLow: CGFloat, _ visibleHigh: CGFloat, margin: CGFloat) -> CGFloat {
        let room = visibleHigh - visibleLow
        // Taller than the screen: show its top.
        if high - low + 2 * margin >= room { return low - margin - visibleLow }
        if low - margin < visibleLow { return low - margin - visibleLow }
        if high + margin > visibleHigh { return high + margin - visibleHigh }
        return 0
    }

    private struct Span {
        let low, high: CGFloat
        init(_ low: CGFloat, _ high: CGFloat) { self.low = low; self.high = high }
        var length: CGFloat { high - low }
        var middle: CGFloat { (low + high) / 2 }
    }
}

/// Turns what a controller holds down into presses: one per push, and a direction repeats while it is held.
struct PadPressReader {
    var repeatDelay: TimeInterval = 0.42
    var repeatEvery: TimeInterval = 0.13
    private var held: Set<PadPress> = []
    private var nextRepeat: TimeInterval = 0
    /// After a stream or a trip to another app, buttons still held down don't count until they were let go.
    private var waitsForRelease = true

    init(repeatDelay: TimeInterval = 0.42, repeatEvery: TimeInterval = 0.13) {
        self.repeatDelay = repeatDelay
        self.repeatEvery = repeatEvery
    }

    mutating func reset() {
        held = []
        waitsForRelease = true
    }

    mutating func read(_ down: Set<PadPress>, at time: TimeInterval) -> [PadPress] {
        if waitsForRelease {
            if down.isEmpty { waitsForRelease = false }
            return []
        }
        let fresh = PadPress.allCases.filter { down.contains($0) && !held.contains($0) }
        held = down
        if fresh.contains(where: \.isDirection) {
            nextRepeat = time + repeatDelay
            return fresh
        }
        if let direction = PadPress.allCases.first(where: { $0.isDirection && down.contains($0) }), time >= nextRepeat {
            nextRepeat = time + repeatEvery
            return fresh + [direction]
        }
        return fresh
    }
}

/// The direction a stick points to. It has to be pushed well out to count, and to come back further to be let go,
/// so a resting thumb doesn't move the choice.
struct PadStick {
    private(set) var direction: PadPress?

    mutating func read(x: Float, y: Float) -> PadPress? {
        let reach = max(abs(x), abs(y))
        guard reach > (direction == nil ? 0.55 : 0.35) else { direction = nil; return nil }
        // Keep the direction while the stick wanders near a diagonal.
        let isHorizontal: Bool
        switch direction {
        case .left, .right: isHorizontal = abs(x) * 1.4 > abs(y)
        case .up, .down: isHorizontal = abs(x) > abs(y) * 1.4
        default: isHorizontal = abs(x) > abs(y)
        }
        direction = isHorizontal ? (x > 0 ? .right : .left) : (y > 0 ? .up : .down)
        return direction
    }
}
