import Foundation

/// What the canvas cursor snapped to, for telling one landing from the next:
/// a snap point (a pin, pad, via, junction or the end of a wire or track),
/// or a track the cursor slides along. Along a track the snapped point moves
/// with the pointer, so it is the track that counts there, not the point.
enum HorizontalSnapTarget: Hashable {
    case point(HorizontalPoint)
    case track(HorizontalSnapTrack)
}

/// The haptics a canvas plays.
enum HorizontalHapticEvent: Equatable, Sendable {
    /// The cursor landed on a snap target while a tool, a move or a
    /// placement was under way.
    case snap
    /// A tool reached what it was after: the tune tool's meander brings the
    /// net to its target length.
    case goalReached
}

/// Whether the canvas plays haptics: on by default.
enum HorizontalHapticDefaults {
    static let enabledKey = "Horizontal.haptics.enabled"
    static let enabledByDefault = true

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? enabledByDefault
    }
}

/// When the cursor's snapping earns a tap: each time it lands on a target
/// while a tool, a move or a placement is under way, as a drag in Keynote
/// taps at each guide it meets. Moving the pointer about with no tool takes
/// no tap at every pin passed over; nor does a tool started with the cursor
/// already on a target, or sliding along a track.
///
/// Two limits keep a sweep from buzzing: no tap comes sooner than
/// `minimumInterval` after the last, so a sweep across a row of close pins
/// taps at a steady pace rather than at every pin; and the target tapped
/// last takes no tap again for `repeatInterval`, so a pointer resting at
/// the edge of the snap radius, where the snap flickers on and off, taps
/// once.
struct HorizontalSnapFeedback {
    static let minimumInterval: TimeInterval = 0.07
    static let repeatInterval: TimeInterval = 0.5

    /// The target the cursor is on, whether or not it took a tap.
    private(set) var current: HorizontalSnapTarget?
    private var lastTap: (target: HorizontalSnapTarget, time: TimeInterval)?

    /// The cursor is on `target` now (nil: on none, or gone from the
    /// canvas), at `time` in seconds; `interacting` says a tool, a move or a
    /// placement is under way. True when that is a landing to tap for.
    mutating func cursorSnapped(
        to target: HorizontalSnapTarget?,
        at time: TimeInterval,
        interacting: Bool
    ) -> Bool {
        defer { current = target }
        guard interacting, let target, target != current else {
            return false
        }
        if let lastTap {
            let elapsed = time - lastTap.time
            if elapsed < Self.minimumInterval {
                return false
            }
            if lastTap.target == target, elapsed < Self.repeatInterval {
                return false
            }
        }
        lastTap = (target, time)
        return true
    }
}
