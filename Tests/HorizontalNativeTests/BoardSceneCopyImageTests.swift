import CoreGraphics
import Metal
import QuartzCore
import RealityKit
import Testing
@testable import HorizontalNative

/// Copy Image in the 3D view: the board from the view's own camera, with
/// nothing behind it, at the view's shape and a larger size; the view's own
/// background is untouched.
@MainActor
@Suite(.serialized(on: .appKit)) struct BoardSceneCopyImageTests {
    @Test func testTheImageKeepsTheViewsShapeAndGrowsTowardsThePreferredSize() {
        let small = BoardSceneSnapshotter.pixelSize(for: CGSize(width: 800, height: 600))
        #expect(small.width == 1600 && small.height == 1200, "scaled up by at most twice")
        let large = BoardSceneSnapshotter.pixelSize(for: CGSize(width: 2400, height: 1200))
        #expect(large.width == 3072 && large.height == 1536, "scaled up to the preferred long side")
        let huge = BoardSceneSnapshotter.pixelSize(for: CGSize(width: 5000, height: 2500))
        #expect(huge.width == 5000 && huge.height == 2500, "never scaled down")
    }

    @Test(.requiresMetal) func testTheCopiedImageIsTheBoardOverATransparentBackground() async throws {
        let board = HorizontalBoard.poolEditorBoard(uuid: "copy", name: "Copy", url: URL(fileURLWithPath: "/tmp/copy"))
        let description = BoardSceneDescription(board: board, center: .zero, boardThickness: 1.6, boardWidth: 40, boardDepth: 40)
        let scene = BoardSceneEntities(description: description)
        let slab = ModelEntity(
            mesh: .generateBox(width: 20, height: 1.6, depth: 20),
            materials: [BoardSceneMaterials.material(BoardSceneMaterialSpec(color: BoardSceneColor(red: 0.6, green: 0.6, blue: 0.6), roughness: 0.8))]
        )
        scene.root.addChild(slab)

        let device = try #require(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: 64, height: 48, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let live = try #require(device.makeTexture(descriptor: descriptor))

        let surface = BoardSceneRenderSurface(layer: CAMetalLayer())
        surface.target = .texture(live)
        surface.setBackground(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.4, alpha: 1))
        surface.setSize(CGSize(width: 160, height: 120), scale: 2)
        surface.show(scene)
        surface.rig.apply(.orthogonal, board: board)
        surface.rig.apply(HorizontalSceneCameraState(
            matrix: BoardSceneCameraMath.lookAt(position: SIMD3(0, 80, 0), target: .zero, up: SIMD3(0, 0, -1)),
            orthographicScale: 20
        ))

        let snapshotter = BoardSceneSnapshotter()
        snapshotter.surface = surface
        let image = try await snapshotter.image()
        #expect(image.width == 640 && image.height == 480, "the view's 320 × 240 pixels, twice over")
        #expect(image.alphaInfo == .premultipliedLast)

        let pixels = try rgba(image)
        func pixel(_ x: Int, _ y: Int) -> [UInt8] {
            let offset = y * image.bytesPerRow + x * 4
            return Array(pixels[offset..<offset + 4])
        }
        #expect(pixel(4, 4) == [0, 0, 0, 0], "the corner, past the board, is clear")
        #expect(pixel(image.width - 5, image.height / 2) == [0, 0, 0, 0], "and so is the edge")
        let centre = pixel(image.width / 2, image.height / 2)
        #expect(centre[3] == 255, "the board is opaque")
        #expect(centre[0] > 40, "and lit: \(centre)")

        // The view still draws its own background.
        surface.step(at: 0)
        let corner = try cornerPixel(of: live, after: surface)
        #expect(corner[3] == 255 && corner[2] > corner[0], "the live view's background is its own blue: \(corner)")
    }

    @Test func testCopyingWithNoViewSaysSo() async {
        let snapshotter = BoardSceneSnapshotter()
        await #expect(throws: BoardSceneSnapshotError.self) {
            try await snapshotter.copyImage()
        }
    }

    /// The top-left pixel but one of `texture`, once `surface`'s latest
    /// frame is drawn into it.
    private func cornerPixel(of texture: MTLTexture, after surface: BoardSceneRenderSurface) throws -> [UInt8] {
        let commands = try #require(surface.lastFrameCommands)
        commands.waitUntilCompleted()
        var pixel = [UInt8](repeating: 0, count: 4)
        texture.getBytes(&pixel, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(1, 1, 1, 1), mipmapLevel: 0)
        return pixel
    }

    /// The image's bytes, as it holds them.
    private func rgba(_ image: CGImage) throws -> [UInt8] {
        let data = try #require(image.dataProvider?.data as Data?)
        return [UInt8](data)
    }
}
