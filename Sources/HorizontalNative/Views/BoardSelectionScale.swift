import Foundation

/// Edit ▸ Move ▸ Scale: the selected drawing, made larger or smaller about a
/// point.
///
/// It scales what is drawn freehand — lines, arcs, polygon vertices and
/// texts — since that is what a logo or an imported outline is made of.
/// Packages, pads, holes, vias and tracks keep their place and size: their
/// dimensions are a part's or a rule's, not the drawing's. Line widths stay
/// as they are, so a scaled outline keeps the stroke its layer calls for.
enum BoardSelectionScale {
    /// A point moved `factor` times as far from `center`, on whole nanometres.
    static func scaled(_ point: HorizontalPoint, about center: HorizontalPoint, by factor: Double) -> HorizontalPoint {
        HorizontalPoint(
            x: (center.x + (point.x - center.x) * factor).rounded(),
            y: (center.y + (point.y - center.y) * factor).rounded()
        )
    }

    /// Whether `ref` names something a scale changes.
    static func scales(_ ref: HorizontalSelectableRef) -> Bool {
        switch ref.type {
        case .boardLine, .boardArc, .text, .polygonVertex, .polygonEdge, .polygonArcCenter:
            return true
        default:
            return false
        }
    }

    /// Scales what `refs` name on `board` by `factor` about `center`.
    static func apply<Refs: Sequence>(
        _ factor: Double,
        about center: HorizontalPoint,
        to refs: Refs,
        on board: inout HorizontalBoard
    ) where Refs.Element == HorizontalSelectableRef {
        guard factor.isFinite, factor > 0, factor != 1 else {
            return
        }
        func moved(_ point: HorizontalPoint) -> HorizontalPoint {
            scaled(point, about: center, by: factor)
        }
        var positions = BoardObjectPositions(of: board)
        var scaledPolygonPoints = Set<String>()
        for ref in refs {
            switch ref.type {
            case .boardLine:
                positions.change(ref.id, in: \.lines, on: &board) { line in
                    var line = line
                    line.from = moved(line.from)
                    line.to = moved(line.to)
                    line.center = line.center.map(moved)
                    return line
                }
            case .boardArc:
                positions.change(ref.id, in: \.arcs, on: &board) { arc in
                    var arc = arc
                    arc.from = moved(arc.from)
                    arc.to = moved(arc.to)
                    arc.center = moved(arc.center)
                    return arc
                }
            case .text:
                positions.change(ref.id, in: \.texts, on: &board) { text in
                    var text = text
                    text.position = moved(text.position)
                    text.size = (text.size * factor).rounded()
                    return text
                }
            case .polygonVertex, .polygonEdge, .polygonArcCenter:
                // The edges and vertices of one polygon share points; each
                // is scaled once.
                BoardPolygonParts.change(&board.polygons, ref: ref, done: &scaledPolygonPoints, point: moved)
            default:
                break
            }
        }
    }
}
