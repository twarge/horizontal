import Foundation
import Testing
@testable import HorizontalNative

/// Every build starts read-only, and anyone can turn it off.
@Suite(.serialized(on: .standardDefaults)) final class HorizontalReadOnlyBuildTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private func isolatedDefaults() throws -> UserDefaults {
        let name = "horizontal-readonly-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        teardown.add { UserDefaults.standard.removePersistentDomain(forName: name) }
        return defaults
    }

    @MainActor
    @Test func testUnsetPreferenceIsReadOnlyOnEveryConfiguration() throws {
        // Read-only is the safe default everywhere, so a fresh install never
        // starts out able to overwrite a project.
        let defaults = try isolatedDefaults()
        defaults.removeObject(forKey: HorizontalOperationDefaults.readOnlyOperationKey)
        #expect(HorizontalOperationDefaults.readOnlyOperation(defaults: defaults))
        #expect(HorizontalAppearanceSettings(defaults: defaults).isReadOnlyOperationEnabled)
    }

    @MainActor
    @Test func testTurningItOffIsHonouredInEveryBuild() throws {
        let defaults = try isolatedDefaults()
        let settings = HorizontalAppearanceSettings(defaults: defaults)
        settings.readOnlyOperationBinding().wrappedValue = false
        #expect(!settings.isReadOnlyOperationEnabled)
        #expect(!HorizontalOperationDefaults.readOnlyOperation(defaults: defaults), "and it stays off on the next launch")
    }

    // The document's write guard itself is covered where the document's
    // writer is: `HorizontalProjectDocumentTests`.

    @Test func testRefusalMessageSaysWhereToTurnItOff() {
        let message = HorizontalProjectDocumentError.readOnlyOperation.errorDescription ?? ""
        #expect(message.contains("Settings"), Comment(rawValue: message))
    }
}

/// What the lock actually withholds.
///
/// The tool rails now omit the editing tools rather than dimming them, which
/// is a view-layer change no harness here can see. What it reflects, and what
/// this guards, is the gate underneath: with the lock on, the canvas offers no
/// capability that would change the design — so nothing the rails could show
/// would work anyway, and a command arriving from a menu or a key does
/// nothing.
@Suite(.serialized(on: .standardDefaults)) struct HorizontalReadOnlyCanvasCommandTests {
    /// Every handler wired, so the only thing deciding the answer is the lock.
    private func handlers(isReadOnly: Bool) -> HorizontalCanvasCommandHandlerSet {
        var set = HorizontalCanvasCommandHandlerSet(
            isReadOnly: isReadOnly,
            hasInteraction: false,
            selectAll: {},
            deleteSelection: {},
            highlightSelection: {},
            beginMove: {},
            rotateSelection: {},
            mirrorSelection: {},
            moveSelectionBy: { _ in },
            commitInteraction: {},
            cancelInteraction: {}
        )
        set.drawNetLine = {}
        set.drawTrack = {}
        set.drawGraphics = { (_: HorizontalDrawingPrimitive) in }
        set.drawPlane = {}
        set.drawDimension = {}
        set.addText = {}
        set.placePowerSymbol = {}
        set.placeNetLabel = {}
        set.placeBusLabel = {}
        set.placeBusRipper = {}
        set.tieNets = {}
        set.placePad = {}
        set.placeHole = { (_: HorizontalHoleShape) in }
        set.updateAllPlanes = {}
        set.roundOffVertex = {}
        set.copySelection = {}
        set.pasteSelection = {}
        set.duplicateSelection = {}
        return set
    }

    @Test func testTheLockWithholdsEveryEditingCapability() {
        let locked = handlers(isReadOnly: true).actions()
        let editing: [(String, Bool)] = [
            ("delete", locked.canDeleteSelection), ("move", locked.canMoveSelection),
            ("rotate", locked.canRotateSelection), ("mirror", locked.canMirrorSelection),
            ("net line", locked.canDrawNetLine), ("track", locked.canDrawTrack),
            ("graphics", locked.canDrawGraphics), ("plane", locked.canDrawPlane),
            ("dimension", locked.canDrawDimension), ("text", locked.canAddText),
            ("power symbol", locked.canPlacePowerSymbol), ("net label", locked.canPlaceNetLabel),
            ("bus label", locked.canPlaceBusLabel),
            ("bus ripper", locked.canPlaceBusRipper), ("tie nets", locked.canTieNets),
            ("pad", locked.canPlacePad), ("hole", locked.canPlaceHole),
            ("pour", locked.canUpdateAllPlanes), ("round off", locked.canRoundOffVertex),
            ("paste", locked.canPasteSelection), ("duplicate", locked.canDuplicateSelection),
        ]
        for (name, offered) in editing {
            #expect(!offered, "a locked document still offers \(name)")
        }
    }

    /// The same set unlocked, so the test above is measuring the lock rather
    /// than a handler nobody wired.
    @Test func testTheSameHandlersAreOfferedWhenUnlocked() {
        let open = handlers(isReadOnly: false).actions()
        #expect(open.canDrawNetLine)
        #expect(open.canDrawTrack)
        #expect(open.canDrawDimension)
        #expect(open.canAddText)
        #expect(open.canPlaceNetLabel)
        #expect(open.canPlaceBusLabel)
        #expect(open.canPlaceBusRipper)
        #expect(open.canTieNets)
        #expect(open.canPlacePowerSymbol)
        #expect(open.canUpdateAllPlanes)
        #expect(open.canDeleteSelection)
    }

    /// Reading is not editing: selection, highlighting and framing stay, which
    /// is why those rail buttons stay too.
    @Test func testReadingStaysAvailableWhenLocked() {
        let locked = handlers(isReadOnly: true).actions()
        #expect(locked.canSelectAll)
        #expect(locked.canHighlightNet)
        #expect(locked.canCopySelection)
    }
}
