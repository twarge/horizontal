import Foundation

/// Where a route that cannot reach its target comes to rest.
///
/// A cursor pushed past a neighbouring track asks for a point the route
/// cannot get to, and that is how a bus is drawn: run the cursor beyond the
/// track before, and the new one is held at its clearance. The route that
/// stops short is the search's path to the grid node nearest the target, and
/// a node is where the grid puts it, not where the copper is. Beside a
/// horizontal or vertical track on the same grid the two coincide; beside a
/// diagonal one they cannot, since its clearance edge is √2 times a round
/// number away, and the route's last diagonal ran along the grid up to a
/// step short of the edge with a hop onto it at the end. A route begun off
/// the grid, as the next one along a diagonal is, did the same beside a
/// horizontal track.
///
/// So the end is not left where the grid put it. It is moved along the edge
/// it stopped at to the point of it nearest the cursor, and the route is
/// drawn to that point as it would be to a cursor resting there: by the
/// plain elbow, whose last leg then lies on the edge itself.
extension HorizontalRouteFinder {
    /// `points`, a clear route that stopped short of `target`, ended instead
    /// on the nearest point to `target` along the edge it stopped at
    /// (`slid`), and drawn to it by the plain elbow where one is clear, in
    /// the route's posture or failing that the other.
    ///
    /// Where no elbow is clear the route keeps the way it found and is only
    /// carried on to that point, with any corner that made unnecessary
    /// taken out.
    static func landed(
        _ points: [HorizontalPoint],
        toward target: HorizontalPoint,
        collider: HorizontalRouteCollider,
        diagonalFirst: Bool
    ) -> [HorizontalPoint] {
        guard let start = points.first, let end = points.last, points.count > 1 else { return points }
        let landing = slid(end, toward: target, collider: collider)
        guard landing != start else { return points }

        for posture in [diagonalFirst, !diagonalFirst] {
            let direct = HorizontalRoute45.elbow(from: start, to: landing, diagonalFirst: posture)
            if collider.isClear(direct) {
                return direct
            }
        }
        let carried = landing == end ? points : HorizontalRoute45.simplified(points + [landing])
        return tightened(carried, collider: collider, diagonalFirst: diagonalFirst)
    }

    /// `point`, a clear point, moved along the faces it stands against for as
    /// far as that brings it nearer `target` and stays clear: to the foot of
    /// the perpendicular from `target` onto the face, or to whatever stops it
    /// on the way there. Itself, for a point standing against nothing.
    ///
    /// A face runs in one of the eight directions, so the move is a legal
    /// route segment, and it comes no nearer the face's own copper than the
    /// point already was. Where it is stopped by another face it may go on
    /// along that one, so the move is repeated; each one ends nearer the
    /// target than it began, and a few are as many as corners come together.
    static func slid(
        _ point: HorizontalPoint,
        toward target: HorizontalPoint,
        collider: HorizontalRouteCollider
    ) -> HorizontalPoint {
        var here = point
        for _ in 0..<maximumSlides {
            var best = here
            var bestDistance = distance(here, target)
            for face in collider.facesTouching(here) {
                for turn in [2, -2] {
                    let step = face.turned(by: turn).step
                    // Whole steps along the face to the foot of the
                    // perpendicular: a diagonal step is two units long along
                    // its own direction's unnormalised step.
                    let along = ((target.x - here.x) * step.x + (target.y - here.y) * step.y)
                        / (step.x * step.x + step.y * step.y)
                    let steps = along.rounded()
                    guard steps >= 1 else { continue }
                    let foot = HorizontalPoint(x: here.x + step.x * steps, y: here.y + step.y * steps)
                    guard let reached = clearPrefix(of: [here, foot], collider: collider).last else { continue }
                    let reachedDistance = distance(reached, target)
                    if reachedDistance < bestDistance {
                        best = reached
                        bestDistance = reachedDistance
                    }
                }
            }
            guard best != here else { break }
            here = best
        }
        return here
    }

    private static let maximumSlides = 4
}
