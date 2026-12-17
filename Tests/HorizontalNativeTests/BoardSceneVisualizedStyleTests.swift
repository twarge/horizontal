import CoreGraphics
import Foundation
import ImageIO
import Metal
import QuartzCore
import RealityKit
import simd
import Testing
@testable import HorizontalNative

/// The 3D view's Visualized style: a studio's light, a sun fixed in it that
/// casts RealityKit's own shadows in place of the drawn ones, both staying
/// put on the screen as the board turns in front of the camera. Rendered
/// offscreen from above and below, a box standing on a board. Set HORIZONTAL_VISUALIZED_RENDERS to a folder
/// to have the renders written there as PNGs.
@MainActor
@Suite(.serialized(on: .appKit)) struct BoardSceneVisualizedStyleTests {
    private let boardTop: Float = 0.8

    private func scene(style: HorizontalBoardSceneRenderStyle, explode: Double = 0) -> BoardSceneEntities {
        let board = HorizontalBoard.poolEditorBoard(uuid: "studio", name: "Studio", url: URL(fileURLWithPath: "/tmp/studio"))
        let asset = BoardSceneModelLibrary.shared.boxAsset(
            size: SIMD3(2, 6, 2),
            materials: [BoardSceneMaterialSpec(color: BoardSceneColor(red: 0.5, green: 0.5, blue: 0.5))]
        )
        var description = BoardSceneDescription(board: board, center: .zero, boardThickness: 1.6, boardWidth: 20, boardDepth: 20)
        description.boardBoxMin = SIMD3(-10, -boardTop, -10)
        description.boardBoxMax = SIMD3(10, boardTop, 10)
        description.lights = BoardSceneFactory.lights(width: 20, depth: 20)
        description.models = [BoardSceneModelPlacement(
            packageID: "a", componentID: "c-a", group: .model, explodeFactor: 3,
            asset: asset, transform: simd_float4x4(translation: SIMD3(0, boardTop + 3, 0))
        )]
        let scene = BoardSceneEntities(description: description)
        var options = BoardDisplayOptions()
        options.threeDRenderStyle = style
        options.threeDExplode = explode
        options.threeDProjection = .orthogonal
        scene.applyDisplayOptions(options, copperColor: .orange, materialColors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil), layerColors: [:])
        // The board itself: a plain grey slab, opaque.
        let slab = ModelEntity(
            mesh: .generateBox(width: 20, height: 1.6, depth: 20),
            materials: [BoardSceneMaterials.material(BoardSceneMaterialSpec(color: BoardSceneColor(red: 0.6, green: 0.6, blue: 0.6), roughness: 0.8))]
        )
        scene.root.addChild(slab)
        return scene
    }

    private let background = BoardSceneColor(red: 0.12, green: 0.16, blue: 0.3)

    /// Straight down, or straight up from under the board, 30 mm up and
    /// down.
    private func render(_ scene: BoardSceneEntities, name: String, fromBelow: Bool = false) async throws -> CGImage {
        let camera = HorizontalSceneCameraState(
            matrix: BoardSceneCameraMath.lookAt(
                position: SIMD3(0, fromBelow ? -60 : 60, 0), target: .zero, up: SIMD3(0, 0, fromBelow ? 1 : -1)
            ),
            orthographicScale: 15
        )
        let image = try await BoardSceneOffscreenRenderer.render(
            scene, camera: camera, projection: .orthogonal, size: CGSize(width: 300, height: 300), background: background
        )
        if let folder = ProcessInfo.processInfo.environment["HORIZONTAL_VISUALIZED_RENDERS"], !folder.isEmpty,
           let destination = CGImageDestinationCreateWithURL(
               URL(fileURLWithPath: folder).appendingPathComponent("\(name).png") as CFURL, "public.png" as CFString, 1, nil
           ) {
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
        }
        return image
    }

    /// The colour at a point of the picture, in sRGB from 0 to 255.
    private func pixel(_ image: CGImage, x: Int, y: Int) -> SIMD3<Int> {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return SIMD3(Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
    }

    @Test func testTheStyleIsKeptWithTheViewAndStandardUnlessSaid() throws {
        #expect(BoardDisplayOptions().threeDRenderStyle == .standard)
        var options = BoardDisplayOptions()
        options.threeDRenderStyle = .visualized
        let decoded = try JSONDecoder().decode(BoardDisplayOptions.self, from: JSONEncoder().encode(options))
        #expect(decoded.threeDRenderStyle == .visualized)
        let old = try JSONDecoder().decode(BoardDisplayOptions.self, from: Data(#"{"threeDShadows": true}"#.utf8))
        #expect(old.threeDRenderStyle == .standard, "a view saved before there was a choice")
    }

    @Test func testVisualizedLightsBySunInPlaceOfTheHouseLightsAndDrawnShadows() throws {
        let standard = scene(style: .standard)
        #expect(standard.litHouseLightCount == 4)
        #expect(standard.showsShadows)
        #expect(standard.studio == nil, "nothing of the studio until it is asked for")

        let visualized = scene(style: .visualized)
        #expect(visualized.litHouseLightCount == 0)
        #expect(!visualized.showsShadows, "the sun casts them instead")
        let studio = try #require(visualized.studio)
        #expect(studio.sun.isEnabled)
        #expect(visualized.root.findEntity(named: "studio:floor") == nil, "no floor")

        // And back: the house lights up again, the studio put away.
        var options = BoardDisplayOptions()
        options.threeDRenderStyle = .standard
        visualized.applyDisplayOptions(options, copperColor: .orange, materialColors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil), layerColors: [:])
        #expect(visualized.litHouseLightCount == 4)
        #expect(visualized.showsShadows)
        #expect(visualized.studio?.sun.isEnabled == false)
    }

    @Test func testTheBoardTurnsInFrontOfTheCameraAndTheSunStaysOnTheScreen() throws {
        let scene = scene(style: .visualized)
        let studio = try #require(scene.studio)
        let rig = BoardSceneCameraRig()
        rig.apply(HorizontalSceneCameraState(
            matrix: BoardSceneCameraMath.lookAt(position: SIMD3(-40, 50, 30), target: SIMD3(2, 0, 1), up: SIMD3(0, 1, 0)),
            orthographicScale: nil
        ))
        #expect(rig.sceneTransform == matrix_identity_float4x4, "the camera goes round the board")
        let orbited = rig.orbit.matrix
        let ray = rig.ray(through: CGPoint(x: 30, y: 70), in: CGSize(width: 200, height: 100))

        rig.turnsScene = true
        #expect(rig.camera.transform.matrix == matrix_identity_float4x4, "the camera stands still")
        #expect(rig.orbit.matrix == orbited, "the orbit is the same")
        let turnedRay = rig.ray(through: CGPoint(x: 30, y: 70), in: CGSize(width: 200, height: 100))
        #expect(simd_distance(turnedRay.origin, ray.origin) < 1e-4 && simd_distance(turnedRay.direction, ray.direction) < 1e-5, "and so are its rays")
        // A point of the board stands in front of the camera where the orbit
        // saw it.
        let point = SIMD4<Float>(3, 1, -2, 1)
        let seen = orbited.inverse * point
        let placed = rig.sceneTransform * point
        #expect(simd_distance(SIMD3(seen.x, seen.y, seen.z), SIMD3(placed.x, placed.y, placed.z)) < 1e-4)

        // The sun, in the board's terms, turns as the camera does: on the
        // screen it is always where `sunToward` says.
        for camera in [orbited, BoardSceneCameraMath.lookAt(position: SIMD3(10, -60, 5), target: .zero, up: SIMD3(0, 0, 1))] {
            studio.placeSun(seenFrom: camera)
            let toward = simd_normalize(studio.sun.position - studio.stage.center)
            let inView = camera.inverse * SIMD4(toward, 0)
            #expect(simd_distance(SIMD3(inView.x, inView.y, inView.z), BoardSceneStudio.sunToward) < 1e-4)
            let shining = studio.sun.orientation.act(SIMD3<Float>(0, 0, -1))
            #expect(simd_distance(shining, -toward) < 1e-4, "shining at the board")
        }
    }

    @Test func testTheSunSeesEachCopyOfAPartAsAnEntityOfItsOwn() throws {
        // Three of one part: drawn at once in the Standard style. RealityKit's
        // shadow map took such copies from the wrong places.
        let board = HorizontalBoard.poolEditorBoard(uuid: "copies", name: "Copies", url: URL(fileURLWithPath: "/tmp/copies"))
        let asset = BoardSceneModelLibrary.shared.boxAsset(
            size: SIMD3(1, 1, 1),
            materials: [BoardSceneMaterialSpec(color: BoardSceneColor(red: 0.5, green: 0.5, blue: 0.5))]
        )
        var description = BoardSceneDescription(board: board, center: .zero, boardThickness: 1.6, boardWidth: 20, boardDepth: 20)
        description.models = (0..<3).map { index in
            BoardSceneModelPlacement(
                packageID: "p\(index)", componentID: "c\(index)", group: .model, explodeFactor: 3,
                asset: asset, transform: simd_float4x4(translation: SIMD3(Float(index) * 4 - 4, 1.3, 0))
            )
        }
        let scene = BoardSceneEntities(description: description)
        func shown() -> (instanced: Int, single: [SIMD3<Float>]) {
            var instanced = 0
            var single = [SIMD3<Float>]()
            func walk(_ entity: Entity, enabled: Bool) {
                let enabled = enabled && entity.isEnabled
                if enabled, entity.name.hasPrefix("model:") {
                    if entity.components.has(MeshInstancesComponent.self) {
                        instanced += 1
                    } else {
                        single.append(entity.position)
                    }
                }
                entity.children.forEach { walk($0, enabled: enabled) }
            }
            walk(scene.root, enabled: true)
            return (instanced, single)
        }
        func show(_ style: HorizontalBoardSceneRenderStyle) {
            var options = BoardDisplayOptions()
            options.threeDRenderStyle = style
            scene.applyDisplayOptions(options, copperColor: .orange, materialColors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil), layerColors: [:])
        }
        show(.standard)
        #expect(shown().instanced == 1 && shown().single.isEmpty, "one draw for the three")
        show(.visualized)
        #expect(shown().instanced == 0)
        #expect(shown().single.map(\.x).sorted() == [-4, 0, 4], "each where it stands")
        show(.standard)
        #expect(shown().instanced == 1 && shown().single.isEmpty, "and back to the one draw")
    }

    @Test func testTheSunsShadowMapIsLaidOnceOverTheStage() throws {
        let studio = try #require(scene(style: .visualized).studio)
        let stage = studio.stage
        let shadow = try #require(studio.sun.components[DirectionalLightComponent.Shadow.self])
        guard case let .fixed(near, far, scale) = shadow.shadowProjection else {
            Issue.record("the map follows the camera: \(shadow.shadowProjection)")
            return
        }
        // The sun stands out along its beam, clear of the stage.
        let out = simd_distance(studio.sun.position, stage.center)
        #expect(out > stage.radius, "clear of the stage")
        #expect(near < out - stage.radius, "the map starts before the nearest of the stage")
        #expect(scale >= stage.radius, "and is as wide as all of it")
        #expect(far > out + stage.radius, "and ends past the farthest of it")
        #expect(shadow.depthBias == BoardSceneStudio.shadowDepthBias)

        // Shadows off and on again: the same map.
        var options = BoardDisplayOptions()
        options.threeDRenderStyle = .visualized
        options.threeDShadows = false
        let scene = scene(style: .visualized)
        scene.applyDisplayOptions(options, copperColor: .orange, materialColors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil), layerColors: [:])
        #expect(scene.studio?.sun.components[DirectionalLightComponent.Shadow.self] == nil)
        options.threeDShadows = true
        scene.applyDisplayOptions(options, copperColor: .orange, materialColors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil), layerColors: [:])
        #expect(scene.studio?.sun.components[DirectionalLightComponent.Shadow.self] == shadow)
    }

    @Test(.requiresMetal) func testThePartsShadowFallsWhereTheSunSendsItAndPastTheBoardIsTheBackground() async throws {
        let image = try await render(scene(style: .visualized), name: "visualized")
        // 10 pixels a millimetre, the middle at 150, 150; up the picture is -z.
        // The sun is up and to the left (-x) and a little behind (-z): the
        // box's shadow falls to its right, towards the eye a little.
        func board(_ x: Float, _ z: Float) -> SIMD3<Int> {
            pixel(image, x: 150 + Int(x * 10), y: 150 + Int(z * 10))
        }
        let lit = board(-5, 0)
        let shade = board(2.5, 1.5)
        #expect(lit.x - shade.x > 30, "shade on the board to the box's right: \(shade) against \(lit)")
        let litOther = board(0, -5)
        #expect(abs(litOther.x - lit.x) < 8, "the board is lit alike away from the shadow")

        // Past the board there is nothing: no floor, and no shadow on one.
        let wanted = SIMD3(Int(background.red * 255), Int(background.green * 255), Int(background.blue * 255))
        for (x, y) in [(4, 4), (150 + 103, 150), (296, 296)] {
            let past = pixel(image, x: x, y: y)
            for channel in 0..<3 {
                #expect(abs(past[channel] - wanted[channel]) <= 2, "\(x), \(y) is the background \(wanted): \(past)")
            }
        }
    }

    @Test(.requiresMetal) func testTheBoardsUndersideIsLitTurnedToTheEye() async throws {
        let above = try await render(scene(style: .visualized), name: "visualized-top")
        let below = try await render(scene(style: .visualized), name: "visualized-underside", fromBelow: true)
        let top = pixel(above, x: 100, y: 100)
        let underside = pixel(below, x: 100, y: 100)
        // The same grey slab, turned over: the sun stays where it is on the
        // screen, so the underside is lit near as brightly as the top was.
        #expect(underside.x > 90, "the underside is lit: \(underside)")
        #expect(underside.x > top.x / 2, "not far short of the top: \(underside) against \(top)")
    }

    /// The live view, which opens in the Standard style and is switched to
    /// Visualized, its sun added to a scene already being drawn.
    @Test(.requiresMetal) func testAViewSwitchedToVisualizedShowsTheSunsShadows() throws {
        let scene = scene(style: .standard)
        let size = 300
        let device = try #require(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: size, height: size, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try #require(device.makeTexture(descriptor: descriptor))
        let surface = BoardSceneRenderSurface(layer: CAMetalLayer())
        surface.target = .texture(texture)
        surface.setBackground(background.cgColor)
        surface.show(scene)
        surface.rig.apply(.orthogonal, board: scene.board)
        surface.rig.apply(HorizontalSceneCameraState(
            matrix: BoardSceneCameraMath.lookAt(position: SIMD3(0, 60, 0), target: .zero, up: SIMD3(0, 0, -1)),
            orthographicScale: 15
        ))
        var time: CFTimeInterval = 0
        func drawUntilIdle() throws -> [UInt8] {
            var steps = 0
            while surface.isActive, steps < 120 {
                surface.step(at: time)
                time += 1.0 / 60
                steps += 1
            }
            let commands = try #require(surface.lastFrameCommands)
            commands.waitUntilCompleted()
            var bytes = [UInt8](repeating: 0, count: size * size * 4)
            texture.getBytes(&bytes, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
            return bytes
        }
        _ = try drawUntilIdle()

        var options = BoardDisplayOptions()
        options.threeDRenderStyle = .visualized
        options.threeDProjection = .orthogonal
        scene.applyDisplayOptions(options, copperColor: .orange, materialColors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil), layerColors: [:])
        surface.setRenderStyle(of: scene)
        surface.requestFrame()
        let bytes = try drawUntilIdle()
        func red(_ x: Float, _ z: Float) -> Int {
            let px = 150 + Int(x * 10), py = 150 + Int(z * 10)
            return Int(bytes[(py * size + px) * 4])
        }
        #expect(red(-5, 0) - red(2.5, 1.5) > 30, "shade on the board to the box's right: \(red(2.5, 1.5)) against \(red(-5, 0))")
    }

    /// A real board's copper, silkscreen and vias drew long wedges and
    /// streaks across the board and the floor; only the board's body and the
    /// parts cast now.
    @Test func testOnlyTheBoardsBodyAndThePartsCastTheSunsShadows() async throws {
        let mm: Double = 1_000_000
        func square(_ x: Double, _ y: Double, half: Double) -> [HorizontalPoint] {
            [HorizontalPoint(x: x - half, y: y - half), HorizontalPoint(x: x + half, y: y - half),
             HorizontalPoint(x: x + half, y: y + half), HorizontalPoint(x: x - half, y: y + half)]
        }
        let top = HorizontalBoardLayers.topCopper
        var board = HorizontalGerberExportFixture.board(
            tracks: [HorizontalSegment(id: "t", from: HorizontalPoint(x: 5 * mm, y: 5 * mm), to: HorizontalPoint(x: 15 * mm, y: 5 * mm),
                                       width: 300_000, layer: top, netID: "n")],
            vias: [HorizontalMarker(id: "v", position: HorizontalPoint(x: 15 * mm, y: 12 * mm), size: 600_000, holeSize: 300_000,
                                    layer: nil, netID: "n")],
            polygons: [
                HorizontalPolygon(id: "copper", vertices: square(20 * mm, 20 * mm, half: 4 * mm), layer: top),
                HorizontalPolygon(id: "outline", vertices: square(25 * mm, 25 * mm, half: 25 * mm), layer: HorizontalBoardLayers.outline),
            ],
            texts: [HorizontalText(id: "label", text: "SCENE", position: HorizontalPoint(x: 30 * mm, y: 10 * mm),
                                   size: 1_000_000, layer: HorizontalBoardLayers.topSilkscreen)]
        )
        let extent = HorizontalRect(points: [HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: 50 * mm, y: 50 * mm)])
        board.bounds = extent
        board.physicalBounds = extent
        let cache = BoardSceneSceneCache()
        let scene: BoardSceneEntities = await withCheckedContinuation { continuation in
            if let ready = cache.scene(for: board, onReady: { built in continuation.resume(returning: built) }) {
                continuation.resume(returning: ready)
            }
        }
        var options = BoardDisplayOptions()
        options.threeDRenderStyle = .visualized
        scene.applyDisplayOptions(options, copperColor: .orange, materialColors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil), layerColors: [:])

        // The groups holding something that casts, and those holding something.
        var casting = Set<String>()
        var drawn = Set<String>()
        func walk(_ entity: Entity, group: String?) {
            let group = entity.name.hasPrefix("group:") ? String(entity.name.dropFirst("group:".count)) : group
            if let group, entity.components[ModelComponent.self] != nil {
                drawn.insert(group)
                if entity.components[DynamicLightShadowComponent.self]?.castsShadow ?? true {
                    casting.insert(group)
                }
            }
            entity.children.forEach { walk($0, group: group) }
        }
        walk(scene.root, group: nil)
        #expect(drawn.isSuperset(of: ["substrate", "copper", "via", "silkscreen"]), "the board draws all of them: \(drawn.sorted())")
        #expect(casting == ["substrate"], "only the board's body casts: \(casting.sorted())")
        #expect(BoardSceneGroup.model.castsSunShadow && BoardSceneGroup.placeholderModel.castsSunShadow, "and the parts")
    }

    @Test(.requiresMetal) func testTheSameFrameTwiceIsTheSame() async throws {
        // The Standard style drew its shadows because RealityKit's changed
        // from one frame to the next; the studio's sun must not.
        let scene = scene(style: .visualized)
        let first = try await render(scene, name: "first")
        let second = try await render(scene, name: "second")
        for (x, y) in [(150, 150), (180, 153), (100, 100), (253, 150), (20, 280)] {
            #expect(pixel(first, x: x, y: y) == pixel(second, x: x, y: y), "at \(x), \(y)")
        }
    }
}
