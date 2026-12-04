import CoreGraphics

/// A drag that pans a canvas with a mouse: the left button with Shift held
/// when it went down, or the middle button. The view follows the pointer once
/// it has moved far enough not to be a click, and what it moved before then
/// is made up in the first step, so the point under the pointer stays there.
/// Locations are the canvas's, y down.
struct HorizontalCanvasPanDrag: Equatable {
    /// How far (points, either axis) the pointer moves before the drag pans:
    /// what the canvas takes a click's wobble to stay within.
    static let activationThreshold: CGFloat = 4

    let start: CGPoint
    private var last: CGPoint
    /// The drag has panned; one that hasn't is, on release, a click.
    private(set) var hasPanned = false

    init(start: CGPoint) {
        self.start = start
        last = start
    }

    /// The pointer moved to `location`: how far to pan the view, or nil while
    /// the drag is still within a click's reach of where it began.
    mutating func move(to location: CGPoint) -> CGSize? {
        if !hasPanned {
            guard abs(location.x - start.x) > Self.activationThreshold
                || abs(location.y - start.y) > Self.activationThreshold else {
                return nil
            }
            hasPanned = true
        }
        let delta = CGSize(width: location.x - last.x, height: location.y - last.y)
        last = location
        return delta == .zero ? nil : delta
    }
}
