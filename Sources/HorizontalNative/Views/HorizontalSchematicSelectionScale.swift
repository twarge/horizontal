import Foundation

/// Scale… on a schematic: the selected drawing, made larger or smaller about
/// a point, as the board's Scale makes it (`BoardSelectionScale`).
///
/// It scales what is drawn freehand on a sheet: its lines, arcs and texts.
/// Symbols, labels and wires keep their size, which is the pool's and the
/// grid's, not the drawing's; line widths stay as they are.
enum HorizontalSchematicSelectionScale {
    /// Whether `ref` names something a scale changes.
    static func scales(_ ref: HorizontalSelectableRef) -> Bool {
        scales(ref.type)
    }

    static func scales(_ type: HorizontalObjectType) -> Bool {
        type == .drawingLine || type == .drawingArc || type == .text
    }

    /// Scales what `refs` name on `sheet` by `factor` about `center`.
    static func apply<Refs: Sequence>(
        _ factor: Double,
        about center: HorizontalPoint,
        to refs: Refs,
        on sheet: inout HorizontalSchematicSheet
    ) where Refs.Element == HorizontalSelectableRef {
        guard factor.isFinite, factor > 0, factor != 1 else {
            return
        }
        func moved(_ point: HorizontalPoint) -> HorizontalPoint {
            BoardSelectionScale.scaled(point, about: center, by: factor)
        }
        func ids(_ type: HorizontalObjectType) -> Set<String> {
            Set(refs.filter { $0.type == type }.map { HorizontalCanvasModeSupport.normalizedID($0.id) })
        }
        let lines = ids(.drawingLine)
        let arcs = ids(.drawingArc)
        let texts = ids(.text)
        for index in sheet.drawingLines.indices
        where lines.contains(HorizontalCanvasModeSupport.normalizedID(sheet.drawingLines[index].id)) {
            sheet.drawingLines[index].from = moved(sheet.drawingLines[index].from)
            sheet.drawingLines[index].to = moved(sheet.drawingLines[index].to)
            sheet.drawingLines[index].center = sheet.drawingLines[index].center.map(moved)
        }
        for index in sheet.drawingArcs.indices
        where arcs.contains(HorizontalCanvasModeSupport.normalizedID(sheet.drawingArcs[index].id)) {
            sheet.drawingArcs[index].from = moved(sheet.drawingArcs[index].from)
            sheet.drawingArcs[index].to = moved(sheet.drawingArcs[index].to)
            sheet.drawingArcs[index].center = moved(sheet.drawingArcs[index].center)
        }
        for index in sheet.texts.indices
        where texts.contains(HorizontalCanvasModeSupport.normalizedID(sheet.texts[index].id)) {
            sheet.texts[index].position = moved(sheet.texts[index].position)
            sheet.texts[index].size = (sheet.texts[index].size * factor).rounded()
        }
    }
}
