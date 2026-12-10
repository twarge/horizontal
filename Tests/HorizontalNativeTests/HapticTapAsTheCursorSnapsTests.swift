import CoreGraphics
import Foundation
import Testing
@testable import HorizontalNative

/// A tap under the user's finger each time the cursor lands on a pin, pad,
/// junction or track while a tool, a move or a placement is under way: none
/// for a pointer moved about with no tool, none for sliding along a track,
/// none faster than a steady pace, and none at all with Haptic Feedback off.
@MainActor
@Suite struct HapticTapAsTheCursorSnapsTests {
    private func point(_ x: Double, _ y: Double) -> HorizontalSnapTarget {
        .point(HorizontalPoint(x: x, y: y))
    }

    /// Seconds well past both limits, so a test of one rule isn't held up by
    /// the other.
    private let apart = HorizontalSnapFeedback.repeatInterval + 0.1

    /// Holds the feedback so `#expect` can ask it: the macro can't call a
    /// mutating method on a variable.
    private final class Cursor {
        var feedback = HorizontalSnapFeedback()

        func on(_ target: HorizontalSnapTarget?, at time: TimeInterval, interacting: Bool = true) -> Bool {
            feedback.cursorSnapped(to: target, at: time, interacting: interacting)
        }
    }

    @Test func testLandingOnATargetDuringAToolTaps() {
        let cursor = Cursor()
        #expect(!cursor.on(nil, at: 0), "on the grid")
        #expect(cursor.on(point(1, 1), at: apart))
        #expect(!cursor.on(point(1, 1), at: 2 * apart), "still there")
        #expect(cursor.on(point(2, 2), at: 3 * apart), "straight on to the next")
        #expect(!cursor.on(nil, at: 4 * apart), "leaving taps nothing")
        #expect(cursor.on(point(2, 2), at: 5 * apart), "back on it")
    }

    @Test func testMovingAboutWithNoToolTakesNoTap() {
        let cursor = Cursor()
        #expect(!cursor.on(point(1, 1), at: 0, interacting: false))
        #expect(!cursor.on(point(2, 2), at: apart, interacting: false))
        // A tool started with the cursor on a pin (a route begun on a pad)
        // has landed nowhere new.
        #expect(!cursor.on(point(2, 2), at: 2 * apart))
        #expect(cursor.on(point(3, 3), at: 3 * apart))
    }

    @Test func testSlidingAlongATrackTapsOnce() throws {
        let track = HorizontalSnapTrack(
            from: HorizontalPoint(x: 0, y: 1_000_000),
            to: HorizontalPoint(x: 10_000_000, y: 1_000_000),
            halfWidth: 100_000)
        let index = HorizontalTrackSnapIndex(tracks: [track])
        let first = try #require(index.snapOnTrack(
            pointer: HorizontalPoint(x: 3_000_000, y: 1_050_000), gridPoint: nil, reach: 20_000, gridReach: 0))
        let second = try #require(index.snapOnTrack(
            pointer: HorizontalPoint(x: 4_000_000, y: 1_050_000), gridPoint: nil, reach: 20_000, gridReach: 0))
        #expect(first.point != second.point, "the point slides with the pointer")
        #expect(first.track == track && second.track == track)
        #expect(index.snap(pointer: HorizontalPoint(x: 3_000_000, y: 1_050_000), gridPoint: nil, reach: 20_000, gridReach: 0)
            == first.point, "the plain snap is the same point")

        let cursor = Cursor()
        #expect(cursor.on(.track(first.track), at: 0))
        #expect(!cursor.on(.track(second.track), at: apart))
    }

    @Test func testASweepAcrossClosePinsTapsAtASteadyPace() {
        let cursor = Cursor()
        // A new pin every 30 ms.
        let times = (0..<10).map { Double($0) * 0.03 }
        let tapped = times.enumerated().filter { index, time in
            cursor.on(point(Double(index), 0), at: time)
        }.map(\.element)
        #expect(tapped.count < times.count && tapped.count > 1)
        for (earlier, later) in zip(tapped, tapped.dropFirst()) {
            #expect(later - earlier >= HorizontalSnapFeedback.minimumInterval)
        }
    }

    @Test func testAPointerAtTheEdgeOfTheSnapTapsOnce() {
        let cursor = Cursor()
        #expect(cursor.on(point(1, 1), at: 0))
        // The snap flickers off and on as the pointer trembles at its edge.
        #expect(!cursor.on(nil, at: 0.1))
        #expect(!cursor.on(point(1, 1), at: 0.2))
        #expect(!cursor.on(nil, at: 0.3))
        #expect(!cursor.on(point(1, 1), at: 0.4))
        #expect(!cursor.on(nil, at: 0.5))
        #expect(cursor.on(point(1, 1), at: 0.4 + apart), "a deliberate return")
    }

    // MARK: - Playing them

    private final class Played {
        var events: [(HorizontalHapticEvent, CGPoint?)] = []
    }

    private func haptics(_ defaults: UserDefaults, played: Played, time: @escaping () -> TimeInterval) -> HorizontalCanvasHaptics {
        HorizontalCanvasHaptics(defaults: defaults, clock: time, performer: { event, location in
            played.events.append((event, location))
        })
    }

    private func scratchDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "HapticTapAsTheCursorSnapsTests.\(UUID().uuidString)"))
    }

    @Test func testTheTapPlaysWhereTheCursorIs() throws {
        let played = Played()
        var now = 0.0
        let canvas = haptics(try scratchDefaults(), played: played, time: { now })
        canvas.cursorSnapped(to: nil, at: CGPoint(x: 10, y: 10), interacting: true)
        now += apart
        canvas.cursorSnapped(to: point(1, 1), at: CGPoint(x: 40, y: 50), interacting: true)
        now += apart
        canvas.cursorSnapped(to: point(1, 1), at: CGPoint(x: 41, y: 50), interacting: true)
        canvas.play(.goalReached, at: CGPoint(x: 60, y: 70))
        #expect(played.events.map(\.0) == [.snap, .goalReached])
        #expect(played.events.map(\.1) == [CGPoint(x: 40, y: 50), CGPoint(x: 60, y: 70)])
    }

    @Test func testHapticFeedbackOffPlaysNothing() throws {
        let defaults = try scratchDefaults()
        #expect(HorizontalHapticDefaults.isEnabled(defaults: defaults), "on until turned off")
        defaults.set(false, forKey: HorizontalHapticDefaults.enabledKey)

        let played = Played()
        var now = 0.0
        let canvas = haptics(defaults, played: played, time: { now })
        canvas.cursorSnapped(to: point(1, 1), at: .zero, interacting: true)
        now += apart
        canvas.cursorSnapped(to: point(2, 2), at: .zero, interacting: true)
        canvas.play(.goalReached, at: nil)
        #expect(played.events.isEmpty)

        defaults.set(true, forKey: HorizontalHapticDefaults.enabledKey)
        now += apart
        canvas.cursorSnapped(to: point(3, 3), at: .zero, interacting: true)
        #expect(played.events.map(\.0) == [.snap])
    }

    @Test func testTheSettingTravelsWithTheOthers() {
        #expect(SettingsSync.syncedKeys.contains(HorizontalHapticDefaults.enabledKey))
    }
}
