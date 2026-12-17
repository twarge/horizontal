import Foundation
import simd
import Testing
@testable import HorizontalNative

/// The 3D view's orbit turns as Dimensional's does: a trackball about the
/// screen's own axes that goes over the top and under the bottom, and a
/// slow drag stops on a view square to the board.
@Suite struct BoardSceneTrackballOrbitTests {
    private func front() -> BoardSceneOrbitCamera {
        BoardSceneOrbitCamera(
            matrix: BoardSceneCameraMath.lookAt(position: SIMD3(0, 0, 100), target: .zero, up: SIMD3(0, 1, 0)),
            target: .zero
        )
    }

    /// Points of drag that turn the view by `degrees`.
    private func points(_ degrees: Float) -> Float {
        degrees * .pi / 180 / BoardSceneOrbitCamera.orbitRate
    }

    @Test func testADragDownGoesOverTheTopAndOnRoundTheBack() {
        var camera = front()
        // A quarter turn, in steps: straight down at the board's top.
        for _ in 0..<45 {
            camera.orbit(dx: 0, dy: points(2))
        }
        expectEqual(camera.position.y, 100, accuracy: 1e-2, "straight above")
        // Another quarter turn: over the top and looking from behind,
        // upside down, where the old orbit stopped at the pole.
        for _ in 0..<45 {
            camera.orbit(dx: 0, dy: points(2))
        }
        expectEqual(camera.position.z, -100, accuracy: 1e-2, "round the back")
        #expect(BoardSceneCameraMath.up(of: camera.matrix).y < -0.999, "upside down")
        expectEqual(camera.distance, 100, accuracy: 1e-2)
        #expect(simd_length(camera.target) < 1e-3)
        // And all the way round, back where it began.
        for _ in 0..<90 {
            camera.orbit(dx: 0, dy: points(2))
        }
        #expect(simd_distance(camera.position, SIMD3(0, 0, 100)) < 0.1)
        #expect(BoardSceneCameraMath.up(of: camera.matrix).y > 0.999)
    }

    @Test func testADragAcrossALookDownTurnsAboutTheScreensUpRatherThanSpinning() {
        var camera = BoardSceneOrbitCamera(
            matrix: BoardSceneCameraMath.lookAt(position: SIMD3(0, 100, 0), target: .zero, up: SIMD3(0, 0, -1)),
            target: .zero
        )
        camera.orbit(dx: points(30), dy: 0)
        // A turntable would spin the board in place under a camera still
        // straight above; a trackball tips it to the side.
        #expect(camera.position.y < 90, "off the pole")
        #expect(camera.position.x < -40, "the board followed the hand right")
        expectEqual(camera.distance, 100, accuracy: 1e-2)
    }

    @Test func testTheCameraStaysSquareOverALongDrag() {
        var camera = front()
        for step in 0..<5_000 {
            camera.orbit(dx: Float(step % 7) - 3, dy: Float(step % 5) - 2)
        }
        let right = BoardSceneCameraMath.right(of: camera.matrix)
        let up = BoardSceneCameraMath.up(of: camera.matrix)
        let forward = BoardSceneCameraMath.forward(of: camera.matrix)
        expectEqual(simd_dot(right, up), 0, accuracy: 1e-4)
        expectEqual(simd_dot(up, forward), 0, accuracy: 1e-4)
        expectEqual(camera.distance, 100, accuracy: 1e-2)
        #expect(simd_distance(simd_normalize(camera.target - camera.position), forward) < 1e-3, "still looking at it")
    }

    @Test func testTheNearestSquareViewLooksAlongAnAxisWithAnotherUp() {
        var camera = front()
        camera.orbit(dx: points(10), dy: points(-8))
        let square = camera.squared
        let back = -BoardSceneCameraMath.forward(of: square.matrix)
        #expect(simd_distance(back, SIMD3(0, 0, 1)) < 1e-4)
        #expect(simd_distance(BoardSceneCameraMath.up(of: square.matrix), SIMD3(0, 1, 0)) < 1e-4)
        expectEqual(square.distance, camera.distance, accuracy: 1e-3)
        expectEqual(front().angle(to: square), 0, accuracy: 1e-3)
    }

    @Test func testASlowDragStopsOnASquareViewHoldsItAndGoesOn() {
        // Set out well clear of Front, then come back to it slowly.
        var camera = front()
        camera.orbit(dx: points(10), dy: 0)
        var drag = BoardSceneOrbitDrag()
        var time = 0.0
        let step = -points(0.5)
        var caught = false
        for _ in 0..<19 {
            time += 0.05
            camera = drag.turn(camera, dx: step, dy: 0, catchingAt: time)
            caught = caught || drag.hasCaught
            if drag.isHeld {
                break
            }
        }
        #expect(caught, "caught on the way in")
        expectEqual(camera.angle(to: front()), 0, accuracy: 1e-4, "and stopped square on Front")
        // A little further, and it holds.
        time += 0.05
        camera = drag.turn(camera, dx: step * 2, dy: 0, catchingAt: time)
        expectEqual(camera.angle(to: front()), 0, accuracy: 1e-4, "held")
        // Further still, and it lets go, going on from where it stopped by
        // the step alone rather than jumping to where the hand is.
        for _ in 0..<30 where drag.isHeld {
            time += 0.05
            camera = drag.turn(camera, dx: step, dy: 0, catchingAt: time)
        }
        #expect(!drag.isHeld, "let go")
        expectEqual(camera.angle(to: front()), 0.5 * .pi / 180, accuracy: 1e-3, "with no jump")
        // And it does not catch on Front again on its way out.
        for _ in 0..<10 {
            time += 0.05
            camera = drag.turn(camera, dx: step, dy: 0, catchingAt: time)
            #expect(!drag.isHeld)
        }
        expectEqual(camera.angle(to: front()), 5.5 * .pi / 180, accuracy: 1e-3)
    }

    @Test func testAFastDragOrOneWithNoTimeSweepsPast() {
        for timed in [true, false] {
            var camera = front()
            camera.orbit(dx: points(10), dy: 0)
            var drag = BoardSceneOrbitDrag()
            var time = 0.0
            for _ in 0..<10 {
                // Two degrees a hundredth of a second: swinging, not lining up.
                time += 0.01
                camera = drag.turn(camera, dx: -points(2), dy: 0, catchingAt: timed ? time : nil)
                #expect(!drag.hasCaught)
            }
            expectEqual(camera.angle(to: front()), 10 * .pi / 180, accuracy: 1e-3, "through Front and as far out the other side")
        }
    }

    @Test func testADragSetOutFromASquareViewLeavesIt() {
        var camera = front()
        var drag = BoardSceneOrbitDrag()
        var time = 0.0
        for _ in 0..<20 {
            time += 0.05
            camera = drag.turn(camera, dx: points(0.5), dy: 0, catchingAt: time)
            #expect(!drag.isHeld)
        }
        expectEqual(camera.angle(to: front()), 10 * .pi / 180, accuracy: 1e-3)
    }

    @MainActor
    @Test func testTheRigsOrbitEndsWithTheHandAndSaysWhetherItRested() {
        let rig = BoardSceneCameraRig()
        var start = front()
        start.orbit(dx: points(3), dy: 0)
        rig.apply(HorizontalSceneCameraState(matrix: start.matrix))
        var time = 0.0
        var caught = false
        for _ in 0..<4 {
            time += 0.05
            caught = rig.orbit(dx: -points(0.5), dy: 0, catchingAt: time) || caught
        }
        #expect(caught)
        #expect(rig.endOrbit(), "it rested on Front as the hand lifted")
        #expect(!rig.endOrbit(), "and then there was no orbit")
    }
}
