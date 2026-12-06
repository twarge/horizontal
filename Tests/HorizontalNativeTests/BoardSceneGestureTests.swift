import simd
import Foundation
import Testing
@testable import HorizontalNative

/// Which gesture moves the 3D view's camera which way, as the sibling app
/// Dimensional has it: two fingers on a trackpad turn the view and pan it
/// with Shift held, a pinch and a mouse wheel zoom about the pointer, and a
/// turn stops short of going over the top.
@MainActor
@Suite struct BoardSceneGestureTests {
    private func lookingAlongTheBoard() -> BoardSceneOrbitCamera {
        BoardSceneOrbitCamera(matrix: BoardSceneCameraMath.lookAt(position: SIMD3(0, 0, 100), target: .zero, up: SIMD3(0, 1, 0)), target: .zero)
    }

    @Test func testATwoFingerScrollOrbitsAtHalfADragsRate() {
        #expect(
            BoardSceneGestures.scroll(dx: 12, dy: -8, precise: true, modifiers: [])
            == .orbit(dx: 6, dy: -4)
        )
        #expect(BoardSceneGestures.scroll(dx: 12, dy: -8, precise: true, modifiers: .command) == .orbit(dx: 6, dy: -4))
    }

    @Test func testATwoFingerScrollWithShiftHeldPansByTheWholeScroll() {
        #expect(
            BoardSceneGestures.scroll(dx: 12, dy: -8, precise: true, modifiers: .shift)
            == .pan(dx: 12, dy: -8)
        )
    }

    @Test func testATwoFingerScrollWithOptionHeldZoomsLikeAWheel() {
        #expect(BoardSceneGestures.scroll(dx: 3, dy: 20, precise: true, modifiers: .option) == .zoom(0.2))
        #expect(BoardSceneGestures.scroll(dx: 3, dy: 20, precise: true, modifiers: [.option, .shift]) == .zoom(0.2))
    }

    @Test func testAMouseWheelZoomsWhateverIsHeld() {
        #expect(BoardSceneGestures.scroll(dx: 0, dy: 10, precise: false, modifiers: []) == .zoom(0.1))
        #expect(BoardSceneGestures.scroll(dx: 0, dy: -10, precise: false, modifiers: .shift) == .zoom(-0.1))
    }

    @Test func testAScrollOrAPinchThatMovedNothingAsksNothing() {
        #expect(BoardSceneGestures.scroll(dx: 0, dy: 0, precise: true, modifiers: []) == nil)
        #expect(BoardSceneGestures.scroll(dx: 0, dy: 0, precise: true, modifiers: .shift) == nil)
        #expect(BoardSceneGestures.scroll(dx: 5, dy: 0, precise: false, modifiers: []) == nil, "a wheel zooms by its own axis only")
        #expect(BoardSceneGestures.pinch(magnification: 0) == nil)
        #expect(BoardSceneGestures.pinch(magnification: 0.25) == .zoom(0.25))
    }

    @Test func testARightDragOrbitsAndPansWithShiftAndTheMiddleButtonAlwaysPans() {
        #expect(BoardSceneGestures.drag(button: .secondary, modifiers: []) == .orbit)
        #expect(BoardSceneGestures.drag(button: .secondary, modifiers: .shift) == .pan)
        #expect(BoardSceneGestures.drag(button: .secondary, modifiers: .option) == .pan)
        #expect(BoardSceneGestures.drag(button: .middle, modifiers: []) == .pan)
        #expect(BoardSceneGestures.drag(button: .middle, modifiers: .command) == .pan)
    }

    @Test func testTheCameraDoesWhatAMoveAsks() {
        let size = CGSize(width: 400, height: 300)
        let middle = CGPoint(x: 200, y: 150)
        let rig = BoardSceneCameraRig()
        rig.apply(HorizontalSceneCameraState(matrix: lookingAlongTheBoard().matrix))
        rig.apply(.orbit(dx: 40, dy: 0), at: middle, in: size)
        #expect(rig.orbit.position.x < 0, "turned: the board follows the hand right")
        expectEqual(rig.orbit.distance, 100, accuracy: 1e-2)
        expectEqual(simd_length(rig.orbit.target), 0, accuracy: 1e-3)

        rig.apply(.pan(dx: 40, dy: 0), at: middle, in: size)
        #expect(simd_length(rig.orbit.target) > 1, "panned: what it looks at moved")
        expectEqual(rig.orbit.distance, 100, accuracy: 1e-2)

        rig.apply(.zoom(0.5), at: middle, in: size)
        expectEqual(rig.orbit.distance, 55, accuracy: 1e-2)
    }

    @Test func testZoomingKeepsWhatIsUnderThePointerUnderIt() throws {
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
            #expect(before.x > 5, "off to the right of the middle")
            rig.apply(.zoom(0.4), at: pointer, in: size)
            let after = under()
            expectEqual(simd_distance(before, after), 0, accuracy: 1e-2, Comment(rawValue: scale == nil ? "perspective" : "orthographic"))
            #expect(rig.orbit.target.x > 1, "the view slid toward the pointer")

            // In the middle of the view it is the plain zoom it always was.
            let centred = BoardSceneCameraRig()
            centred.apply(HorizontalSceneCameraState(matrix: lookingAlongTheBoard().matrix))
            centred.apply(.zoom(0.4), at: CGPoint(x: 200, y: 150), in: size)
            expectEqual(simd_length(centred.orbit.target), 0, accuracy: 1e-4)
        }
    }

    @Test func testATurnStopsShortOfGoingOverTheTop() {
        var camera = lookingAlongTheBoard()
        // Far more than a quarter turn's worth of drag down, then up.
        for _ in 0..<40 {
            camera.orbit(dx: 0, dy: 20)
        }
        #expect(camera.position.y > 99.9, "all but straight above")
        #expect(BoardSceneCameraMath.up(of: camera.matrix).y > 0, "and not rolled over")
        expectEqual(camera.distance, 100, accuracy: 1e-2)
        for _ in 0..<80 {
            camera.orbit(dx: 0, dy: -20)
        }
        #expect(camera.position.y < -99.9, "all but straight below")
        #expect(BoardSceneCameraMath.up(of: camera.matrix).y > 0)
        // Turning across is free all the way round.
        camera = lookingAlongTheBoard()
        for _ in 0..<36 {
            camera.orbit(dx: 20, dy: 0)
        }
        expectEqual(simd_distance(camera.position, SIMD3(0, 0, 100)), 0, accuracy: 0.1, "once round")
    }

    @Test func testATopViewTurnsAndTipsFromThePoleItStartsAt() {
        let top = BoardSceneCameraMath.lookAt(position: SIMD3(0, 100, 0), target: .zero, up: SIMD3(0, 0, -1))
        var camera = BoardSceneOrbitCamera(matrix: top, target: .zero)
        camera.orbit(dx: 0, dy: 30)
        expectEqual(simd_distance(camera.position, SIMD3(0, 100, 0)), 0, accuracy: 1e-3, "no further over")
        camera.orbit(dx: 0, dy: -30)
        #expect(camera.position.y < 99, "tipped toward the viewer")
        #expect(camera.position.z > 1)
        #expect(BoardSceneCameraMath.up(of: camera.matrix).y > 0)
    }
}
