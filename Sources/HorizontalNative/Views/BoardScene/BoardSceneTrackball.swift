import Foundation
import simd

// The 3D view's orbit, as Dimensional's canvas turns: a trackball, so the
// board follows the hand about the screen's own axes, over the top and
// under the bottom with nothing to stop it, and a drag that comes up slowly
// to a view square to the board stops there.

extension BoardSceneOrbitCamera {
    /// Turns the camera about its target as a trackball does: `dx` and `dy`
    /// are points dragged, y down, and the board follows the hand.
    ///
    /// A drag right turns the board about the screen's up, a drag down about
    /// the screen's right, and a drag on the slant about the axis square
    /// across it. It is the same whichever way the view is turned, tipped,
    /// rolled or upside down, and nothing stops it: up and down go on over
    /// the top and under the bottom, and left and right go on round whatever
    /// is at the top of the screen, even looking straight down, where a
    /// turntable would only spin the board in place. Nothing keeps the
    /// scene's up upright either, so a drag round in a circle leaves the
    /// horizon tilted; the presets and the square views a slow drag stops
    /// on (`BoardSceneOrbitDrag`) put it straight.
    mutating func orbit(dx: Float, dy: Float) {
        let angle = hypot(dx, dy) * Self.orbitRate
        guard angle > 0, angle.isFinite else {
            return
        }
        let right = BoardSceneCameraMath.right(of: matrix)
        let up = BoardSceneCameraMath.up(of: matrix)
        // Turning the board by the right-hand rule about this axis takes its
        // near side the way the hand went; the camera goes round the other way.
        let axis = simd_normalize(up * dx + right * dy)
        turn(by: simd_quatf(angle: -angle, axis: axis))
    }

    /// The camera carried round its target by `rotation`.
    mutating func turn(by rotation: simd_quatf) {
        let offset = rotation.act(position - target)
        let up = rotation.act(BoardSceneCameraMath.up(of: matrix))
        // Rebuilt rather than multiplied, so that a long drag's thousands of
        // small turns leave the camera's axes square to each other.
        matrix = BoardSceneCameraMath.lookAt(position: target + offset, target: target, up: up)
    }

    /// Which way the camera faces, as one turn: where it takes the screen's
    /// right, up and out of the screen.
    var orientation: simd_quatf {
        let right = BoardSceneCameraMath.right(of: matrix)
        let up = BoardSceneCameraMath.up(of: matrix)
        let back = -BoardSceneCameraMath.forward(of: matrix)
        return simd_normalize(simd_quatf(simd_float3x3(columns: (right, up, back))))
    }

    /// How far the camera has to turn to face as `other` does, in radians.
    func angle(to other: BoardSceneOrbitCamera) -> Float {
        let turn = orientation.inverse * other.orientation
        return 2 * atan2(simd_length(turn.imag), abs(turn.real))
    }

    /// This camera facing as `other` does, from its own distance about its
    /// own target.
    func facing(as other: BoardSceneOrbitCamera) -> BoardSceneOrbitCamera {
        var faced = self
        let back = -BoardSceneCameraMath.forward(of: other.matrix)
        faced.matrix = BoardSceneCameraMath.lookAt(
            position: target + back * max(distance, 1e-3),
            target: target,
            up: BoardSceneCameraMath.up(of: other.matrix)
        )
        return faced
    }

    /// The view square to the scene that this one is nearest: looking along
    /// one of its axes, with another of them up the screen. Top, Bottom and
    /// the four sides are six of the twenty-four; the others are those
    /// rolled by quarter turns.
    var squared: BoardSceneOrbitCamera {
        func axis(nearest way: SIMD3<Float>) -> SIMD3<Float> {
            let size = abs(way)
            let index = size.x >= size.y && size.x >= size.z ? 0 : size.y >= size.z ? 1 : 2
            var axis = SIMD3<Float>.zero
            axis[index] = way[index] < 0 ? -1 : 1
            return axis
        }
        let back = -BoardSceneCameraMath.forward(of: matrix)
        let up = BoardSceneCameraMath.up(of: matrix)
        let along = axis(nearest: back)
        // Up is one of the two axes left.
        let square = axis(nearest: up - along * simd_dot(up, along))
        var squared = self
        squared.matrix = BoardSceneCameraMath.lookAt(
            position: target + along * max(distance, 1e-3), target: target, up: square
        )
        return squared
    }
}

/// An orbit under way, from the first step of the drag to the last.
///
/// A drag that catches stops on a view square to the scene when it comes
/// up to one slowly, as a hand lining the view up does and one swinging it
/// round does not. The view then stays there while the hand goes a little
/// further, and goes on from there, so nothing jumps: an orbit only ever
/// says how much further to turn. A square view the drag set out from, or
/// has just been let go by, does not catch it again until the view has been
/// clear of it, or no drag could leave one.
struct BoardSceneOrbitDrag {
    /// When the last step came, and how fast the drag turns, in radians a
    /// second, evened out over its last few steps.
    private var lastTime: Double?
    private var speed: Float?
    private var hasBegun = false
    /// The square view that has it, and where the hand alone would have
    /// the view by now.
    private var held: (square: BoardSceneOrbitCamera, free: BoardSceneOrbitCamera)?
    /// A square view that does not catch it until it has been clear of it.
    private var shunned: BoardSceneOrbitCamera?
    /// Whether the last step was caught by a square view it was not on:
    /// what the hand is told of.
    private(set) var hasCaught = false
    /// Whether a square view has hold of it.
    var isHeld: Bool { held != nil }

    /// How near a square view the view comes before it is caught, how far
    /// the hand goes on before it is let go, and how fast a turn is too
    /// fast to be lining anything up: Dimensional's, its 60 points a second
    /// at a hundredth of a radian a point.
    static let catchAngle: Float = 2.5 * .pi / 180
    static let holdAngle: Float = 4 * .pi / 180
    static let catchSpeed: Float = 0.6

    /// `camera` turned by a step of `dx` and `dy` points, y down. Given the
    /// time of the step, in seconds on any clock that only goes forward, it
    /// catches on square views; given none, it turns as the hand does and
    /// nothing more, as the coasting after two fingers lift does.
    mutating func turn(
        _ camera: BoardSceneOrbitCamera, dx: Float, dy: Float, catchingAt time: Double?
    ) -> BoardSceneOrbitCamera {
        hasCaught = false
        func turned(_ camera: BoardSceneOrbitCamera) -> BoardSceneOrbitCamera {
            var camera = camera
            camera.orbit(dx: dx, dy: dy)
            return camera
        }
        guard let time else {
            held = nil
            shunned = nil
            lastTime = nil
            speed = nil
            return turned(camera)
        }
        let pace = hypot(dx, dy) * BoardSceneOrbitCamera.orbitRate
        if let before = lastTime, pace > 0 {
            let now = pace / Float(max(time - before, 1.0 / 240))
            speed = speed.map { $0 * 0.6 + now * 0.4 } ?? now
        }
        if pace > 0 || lastTime == nil {
            lastTime = time
        }
        if !hasBegun {
            hasBegun = true
            let square = camera.squared
            if camera.angle(to: square) <= Self.catchAngle {
                shunned = square
            }
        }
        if let (square, free) = held {
            // The hand's own view goes on from where it was; the camera,
            // which may have been zoomed meanwhile, keeps its distance.
            let gone = turned(free)
            if gone.angle(to: square) <= Self.holdAngle {
                held = (square, gone)
                return camera.facing(as: square)
            }
            held = nil
            shunned = square
            return turned(camera.facing(as: square))
        }
        let next = turned(camera)
        if let away = shunned, next.angle(to: away) > Self.holdAngle {
            shunned = nil
        }
        let square = next.squared
        guard pace > 0, let speed, speed <= Self.catchSpeed, next.angle(to: square) <= Self.catchAngle,
              shunned.map({ square.angle(to: $0) > Self.catchAngle }) ?? true else {
            return next
        }
        held = (square, next)
        hasCaught = true
        return square
    }
}
