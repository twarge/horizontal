import Foundation

/// The posture of the leg being drawn, chosen so the route carries straight
/// on from the track before it.
///
/// A leg has two postures, which of its two runs leads, and they leave its
/// start in different directions. After a click lays a leg the route has a
/// heading, the direction that leg ended in, and of the next leg's two
/// postures one may carry on in it while the other turns there and then.
/// The one that carries on is what is nearly always meant: a track that ran
/// along goes on along before it bends, and one that came down a diagonal
/// goes on down it. So where the posture the tool is in would turn at the
/// start and the other would not, the leg is drawn in the other, and a
/// click that lays it leaves the tool in that posture.
///
/// It is the leg as drawn that is asked, in whatever corner style: the
/// direction its first run sets off in, an arc's being its tangent there.
/// Where both postures carry on, or neither does, the tool's own stands.
/// `/` still flips the leg being drawn, and it then stays as flipped until
/// a click lays it.
///
/// Routing around obstacles the same rule is the router's
/// (`HorizontalRouteFinder.approach`, `continuing`), since only it knows
/// where its route goes.
enum BoardTrackContinuity {
    /// The direction a stretch of route arrives in at its end: of its last
    /// leg there. Nil for no legs, or a leg in none of the eight directions.
    static func heading(atEndOf specs: [BoardTrackSegmentSpec]) -> HorizontalDirection45? {
        specs.last.flatMap { direction(of: $0, atEnd: true) }
    }

    /// The direction a stretch of route sets off in from its start.
    static func heading(atStartOf specs: [BoardTrackSegmentSpec]) -> HorizontalDirection45? {
        specs.first.flatMap { direction(of: $0, atEnd: false) }
    }

    /// The direction the one track ending at `point` arrives there in, for a
    /// route that starts on its end and so goes on from it. Nil where no
    /// track ends there, where more than one does, a corner or a branch
    /// having no one direction to carry on in, and for an arc or a track in
    /// none of the eight directions.
    static func heading(into point: HorizontalPoint, tracks: [HorizontalSegment]) -> HorizontalDirection45? {
        let key = HorizontalCanvasModeSupport.pointKey(point)
        var ending: [HorizontalSegment] = []
        for track in tracks {
            if HorizontalCanvasModeSupport.pointKey(track.from) == key
                || HorizontalCanvasModeSupport.pointKey(track.to) == key {
                ending.append(track)
            }
        }
        guard ending.count == 1, let track = ending.first, track.center == nil else {
            return nil
        }
        let far = HorizontalCanvasModeSupport.pointKey(track.from) == key ? track.to : track.from
        return HorizontalDirection45(from: far, to: point)
    }

    /// The manual tool's route from `anchor` to `point`
    /// (`BoardTrackRouting.route`) in the posture asked for, or in the other
    /// where that one alone sets off in `heading`; and the posture it is in.
    static func route(
        from anchor: HorizontalPoint,
        to point: HorizontalPoint,
        horizontalFirst: Bool,
        cornerStyle: BoardTrackCornerStyle,
        continuing heading: HorizontalDirection45?
    ) -> (specs: [BoardTrackSegmentSpec], horizontalFirst: Bool) {
        let asked = BoardTrackRouting.route(
            from: anchor, to: point, horizontalFirst: horizontalFirst, cornerStyle: cornerStyle)
        guard let heading, self.heading(atStartOf: asked) != heading else {
            return (asked, horizontalFirst)
        }
        let other = BoardTrackRouting.route(
            from: anchor, to: point, horizontalFirst: !horizontalFirst, cornerStyle: cornerStyle)
        return self.heading(atStartOf: other) == heading ? (other, !horizontalFirst) : (asked, horizontalFirst)
    }

    /// The direction of a leg at one of its ends. A straight leg's is its
    /// own. An arc's is its tangent there: at right angles to the radius,
    /// the way the arc goes round, which for the quarter-arc the corner
    /// style draws is the way its chord leans.
    private static func direction(of spec: BoardTrackSegmentSpec, atEnd: Bool) -> HorizontalDirection45? {
        guard let center = spec.center else {
            return HorizontalDirection45(from: spec.from, to: spec.to)
        }
        let radius = (atEnd ? spec.to : spec.from) - center
        let chord = spec.to - spec.from
        var tangent = HorizontalPoint(x: -radius.y, y: radius.x)
        if tangent.x * chord.x + tangent.y * chord.y < 0 {
            tangent = HorizontalPoint(x: radius.y, y: -radius.x)
        }
        return HorizontalDirection45(from: HorizontalPoint(x: 0, y: 0), to: tangent)
    }
}
