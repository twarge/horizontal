import simd
import XCTest
@testable import HorizontalNative

/// Which gesture moves the 3D view's camera which way, as the sibling app
/// Dimensional has it: two fingers on a trackpad turn the view and pan it
/// with Shift held, a pinch and a mouse wheel zoom about the pointer, and a
/// turn stops short of going over the top.
@MainActor
final class BoardSceneGestureTests: XCTestCase {
    private func lookingAlongTheBoard() -> BoardSceneOrbitCamera {
        BoardSceneOrbitCamera(matrix: BoardSceneCameraMath.lookAt(position: SIMD3(0, 0, 100), target: .zero, up: SIMD3(0, 1, 0)), target: .zero)
    }

    func testATwoFingerScrollOrbitsAtHalfADragsRate() {
        XCTAssertEqual(
            BoardSceneGestures.scroll(dx: 12, dy: -8, precise: true, modifiers: []),
            .orbit(dx: 6, dy: -4)
        )
        XCTAssertEqual(BoardSceneGestures.scroll(dx: 12, dy: -8, precise: true, modifiers: .command), .orbit(dx: 6, dy: -4))
    }

    func testATwoFingerScrollWithShiftHeldPansByTheWholeScroll() {
        XCTAssertEqual(
            BoardSceneGestures.scroll(dx: 12, dy: -8, precise: true, modifiers: .shift),
            .pan(dx: 12, dy: -8)
        )
    }

    func testATwoFingerScrollWithOptionHeldZoomsLikeAWheel() {
        XCTAssertEqual(BoardSceneGestures.scroll(dx: 3, dy: 20, precise: true, modifiers: .option), .zoom(0.2))
        XCTAssertEqual(BoardSceneGestures.scroll(dx: 3, dy: 20, precise: true, modifiers: [.option, .shift]), .zoom(0.2))
    }

    func testAMouseWheelZoomsWhateverIsHeld() {
        XCTAssertEqual(BoardSceneGestures.scroll(dx: 0, dy: 10, precise: false, modifiers: []), .zoom(0.1))
        XCTAssertEqual(BoardSceneGestures.scroll(dx: 0, dy: -10, precise: false, modifiers: .shift), .zoom(-0.1))
    }

    func testAScrollOrAPinchThatMovedNothingAsksNothing() {
        XCTAssertNil(BoardSceneGestures.scroll(dx: 0, dy: 0, precise: true, modifiers: []))
        XCTAssertNil(BoardSceneGestures.scroll(dx: 0, dy: 0, precise: true, modifiers: .shift))
        XCTAssertNil(BoardSceneGestures.scroll(dx: 5, dy: 0, precise: false, modifiers: []), "a wheel zooms by its own axis only")
        XCTAssertNil(BoardSceneGestures.pinch(magnification: 0))
        XCTAssertEqual(BoardSceneGestures.pinch(magnification: 0.25), .zoom(0.25))
    }

    func testARightDragOrbitsAndPansWithShiftAndTheMiddleButtonAlwaysPans() {
        XCTAssertEqual(BoardSceneGestures.drag(button: .secondary, modifiers: []), .orbit)
        XCTAssertEqual(BoardSceneGestures.drag(button: .secondary, modifiers: .shift), .pan)
        XCTAssertEqual(BoardSceneGestures.drag(button: .secondary, modifiers: .option), .pan)
        XCTAssertEqual(BoardSceneGestures.drag(button: .middle, modifiers: []), .pan)
        XCTAssertEqual(BoardSceneGestures.drag(button: .middle, modifiers: .command), .pan)
    }

    func testTheCameraDoesWhatAMoveAsks() {
        let size = CGSize(width: 400, height: 300)
        let middle = CGPoint(x: 200, y: 150)
        let rig = BoardSceneCameraRig()
        rig.apply(HorizontalSceneCameraState(matrix: lookingAlongTheBoard().matrix))
        rig.apply(.orbit(dx: 40, dy: 0), at: middle, in: size)
        XCTAssertLessThan(rig.orbit.position.x, 0, "turned: the board follows the hand right")
        XCTAssertEqual(rig.orbit.distance, 100, accuracy: 1e-2)
        XCTAssertEqual(simd_length(rig.orbit.target), 0, accuracy: 1e-3)

        rig.apply(.pan(dx: 40, dy: 0), at: middle, in: size)
        XCTAssertGreaterThan(simd_length(rig.orbit.target), 1, "panned: what it looks at moved")
        XCTAssertEqual(rig.orbit.distance, 100, accuracy: 1e-2)

        rig.apply(.zoom(0.5), at: middle, in: size)
        XCTAssertEqual(rig.orbit.distance, 55, accuracy: 1e-2)
    }

    func testZoomingKeepsWhatIsUnderThePointerUnderIt() throws {
        let size = CGSize(width: 400, height: 300)
        let pointer = CGPoint(x: 320, y: 60)
        for scale in [nil, 40.0] as [Double?] {
            let rig = BoardSceneCameraRig()
            if scale != nil {
                rig.apply(.orthogonal, board: HorizontalBoard.poolEditorBoard(uuid: "zoom", name: "Zoom", url: URL(fileURLWithPath: "/tmp/zoom")))
            }
            rig.apply(HorizontalSceneCameraState(matrix: lookingAlongTheBoard().matrix, orthographicScale: scale))
            // Where the pointer's ray meets the plane through the target.
            func under() -> SIMD3<Float> {
                let ray = rig.ray(through: pointer, in: size)
                return ray.origin + ray.direction * (-ray.origin.z / ray.direction.z)
            }
            let before = under()
            XCTAssertGreaterThan(before.x, 5, "off to the right of the middle")
            rig.apply(.zoom(0.4), at: pointer, in: size)
            let after = under()
            XCTAssertEqual(simd_distance(before, after), 0, accuracy: 1e-2, scale == nil ? "perspective" : "orthographic")
            XCTAssertGreaterThan(rig.orbit.target.x, 1, "the view slid toward the pointer")

            // In the middle of the view it is the plain zoom it always was.
            let centred = BoardSceneCameraRig()
            centred.apply(HorizontalSceneCameraState(matrix: lookingAlongTheBoard().matrix))
            centred.apply(.zoom(0.4), at: CGPoint(x: 200, y: 150), in: size)
            XCTAssertEqual(simd_length(centred.orbit.target), 0, accuracy: 1e-4)
        }
    }

    func testATurnStopsShortOfGoingOverTheTop() {
        var camera = lookingAlongTheBoard()
        // Far more than a quarter turn's worth of drag down, then up.
        for _ in 0..<40 {
            camera.orbit(dx: 0, dy: 20)
        }
        XCTAssertGreaterThan(camera.position.y, 99.9, "all but straight above")
        XCTAssertGreaterThan(BoardSceneCameraMath.up(of: camera.matrix).y, 0, "and not rolled over")
        XCTAssertEqual(camera.distance, 100, accuracy: 1e-2)
        for _ in 0..<80 {
            camera.orbit(dx: 0, dy: -20)
        }
        XCTAssertLessThan(camera.position.y, -99.9, "all but straight below")
        XCTAssertGreaterThan(BoardSceneCameraMath.up(of: camera.matrix).y, 0)
        // Turning across is free all the way round.
        camera = lookingAlongTheBoard()
        for _ in 0..<36 {
            camera.orbit(dx: 20, dy: 0)
        }
        XCTAssertEqual(simd_distance(camera.position, SIMD3(0, 0, 100)), 0, accuracy: 0.1, "once round")
    }

    func testATopViewTurnsAndTipsFromThePoleItStartsAt() {
        let top = BoardSceneCameraMath.lookAt(position: SIMD3(0, 100, 0), target: .zero, up: SIMD3(0, 0, -1))
        var camera = BoardSceneOrbitCamera(matrix: top, target: .zero)
        camera.orbit(dx: 0, dy: 30)
        XCTAssertEqual(simd_distance(camera.position, SIMD3(0, 100, 0)), 0, accuracy: 1e-3, "no further over")
        camera.orbit(dx: 0, dy: -30)
        XCTAssertLessThan(camera.position.y, 99, "tipped toward the viewer")
        XCTAssertGreaterThan(camera.position.z, 1)
        XCTAssertGreaterThan(BoardSceneCameraMath.up(of: camera.matrix).y, 0)
    }
}
