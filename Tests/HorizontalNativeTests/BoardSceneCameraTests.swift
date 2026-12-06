import simd
import Foundation
import Testing
@testable import HorizontalNative

/// The 3D view's camera: the presets, the saved state, the gestures' orbit,
/// pan and zoom, and the ray a click casts.
@Suite struct BoardSceneCameraTests {
    private let mm = 1_000_000.0

    private func board(width: Double = 80, depth: Double = 100) -> HorizontalBoard {
        var board = HorizontalBoard.poolEditorBoard(uuid: "cam", name: "Camera", url: URL(fileURLWithPath: "/tmp/camera"))
        board.polygons.append(HorizontalPolygon(id: "outline", vertices: [
            HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: width * mm, y: 0),
            HorizontalPoint(x: width * mm, y: depth * mm), HorizontalPoint(x: 0, y: depth * mm),
        ], layer: HorizontalBoardLayers.outline))
        return board
    }

    private func assertEqual(_ a: SIMD3<Float>, _ b: SIMD3<Float>, accuracy: Float = 1e-4, _ message: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
        expectEqual(a.x, b.x, accuracy: accuracy, Comment(rawValue: message), sourceLocation: sourceLocation)
        expectEqual(a.y, b.y, accuracy: accuracy, Comment(rawValue: message), sourceLocation: sourceLocation)
        expectEqual(a.z, b.z, accuracy: accuracy, Comment(rawValue: message), sourceLocation: sourceLocation)
    }

    /// A saved state is SceneKit's SCNMatrix4, m11 to m44: the matrix's
    /// columns one after another, the translation last. States saved by the
    /// SceneKit view open where they were.
    @Test func testTheSavedTransformKeepsSceneKitsLayout() throws {
        var transform = [Float](repeating: 0, count: 16)
        transform[0] = 1; transform[5] = 1; transform[10] = 1; transform[15] = 1
        transform[12] = 3; transform[13] = 4; transform[14] = 5
        let state = HorizontalSceneCameraState(transform: transform)
        let matrix = try #require(state.matrix)
        assertEqual(BoardSceneCameraMath.position(of: matrix), SIMD3(3, 4, 5))
        #expect(HorizontalSceneCameraState(matrix: matrix).transform == transform)
    }

    @Test func testThePresetsLookAtTheBoardFromTheirSide() throws {
        let board = board()
        let top = try #require(horizonSceneCameraState(for: .top, board: board).matrix)
        assertEqual(BoardSceneCameraMath.forward(of: top), SIMD3(0, -1, 0), "top looks down")
        assertEqual(BoardSceneCameraMath.up(of: top), SIMD3(0, 0, -1), "with the board's +y up the view")
        let bottom = try #require(horizonSceneCameraState(for: .bottom, board: board).matrix)
        assertEqual(BoardSceneCameraMath.forward(of: bottom), SIMD3(0, 1, 0), "bottom looks up")
        let perspective = horizonSceneCameraState(for: .defaultPerspective, board: board)
        #expect(perspective.orthographicScale == nil)
        let matrix = try #require(perspective.matrix)
        let position = BoardSceneCameraMath.position(of: matrix)
        assertEqual(simd_normalize(-position), BoardSceneCameraMath.forward(of: matrix), "the default looks at the board's centre")
        expectEqual(simd_length(position), 240, accuracy: 0.01, "from 2.4 board sizes away")
        expectEqual(horizonSceneCameraState(for: .top, board: board).orthographicScale ?? 0, 160, accuracy: 1e-9)
    }

    @Test func testACameraWithoutATargetTurnsAboutWhereItLooksAtTheBoard() throws {
        let matrix = try #require(horizonSceneCameraState(for: .defaultPerspective, board: board()).matrix)
        assertEqual(BoardSceneCameraMath.orbitTarget(for: matrix), .zero, accuracy: 1e-3)
        // Looking along the board, at its height: the nearest point to its centre.
        let level = BoardSceneCameraMath.lookAt(position: SIMD3(0, 0, 50), target: SIMD3(10, 0, 0), up: SIMD3(0, 1, 0))
        let target = BoardSceneCameraMath.orbitTarget(for: level)
        expectEqual(target.y, 0, accuracy: 1e-4)
    }

    @Test func testOrbitingKeepsTheDistanceAndTheTarget() throws {
        let start = try #require(horizonSceneCameraState(for: .defaultPerspective, board: board()).matrix)
        var camera = BoardSceneOrbitCamera(matrix: start)
        let distance = camera.distance
        camera.orbit(dx: 120, dy: -45)
        expectEqual(camera.distance, distance, accuracy: 1e-2)
        assertEqual(camera.target, .zero, accuracy: 1e-3)
        assertEqual(simd_normalize(camera.target - camera.position), BoardSceneCameraMath.forward(of: camera.matrix), accuracy: 1e-3, "still looking at it")
        // A drag to the right turns the board to the right: the camera goes left.
        var turned = BoardSceneOrbitCamera(matrix: BoardSceneCameraMath.lookAt(position: SIMD3(0, 0, 100), target: .zero, up: SIMD3(0, 1, 0)))
        turned.orbit(dx: 20, dy: 0)
        #expect(turned.position.x < 0)
        // A drag down tips the board's far edge up: the camera goes up.
        var tipped = BoardSceneOrbitCamera(matrix: BoardSceneCameraMath.lookAt(position: SIMD3(0, 0, 100), target: .zero, up: SIMD3(0, 1, 0)))
        tipped.orbit(dx: 0, dy: 20)
        #expect(tipped.position.y > 0)
    }

    @Test func testPanningMovesTheTargetWithTheCameraAndTheBoardWithTheDrag() throws {
        var camera = BoardSceneOrbitCamera(matrix: BoardSceneCameraMath.lookAt(position: SIMD3(0, 0, 100), target: .zero, up: SIMD3(0, 1, 0)))
        camera.pan(dx: 10, dy: 10)
        #expect(camera.position.x < 0, "drag right, camera left, board right")
        #expect(camera.position.y > 0, "drag down, camera up, board down")
        assertEqual(camera.target - camera.position, SIMD3(0, 0, -100), accuracy: 1e-3, "the target moved with it")
    }

    @Test func testZoomingStopsShortOfTheTargetAndScalesOrthographicCameras() {
        var camera = BoardSceneOrbitCamera(matrix: BoardSceneCameraMath.lookAt(position: SIMD3(0, 0, 100), target: .zero, up: SIMD3(0, 1, 0)))
        camera.zoom(magnification: 0.5)
        expectEqual(camera.distance, 55, accuracy: 1e-3)
        for _ in 0..<40 {
            camera.zoom(magnification: 0.9)
        }
        #expect(camera.distance >= BoardSceneOrbitCamera.minimumDistance)
        var orthographic = BoardSceneOrbitCamera(matrix: camera.matrix, orthographicScale: 100)
        orthographic.zoom(magnification: log(2))
        expectEqual(orthographic.orthographicScale ?? 0, 50, accuracy: 1e-6)
    }

    @Test func testAClickCastsItsRayThroughThePointItIsAt() {
        let matrix = BoardSceneCameraMath.lookAt(position: SIMD3(0, 100, 0), target: .zero, up: SIMD3(0, 0, -1))
        let center = BoardSceneCameraMath.ray(through: .zero, camera: matrix, aspect: 1.5, orthographicScale: nil)
        assertEqual(center.direction, SIMD3(0, -1, 0))
        // The top edge of the view, perspective: up by half the field of view.
        let top = BoardSceneCameraMath.ray(through: SIMD2(0, 1), camera: matrix, aspect: 1.5, orthographicScale: nil)
        let angle = acos(simd_dot(top.direction, center.direction)) * 180 / .pi
        expectEqual(angle, BoardSceneCameraMath.fieldOfView / 2, accuracy: 1e-3)
        #expect(top.direction.z < 0, "the view's top is the board's +y, scene -z")
        // Orthographic: parallel rays, the top edge half the scale away.
        let orthographic = BoardSceneCameraMath.ray(through: SIMD2(1, 1), camera: matrix, aspect: 1.5, orthographicScale: 20)
        assertEqual(orthographic.direction, SIMD3(0, -1, 0))
        assertEqual(orthographic.origin, SIMD3(30, 100, -20))
    }

    @Test func testARayMeetsABoxWhereItEntersIt() {
        let hit = BoardSceneEntities.intersection(origin: SIMD3(0, 10, 0), direction: SIMD3(0, -1, 0), boxMin: SIMD3(-1, 0, -1), boxMax: SIMD3(1, 2, 1))
        expectEqual(hit ?? -1, 8, accuracy: 1e-6)
        #expect(BoardSceneEntities.intersection(origin: SIMD3(5, 10, 0), direction: SIMD3(0, -1, 0), boxMin: SIMD3(-1, 0, -1), boxMax: SIMD3(1, 2, 1)) == nil)
        #expect(BoardSceneEntities.intersection(origin: SIMD3(0, -10, 0), direction: SIMD3(0, -1, 0), boxMin: SIMD3(-1, 0, -1), boxMax: SIMD3(1, 2, 1)) == nil, "behind")
        #expect((BoardSceneEntities.intersection(origin: SIMD3(0, 1, 0), direction: SIMD3(0, -1, 0), boxMin: SIMD3(-1, 0, -1), boxMax: SIMD3(1, 2, 1)) ?? -1) == 0, "from inside")
    }
}
