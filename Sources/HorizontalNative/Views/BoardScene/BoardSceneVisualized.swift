import CoreGraphics
import Foundation
import RealityKit
import simd

// The 3D view's Visualized style, Dimensional's of the same name: the board
// in a studio, lit by the room all round and by a sun that casts
// RealityKit's own shadows, the parts' on the board and on each other. The
// board turns in front of the camera, the room and the sun stay where they
// are on the screen (`BoardSceneCameraRig.turnsScene`): whatever face is
// turned to the eye is lit.
//
// The Standard style draws its shadows (`BoardSceneFactory.shadowItems`)
// because RealityKit's came out different from one frame to the next. What
// keeps them still here: a shadow map pushed back from what it records by a
// bias of 2 (Dimensional's), laid over the board and nothing else
// (`BoardSceneStudioEntities`), and only the board's body and the parts
// casting (`castsSunShadow`).

/// The studio's light: the picture of the room the parts reflect and are lit
/// softly by, and the sun.
@MainActor
enum BoardSceneStudio {
    /// Towards the sun from the board, in the view's own terms: x to the
    /// right of the screen, y up it, z out of it towards the eye. From the
    /// left, a little above and in front: the parts' shadows fall to their
    /// right and a little down the screen, where they show, and a face
    /// turned to the eye is lit. From the view the 3D pane opens in, it is
    /// where the room's sun stood when it stayed put as the camera moved.
    /// Dimensional's studio sun stands over the eye's shoulder, which on a
    /// board hides the low parts' short shadows behind the parts.
    static let sunToward = simd_normalize(SIMD3<Float>(-0.625, 0.414, 0.662))
    /// How brightly the sun lights a face square to it, against the room two
    /// stops down (`environmentIntensityExponent`): the sun lights most of
    /// what is lit, so a shadow shows, and the room fills the shade.
    static let sunIntensity: Float = 3_500
    /// How far the sun's shadow map is pushed back from what it records, in
    /// the map's own terms, so one value serves a board of any size. Below
    /// RealityKit's own 1 a lit face shadows itself in stripes, worst where
    /// the sun grazes it; from about 4 the shadows come away from what casts
    /// them. Dimensional's, measured there.
    static let shadowDepthBias: Float = 2
    /// How far out along its beam from the board's middle the sun stands,
    /// in the scene's radii: clear of everything it shadows, which is where
    /// its shadow map starts.
    static let sunDistance: Float = 2
    /// Half the width of the sun's shadow map across its beam, in the
    /// scene's radii: the whole scene and a little more. Twice as wide and
    /// the shadows went soft.
    static let shadowCover: Float = 1.1

    /// The studio's light all round, two stops down from the picture's own
    /// values, which are in linear light, the lamps many times the walls: at
    /// its own brightness the room lit the shade nearly as well as the sun
    /// lit the rest, and the parts' shadows hardly showed.
    static let environmentIntensityExponent: Float = -2

    private static var cachedEnvironment: EnvironmentResource?

    /// How finely the room's reflections are filtered: the Mac's SDK goes
    /// finer than the iPad's, which stops at normal.
    #if os(macOS)
    private static let environmentSampling = EnvironmentResource.CreateOptions.SamplingQuality.veryHigh
    #else
    private static let environmentSampling = EnvironmentResource.CreateOptions.SamplingQuality.normal
    #endif

    /// The room as RealityKit lights by it, made once.
    static func environment() -> EnvironmentResource? {
        if let cachedEnvironment {
            return cachedEnvironment
        }
        guard let image = studioImage(),
              let made = try? EnvironmentResource(
                equirectangular: image, options: .init(samplingQuality: environmentSampling)
              ) else {
            return nil
        }
        cachedEnvironment = made
        return made
    }

    /// A lamp: a rectangle of the room's picture, by fractions of it from
    /// its left and its bottom, as bright as `light`, with an edge as soft
    /// as `soft` points.
    private struct Lamp {
        var x: CGFloat
        var y: CGFloat
        var width: CGFloat
        var height: CGFloat
        var light: Float
        var soft: CGFloat
    }

    /// Dimensional's studio: a dim room with a wide lamp overhead, a long
    /// strip lamp to one side and a narrow one opposite, a grey horizon and a
    /// dark floor, drawn in floating point with the lamps many times brighter
    /// than the walls. That contrast is what a reflection is: on the copper
    /// and a part's metal the lamps show as crisp highlights and the horizon
    /// as a line across them, where an evenly bright room would only make
    /// them paler. A matt surface averages the lot and is lit softly from
    /// above.
    ///
    /// The picture's middle column looks along -z, and it turns towards +x
    /// to the right. Dimensional's is turned a quarter round, as its sun is
    /// (`sunToward`): its lamps are a quarter of the picture to the right.
    static func studioImage(width: Int = 1_024, height: Int = 512) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 32, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                    | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ) else {
            return nil
        }
        func color(_ level: Float) -> CGColor {
            CGColor(colorSpace: space, components: [CGFloat(level), CGFloat(level), CGFloat(level), 1])
                ?? CGColor(gray: CGFloat(min(level, 1)), alpha: 1)
        }
        // From the floor at 0 to straight up at 1; the horizon is a band a
        // little brighter than the wall above it.
        let room: [(height: CGFloat, light: Float)] = [
            (0, 0.02), (0.44, 0.05), (0.495, 0.16), (0.52, 0.34), (0.56, 0.2), (0.8, 0.3), (1, 0.45),
        ]
        // Core Graphics counts from the bottom, so the first stop is the floor.
        if let gradient = CGGradient(
            colorsSpace: space, colors: room.map { color($0.light) } as CFArray, locations: room.map(\.height)
        ) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: CGFloat(height)), options: [])
        }
        let turn: CGFloat = 0.25
        let lamps = [
            // The key: a wide soft box high in front and to the left.
            Lamp(x: 0.10 + turn, y: 0.70, width: 0.22, height: 0.16, light: 6, soft: 24),
            // A long strip at eye height to the right, which is the line that
            // runs down a cylinder.
            Lamp(x: 0.56 + turn, y: 0.57, width: 0.05, height: 0.26, light: 9, soft: 8),
            // A narrow rim lamp behind.
            Lamp(x: 0.82 + turn, y: 0.66, width: 0.10, height: 0.07, light: 5, soft: 10),
            // The ceiling's own panel, straight up, which lights the tops.
            Lamp(x: 0, y: 0.93, width: 1, height: 0.07, light: 1.1, soft: 30),
        ]
        let w = CGFloat(width), h = CGFloat(height)
        for lamp in lamps {
            context.setFillColor(color(lamp.light))
            context.setShadow(offset: .zero, blur: lamp.soft, color: color(lamp.light * 0.5))
            // Drawn again a whole turn to either side wherever it reaches past
            // the picture's edge, which joins the other edge.
            for wrap in [CGFloat(0), -1, 1] {
                let left = lamp.x + wrap
                guard wrap == 0 || (left < 1 && left + lamp.width > 0) else {
                    continue
                }
                context.fill(CGRect(x: left * w, y: lamp.y * h, width: lamp.width * w, height: lamp.height * h))
            }
        }
        return context.makeImage()
    }
}

/// The light all round a scene drawn in each render style.
@MainActor
enum BoardSceneLighting {
    static func environment(for style: HorizontalBoardSceneRenderStyle) -> EnvironmentResource? {
        style == .visualized ? BoardSceneStudio.environment() : BoardSceneEnvironment.resource()
    }

    static func intensityExponent(for style: HorizontalBoardSceneRenderStyle) -> Float {
        style == .visualized ? BoardSceneStudio.environmentIntensityExponent : BoardSceneEnvironment.intensityExponent
    }
}

/// What the sun shines on: the scene's middle and radius, parts on either
/// face included.
struct BoardSceneShadowStage: Equatable {
    var center: SIMD3<Float>
    var radius: Float
}

/// The Visualized style's own entities in a board's scene: the sun, made the
/// first time the style is chosen.
@MainActor
final class BoardSceneStudioEntities {
    let sun = Entity()
    let stage: BoardSceneShadowStage
    private var appliedLevel: Float?

    init(description: BoardSceneDescription) {
        // The scene's middle and radius take in the parts standing on either
        // face.
        var low = description.boardBoxMin
        var high = description.boardBoxMax
        if !(low.x < high.x) {
            let half = SIMD3(Float(description.boardWidth), Float(description.boardThickness), Float(description.boardDepth)) / 2
            (low, high) = (-half, half)
        }
        for model in description.models where model.asset.mesh.hasBounds {
            let bottom = model.asset.mesh.boundsMin
            let top = model.asset.mesh.boundsMax
            for corner in 0..<8 {
                let local = SIMD3<Float>(
                    corner & 1 == 0 ? bottom.x : top.x,
                    corner & 2 == 0 ? bottom.y : top.y,
                    corner & 4 == 0 ? bottom.z : top.z
                )
                let world = model.transform * SIMD4(local, 1)
                let point = SIMD3(world.x, world.y, world.z)
                low = simd_min(low, point)
                high = simd_max(high, point)
            }
        }
        let radius = max(simd_length(high - low) / 2, 1)
        stage = BoardSceneShadowStage(center: (low + high) / 2, radius: radius)

        sun.name = "studio:sun"
        var light = DirectionalLightComponent(color: .white, intensity: BoardSceneStudio.sunIntensity)
        light.isRealWorldProxy = false
        sun.components.set(light)
        shadow = Self.shadow(stage: stage)
        // Seen from where the 3D pane opens until a view says otherwise.
        placeSun(seenFrom: BoardSceneCameraMath.lookAt(position: SIMD3(-1, 1, 1), target: .zero, up: SIMD3(0, 1, 0)))
    }

    /// Puts the sun where it stands for a camera at `camera`, in the
    /// scene's own terms: `sunToward` turned as the camera is, out along it
    /// from the stage's middle, where its shadow map starts. The sun is in
    /// the scene, which turns in front of the camera, so it is put back
    /// each time the view moves, and stays put on the screen.
    func placeSun(seenFrom camera: simd_float4x4) {
        let turn = simd_quatf(simd_float3x3(
            SIMD3(camera.columns.0.x, camera.columns.0.y, camera.columns.0.z),
            SIMD3(camera.columns.1.x, camera.columns.1.y, camera.columns.1.z),
            SIMD3(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z)
        )).normalized
        // Shining along its -z: towards the board, away from the sun.
        let orientation = turn * Self.sunInView
        let position = stage.center + turn.act(BoardSceneStudio.sunToward) * stage.radius * BoardSceneStudio.sunDistance
        if sun.orientation != orientation || sun.position != position {
            sun.orientation = orientation
            sun.position = position
        }
    }

    /// The sun's turn in the view's terms, from shining along -z.
    private static let sunInView = simd_quatf(from: SIMD3(0, 0, -1), to: -BoardSceneStudio.sunToward)

    /// The sun's shadow: a map laid once over the stage, the same for every
    /// view.
    ///
    /// RealityKit's own fits the map to the camera's view, out to a reach
    /// it is given: the reach that took in a board from the camera's
    /// distance threw wide wedges of shade, and a parallel view, which needs
    /// a far longer one, was all wedges. This one is a parallel projection
    /// along the beam, as wide as the stage and a little more
    /// (`shadowCover`), from just short of the stage to just past it.
    static func shadow(stage: BoardSceneShadowStage) -> DirectionalLightComponent.Shadow {
        let radius = stage.radius
        let out = radius * BoardSceneStudio.sunDistance
        return DirectionalLightComponent.Shadow(
            shadowProjection: .fixed(
                zNear: max(out - radius * 1.1, 0.01), zFar: out + radius * 1.1,
                orthographicScale: radius * BoardSceneStudio.shadowCover
            ),
            depthBias: BoardSceneStudio.shadowDepthBias
        )
    }

    private let shadow: DirectionalLightComponent.Shadow

    /// The sun's light and shadow as the view's options have them: shadows
    /// cast or not, and the house lights' level (down while a spot is lit).
    func apply(castsShadows: Bool, level: Float) {
        if self.castsShadows != castsShadows {
            self.castsShadows = castsShadows
            if castsShadows {
                sun.components.set(shadow)
            } else {
                sun.components.remove(DirectionalLightComponent.Shadow.self)
            }
        }
        if appliedLevel != level {
            appliedLevel = level
            if var light = sun.components[DirectionalLightComponent.self] {
                light.intensity = BoardSceneStudio.sunIntensity * level
                sun.components.set(light)
            }
        }
    }

    private var castsShadows = false
}

extension BoardSceneGroup {
    /// Whether the Visualized style's sun takes the group's shadow: the
    /// board's body and the parts, nothing else.
    ///
    /// The rest are sheets a few hundredths of a millimetre thick (copper,
    /// paste, silkscreen, mask, vias' plating), whose shadows could not be
    /// seen, and RealityKit drew them wrong: on a board of any size their
    /// shadow map threw long wedges and streaks over the board, the vias'
    /// instanced barrels worst of all. What is drawn over
    /// the board to be seen through (keepouts, outlines, labels) casts none
    /// either.
    var castsSunShadow: Bool {
        switch self {
        case .substrate, .model, .noPopulateModel, .placeholderModel:
            true
        case .solderMask, .silkscreen, .paste, .copper, .plane, .via, .hole, .text, .packageArt, .decal,
             .keepout, .origin, .orientationAxes, .outline, .panelLabel, .shadow, .allModelShadow:
            false
        }
    }
}
