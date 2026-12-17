#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import CoreGraphics
import ImageIO
import Metal
import SwiftUI
import UniformTypeIdentifiers

enum BoardSceneSnapshotError: LocalizedError {
    case nothingShown
    case noDevice
    case noTexture
    case noImage

    var errorDescription: String? {
        switch self {
        case .nothingShown: "The 3D view has no board to copy yet."
        case .noDevice: "This Mac has no Metal device to render the 3D view with."
        case .noTexture: "There was not enough graphics memory to render the image."
        case .noImage: "The rendered image could not be read back."
        }
    }
}

/// Copy Image in the 3D view: the board as the view shows it, from the same
/// camera, with nothing behind it, so it drops onto a slide or a page
/// without a box around it. The host keeps one and hands it to both the
/// view, which registers its surface, and the rail's button.
@MainActor
@Observable
final class BoardSceneSnapshotter {
    @ObservationIgnored weak var surface: BoardSceneRenderSurface?

    /// The longest side the image is rendered at when the view's own pixels
    /// are fewer: a small pane still copies a picture worth pasting.
    static let preferredLongSide: CGFloat = 3072
    /// The most the view's pixels are scaled up by.
    static let maximumScale: CGFloat = 2

    /// The pixel size an image of a view drawn `drawable` pixels big is
    /// rendered at: the same shape, scaled up towards `preferredLongSide`.
    static func pixelSize(for drawable: CGSize) -> (width: Int, height: Int) {
        let longSide = max(drawable.width, drawable.height, 1)
        let scale = min(max(preferredLongSide / longSide, 1), maximumScale)
        return (max(Int((drawable.width * scale).rounded()), 1), max(Int((drawable.height * scale).rounded()), 1))
    }

    /// The board as the view shows it now, its background transparent.
    func image() async throws -> CGImage {
        guard let surface else {
            throw BoardSceneSnapshotError.nothingShown
        }
        let size = Self.pixelSize(for: surface.layer.drawableSize)
        let texture = try await surface.renderSnapshot(width: size.width, height: size.height)
        return try Self.image(from: texture)
    }

    /// Renders the image and puts it on the pasteboard as a PNG.
    func copyImage() async throws {
        let image = try await image()
        guard let png = Self.pngData(image) else {
            throw BoardSceneSnapshotError.noImage
        }
        #if canImport(AppKit)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        #elseif canImport(UIKit)
        UIPasteboard.general.setData(png, forPasteboardType: UTType.png.identifier)
        #endif
    }

    /// A rendered texture as an sRGB image with its alpha premultiplied.
    /// RealityKit renders in Display P3; the image says so, then becomes
    /// sRGB, which every app it is pasted into reads alike.
    static func image(from texture: MTLTexture) throws -> CGImage {
        let width = texture.width
        let height = texture.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let renderedSpace = CGColorSpace(name: CGColorSpace.displayP3),
              let outputSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let rendered = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: renderedSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: outputSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw BoardSceneSnapshotError.noImage
        }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(rendered, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else {
            throw BoardSceneSnapshotError.noImage
        }
        return image
    }

    static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return data as Data
    }
}

/// The 3D rail's Copy Image button: a check for a moment once the image is
/// on the pasteboard, and an alert when it could not be made.
struct ThreeDViewCopyImageButton: View {
    var snapshotter: BoardSceneSnapshotter
    var isEnabled = true

    @State private var isCopying = false
    @State private var didCopy = false
    @State private var failure: String?

    var body: some View {
        HorizontalRailHelpLabel(title: "Copy Image") {
            Button {
                copy()
            } label: {
                Image(systemName: didCopy ? "checkmark" : "camera")
            }
            .disabled(!isEnabled || isCopying)
            .help("Copy an image of the board as shown, with a transparent background")
            .alert("Couldn't Copy the 3D View", isPresented: Binding(
                get: { failure != nil },
                set: { if !$0 { failure = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
        }
    }

    private func copy() {
        isCopying = true
        Task { @MainActor in
            defer { isCopying = false }
            do {
                try await snapshotter.copyImage()
                didCopy = true
                try? await Task.sleep(for: .seconds(1.5))
                didCopy = false
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
