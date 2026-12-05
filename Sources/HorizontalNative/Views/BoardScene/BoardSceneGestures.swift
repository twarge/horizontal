import CoreGraphics
import Foundation

/// What a gesture asks of the 3D view's camera, in terms that mean the same
/// for a mouse, a trackpad and fingers. The amounts are points, y down, the
/// board following the hand; a zoom is a magnification, positive closer.
enum BoardSceneCameraMove: Equatable {
    /// Turns the camera about what it looks at.
    case orbit(dx: Float, dy: Float)
    /// Slides the camera across the view.
    case pan(dx: Float, dy: Float)
    /// Moves toward or away from what is under the pointer, which stays put.
    case zoom(Float)
}

/// The button a drag in the 3D view is made with.
enum BoardSceneDragButton {
    case primary
    case secondary
    case middle
}

/// What a drag in the 3D view does to the camera for as long as it lasts.
enum BoardSceneDrag: Equatable {
    case orbit
    case pan
}

/// Which gesture moves the 3D view's camera which way: the scheme of the
/// sibling app Dimensional, so the two answer the hand alike. The platform's
/// views turn their events into these calls and apply what comes back.
///
/// Two fingers on a trackpad turn the view, and slide it with Shift held; a
/// pinch zooms, and so does a mouse's wheel, which has no pinch. Option makes
/// the two fingers zoom, for whoever would rather not pinch. Either button's
/// drag turns the view and slides it with Shift or Option held as it begins;
/// the middle button's always slides it.
enum BoardSceneGestures {
    /// A two-finger turn is half a drag's for the same travel: two fingers
    /// cover the trackpad faster than a pointer covers the screen.
    static let scrollOrbitRate: Float = 0.5
    /// Magnification per line of a mouse wheel.
    static let wheelZoomRate: CGFloat = 0.01

    /// A scroll over the view by `dx` and `dy`, as the system reports them
    /// (so already in the user's scroll direction). `precise` tells a
    /// trackpad's two fingers from a mouse's wheel. Nil when nothing moved.
    static func scroll(dx: CGFloat, dy: CGFloat, precise: Bool, modifiers: HorizontalCanvasInputModifiers) -> BoardSceneCameraMove? {
        guard precise, !modifiers.contains(.option) else {
            return dy == 0 ? nil : .zoom(Float(dy * wheelZoomRate))
        }
        guard dx != 0 || dy != 0 else {
            return nil
        }
        if modifiers.contains(.shift) {
            return .pan(dx: Float(dx), dy: Float(dy))
        }
        return .orbit(dx: Float(dx) * scrollOrbitRate, dy: Float(dy) * scrollOrbitRate)
    }

    /// A pinch step of `magnification`, as a trackpad reports one: the
    /// change in scale since the last. Nil when it changed nothing.
    static func pinch(magnification: CGFloat) -> BoardSceneCameraMove? {
        magnification == 0 || !magnification.isFinite ? nil : .zoom(Float(magnification))
    }

    /// What a drag begun with `button` and `modifiers` held does. The left
    /// and right buttons orbit, and pan with Option, or with Shift alone as
    /// on the flat canvases (`HorizontalCanvasInputCore.dragPans`); a
    /// Shift-click that doesn't drag still extends the selection.
    static func drag(button: BoardSceneDragButton, modifiers: HorizontalCanvasInputModifiers) -> BoardSceneDrag {
        switch button {
        case .middle:
            return .pan
        case .primary, .secondary:
            let pans = modifiers.contains(.option) || HorizontalCanvasInputCore.dragPans(modifiers: modifiers.subtracting(.option))
            return pans ? .pan : .orbit
        }
    }
}

extension BoardSceneCameraRig {
    /// Moves the camera as a gesture at `point` of a view `size` big asks,
    /// the point in the view's coordinates with y down.
    func apply(_ move: BoardSceneCameraMove, at point: CGPoint, in size: CGSize) {
        switch move {
        case let .orbit(dx, dy):
            orbit(dx: dx, dy: dy)
        case let .pan(dx, dy):
            pan(dx: dx, dy: dy)
        case let .zoom(magnification):
            zoom(magnification: magnification, at: point, in: size)
        }
    }
}

#if canImport(AppKit)
import AppKit

extension HorizontalCanvasInputModifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self.init(command: flags.contains(.command), option: flags.contains(.option),
                  control: flags.contains(.control), shift: flags.contains(.shift))
    }
}
#elseif canImport(UIKit)
import UIKit

extension HorizontalCanvasInputModifiers {
    init(_ flags: UIKeyModifierFlags) {
        self.init(command: flags.contains(.command), option: flags.contains(.alternate),
                  control: flags.contains(.control), shift: flags.contains(.shift))
    }
}
#endif
