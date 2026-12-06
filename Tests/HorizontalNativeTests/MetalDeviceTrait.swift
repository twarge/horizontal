import Testing
@testable import HorizontalNative

extension Trait where Self == ConditionTrait {
    /// The canvases and the 3D view draw with Metal; on a machine with no
    /// Metal device their tests are skipped.
    static var requiresMetal: Self {
        .enabled(if: HorizontalMetalBackdropView.isSupported, "Metal device required")
    }
}
