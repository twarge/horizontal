import Foundation
import CoreGraphics
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Plays a canvas's haptics: a tap as the cursor snaps onto a target while
/// a tool, a move or a placement is under way (`HorizontalSnapFeedback`
/// decides when), and a firmer one when a tool reaches its goal.
///
/// On a Mac they play on a Force Touch trackpad, the snap as an alignment
/// tap, as Keynote's guides do, and the goal as a level change; the system
/// plays nothing while no finger is on the trackpad, and nothing from a
/// mouse. On iPad and iPhone they go to a canvas feedback generator on the
/// canvas's view, at the place they happened, and the system picks what
/// plays them: on an iPad, which has no haptic engine of its own, an Apple
/// Pencil Pro. visionOS has no such generator, and plays none.
/// Settings ▸ Canvas ▸ Haptic Feedback turns them off
/// (`HorizontalHapticDefaults`).
@MainActor
final class HorizontalCanvasHaptics {
    /// Plays an event at a place in the canvas's view, in its points.
    typealias Performer = @MainActor (HorizontalHapticEvent, CGPoint?) -> Void

    private var snapFeedback = HorizontalSnapFeedback()
    private var wasInteracting = false
    private let defaults: UserDefaults
    private let clock: () -> TimeInterval
    /// What plays an event in place of the system's: a test's record.
    private let performer: Performer?

    #if !os(macOS)
    /// The canvas's view, which the generator plays for: Apple Pencil Pro
    /// takes a tap only from a generator on the view it is over.
    private weak var view: UIView?
    #endif
    #if os(iOS)
    private var generator: UICanvasFeedbackGenerator?
    #endif

    init(
        defaults: UserDefaults = .standard,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        performer: Performer? = nil
    ) {
        self.defaults = defaults
        self.clock = clock
        self.performer = performer
    }

    #if !os(macOS)
    /// The view the canvas's touches and hover land in, where a tap's
    /// location is.
    func attach(to view: UIView) {
        guard view !== self.view else {
            return
        }
        self.view = view
        #if os(iOS)
        generator = nil
        #endif
    }
    #endif

    /// The cursor moved to `location` in the canvas's view and snapped to
    /// `target` there (nil: to the grid alone, or it left the canvas, with
    /// `location` nil). `interacting` says a tool, a move or a placement is
    /// under way, the only time a snap taps.
    func cursorSnapped(to target: HorizontalSnapTarget?, at location: CGPoint?, interacting: Bool) {
        if interacting, !wasInteracting {
            prepare()
        }
        wasInteracting = interacting
        guard snapFeedback.cursorSnapped(to: target, at: clock(), interacting: interacting) else {
            return
        }
        play(.snap, at: location)
    }

    /// Plays `event` at `location` in the canvas's view, unless haptics are
    /// turned off.
    func play(_ event: HorizontalHapticEvent, at location: CGPoint?) {
        guard HorizontalHapticDefaults.isEnabled(defaults: defaults) else {
            return
        }
        if let performer {
            performer(event, location)
            return
        }
        #if os(macOS)
        let pattern: NSHapticFeedbackManager.FeedbackPattern = switch event {
        case .snap: .alignment
        case .goalReached: .levelChange
        }
        // Now rather than at the next draw: the crosshair is drawn by the
        // canvas's Metal view, and a cursor move need not put a window
        // through AppKit's display cycle at all.
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        #elseif os(iOS)
        guard let generator = canvasGenerator(), let view else {
            return
        }
        let point = location ?? CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        switch event {
        case .snap:
            generator.alignmentOccurred(at: point)
        case .goalReached:
            generator.pathCompleted(at: point)
        }
        // Ready for the next, which a drag across pins brings soon.
        generator.prepare()
        #endif
    }

    /// Readies the haptic engine as a tool starts, so its first tap isn't late.
    private func prepare() {
        #if os(iOS)
        guard performer == nil, HorizontalHapticDefaults.isEnabled(defaults: defaults) else {
            return
        }
        canvasGenerator()?.prepare()
        #endif
    }

    #if os(iOS)
    private func canvasGenerator() -> UICanvasFeedbackGenerator? {
        if let generator {
            return generator
        }
        guard let view else {
            return nil
        }
        let made = UICanvasFeedbackGenerator(view: view)
        generator = made
        return made
    }
    #endif
}
