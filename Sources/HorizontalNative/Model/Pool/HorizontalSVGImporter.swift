import Foundation

/// Reads the line art of an SVG as lines and arcs, for a package outline or a
/// decal: paths, rectangles, circles, ellipses, lines, polylines and
/// polygons, through groups, `use` and transforms.
///
/// Horizon draws only straight lines and circular arcs, so a circle or a
/// circular arc stays an arc and every other curve becomes short lines that
/// stay within `tolerance` of it. A filled shape gives its outline. Text,
/// pictures, gradients, clipping and masks are left behind.
enum HorizontalSVGImporter {
    /// Nanometres per CSS pixel, of which there are 96 to the inch.
    static let nanometresPerPixel = 25_400_000.0 / 96.0
    /// How far, in nanometres, a flattened curve may stray from the true one.
    static let tolerance = 2_000.0

    /// The drawing in nanometres, y up, centred on the origin, which is where
    /// a decal is held when it is placed. `fitWidth` makes it that wide
    /// instead of the size the file states.
    static func parse(_ data: Data, fitWidth: Double? = nil) -> HorizontalDXFImport {
        let builder = SVGTreeBuilder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        parser.shouldResolveExternalEntities = false
        // A file cut short still gives the elements that were complete.
        _ = parser.parse()
        guard let root = builder.root, root.name == "svg" else {
            return HorizontalDXFImport()
        }
        var renderer = SVGRenderer(ids: builder.ids, styles: builder.styles)
        renderer.render(root: root)
        return renderer.result.centred(fitWidth: fitWidth)
    }
}

private extension HorizontalDXFImport {
    var points: [HorizontalPoint] {
        var points = lines.flatMap { [$0.0, $0.1] }
        for arc in arcs {
            // The box of the arc's whole circle: a little generous for a
            // short arc, exact for the circles that matter most.
            let radius = ((arc.from.x - arc.center.x) * (arc.from.x - arc.center.x)
                + (arc.from.y - arc.center.y) * (arc.from.y - arc.center.y)).squareRoot()
            if arc.from == arc.to || isHalfCircle(arc, radius: radius) {
                points.append(HorizontalPoint(x: arc.center.x - radius, y: arc.center.y - radius))
                points.append(HorizontalPoint(x: arc.center.x + radius, y: arc.center.y + radius))
            } else {
                points += [arc.from, arc.to]
            }
        }
        return points
    }

    private func isHalfCircle(_ arc: (from: HorizontalPoint, to: HorizontalPoint, center: HorizontalPoint), radius: Double) -> Bool {
        let mid = HorizontalPoint(x: (arc.from.x + arc.to.x) / 2, y: (arc.from.y + arc.to.y) / 2)
        return abs(mid.x - arc.center.x) + abs(mid.y - arc.center.y) < radius * 1e-6
    }

    func centred(fitWidth: Double?) -> HorizontalDXFImport {
        let all = points
        guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(),
              let minY = all.map(\.y).min(), let maxY = all.map(\.y).max() else {
            return self
        }
        var factor = 1.0
        if let fitWidth, fitWidth > 0, maxX > minX {
            factor = fitWidth / (maxX - minX)
        }
        let center = HorizontalPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
        func moved(_ point: HorizontalPoint) -> HorizontalPoint {
            HorizontalPoint(x: (point.x - center.x) * factor, y: (point.y - center.y) * factor)
        }
        var result = HorizontalDXFImport()
        result.lines = lines.map { (moved($0.0), moved($0.1)) }
        result.arcs = arcs.map { (moved($0.from), moved($0.to), moved($0.center)) }
        return result
    }
}

// MARK: - Geometry

/// A 2-D affine map, `x' = a·x + c·y + tx` and `y' = b·x + d·y + ty`.
private struct SVGMatrix {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0, tx = 0.0, ty = 0.0

    static let identity = SVGMatrix()

    func apply(_ point: HorizontalPoint) -> HorizontalPoint {
        HorizontalPoint(x: a * point.x + c * point.y + tx, y: b * point.x + d * point.y + ty)
    }

    /// The map that applies `self` first and `next` after it.
    func then(_ next: SVGMatrix) -> SVGMatrix {
        SVGMatrix(
            a: next.a * a + next.c * b,
            b: next.b * a + next.d * b,
            c: next.a * c + next.c * d,
            d: next.b * c + next.d * d,
            tx: next.a * tx + next.c * ty + next.tx,
            ty: next.b * tx + next.d * ty + next.ty
        )
    }

    var determinant: Double { a * d - b * c }

    /// How much the map enlarges, when it enlarges alike in every direction
    /// and so keeps a circle a circle.
    var uniformScale: Double? {
        let first = (a * a + b * b).squareRoot()
        let second = (c * c + d * d).squareRoot()
        guard first > 0, abs(first - second) < first * 1e-6, abs(a * c + b * d) < first * second * 1e-6 else {
            return nil
        }
        return first
    }

    static func translation(_ x: Double, _ y: Double) -> SVGMatrix {
        SVGMatrix(tx: x, ty: y)
    }

    static func scale(_ x: Double, _ y: Double) -> SVGMatrix {
        SVGMatrix(a: x, d: y)
    }

    /// The matrix of a `transform` attribute. The functions are written
    /// outermost first, so the last one reaches the shape first.
    static func parse(_ text: String?) -> SVGMatrix {
        guard let text else {
            return .identity
        }
        var result = SVGMatrix.identity
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "("), let close = rest[open...].firstIndex(of: ")") {
            let name = String(rest[..<open].filter(\.isLetter))
            var scanner = SVGNumberScanner(String(rest[rest.index(after: open)..<close]))
            let n = scanner.allNumbers()
            rest = rest[rest.index(after: close)...]

            var matrix = SVGMatrix.identity
            switch name {
            case "matrix" where n.count == 6:
                matrix = SVGMatrix(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5])
            case "translate" where !n.isEmpty:
                matrix = .translation(n[0], n.count > 1 ? n[1] : 0)
            case "scale" where !n.isEmpty:
                matrix = .scale(n[0], n.count > 1 ? n[1] : n[0])
            case "rotate" where !n.isEmpty:
                let angle = n[0] * .pi / 180
                let rotation = SVGMatrix(a: cos(angle), b: sin(angle), c: -sin(angle), d: cos(angle))
                matrix = n.count >= 3
                    ? SVGMatrix.translation(-n[1], -n[2]).then(rotation).then(.translation(n[1], n[2]))
                    : rotation
            case "skewX" where !n.isEmpty:
                matrix = SVGMatrix(c: tan(n[0] * .pi / 180))
            case "skewY" where !n.isEmpty:
                matrix = SVGMatrix(b: tan(n[0] * .pi / 180))
            default:
                break
            }
            result = matrix.then(result)
        }
        return result
    }
}

/// Reads the numbers of a path, a point list or a transform, which may be
/// packed with no separator at all: `1.5.5-2` is three numbers.
private struct SVGNumberScanner {
    private let scalars: [Unicode.Scalar]
    private var index = 0

    init(_ text: String) {
        scalars = Array(text.unicodeScalars)
    }

    var isAtEnd: Bool {
        mutating get {
            skipSeparators()
            return index >= scalars.count
        }
    }

    /// What has not been read yet: the unit after a length's number.
    var remainder: String {
        var text = String.UnicodeScalarView()
        text.append(contentsOf: scalars[min(index, scalars.count)...])
        return String(text)
    }

    mutating func peekLetter() -> Character? {
        skipSeparators()
        guard index < scalars.count, CharacterSet.letters.contains(scalars[index]) else {
            return nil
        }
        return Character(scalars[index])
    }

    mutating func letter() -> Character? {
        guard let letter = peekLetter() else {
            return nil
        }
        index += 1
        return letter
    }

    mutating func number() -> Double? {
        skipSeparators()
        var end = index
        func at(_ offset: Int) -> Unicode.Scalar? { offset < scalars.count ? scalars[offset] : nil }
        func isDigit(_ scalar: Unicode.Scalar?) -> Bool { scalar.map { $0.value >= 48 && $0.value <= 57 } ?? false }

        if at(end) == "+" || at(end) == "-" { end += 1 }
        let digitsStart = end
        while isDigit(at(end)) { end += 1 }
        if at(end) == "." {
            end += 1
            while isDigit(at(end)) { end += 1 }
        }
        guard end > digitsStart, !(end == digitsStart + 1 && at(digitsStart) == ".") else {
            return nil
        }
        if at(end) == "e" || at(end) == "E" {
            var exponent = end + 1
            if at(exponent) == "+" || at(exponent) == "-" { exponent += 1 }
            if isDigit(at(exponent)) {
                while isDigit(at(exponent)) { exponent += 1 }
                end = exponent
            }
        }
        var text = String.UnicodeScalarView()
        text.append(contentsOf: scalars[index..<end])
        guard let value = Double(String(text)), value.isFinite else {
            return nil
        }
        index = end
        return value
    }

    /// An arc's flag: a single 0 or 1, which may touch the next number.
    mutating func flag() -> Bool? {
        skipSeparators()
        guard index < scalars.count, scalars[index] == "0" || scalars[index] == "1" else {
            return nil
        }
        defer { index += 1 }
        return scalars[index] == "1"
    }

    mutating func numbers(_ count: Int) -> [Double]? {
        var values: [Double] = []
        for _ in 0..<count {
            guard let value = number() else {
                return nil
            }
            values.append(value)
        }
        return values
    }

    mutating func allNumbers() -> [Double] {
        var values: [Double] = []
        while let value = number() {
            values.append(value)
        }
        return values
    }

    private mutating func skipSeparators() {
        while index < scalars.count,
              scalars[index] == "," || CharacterSet.whitespacesAndNewlines.contains(scalars[index]) {
            index += 1
        }
    }
}

private enum SVGLength {
    /// A length in CSS pixels.
    static func pixels(_ text: String?, percentOf whole: Double? = nil) -> Double? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        var scanner = SVGNumberScanner(text)
        guard let value = scanner.number() else {
            return nil
        }
        switch scanner.remainder.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "pt": return value * 96 / 72
        case "pc": return value * 16
        case "in": return value * 96
        case "mm": return value * 96 / 25.4
        case "cm": return value * 96 / 2.54
        case "em", "rem": return value * 16
        case "%": return whole.map { value / 100 * $0 }
        default: return value
        }
    }
}

// MARK: - The element tree

private final class SVGNode {
    let name: String
    let attributes: [String: String]
    var children: [SVGNode] = []
    var text = ""
    weak var parent: SVGNode?

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }
}

/// The declarations of a `<style>` element, as far as drawing programs write
/// them: selectors made of a tag, classes and an id, with no combinators.
private struct SVGStyles {
    private struct Rule {
        var tag: String?
        var classes: [String] = []
        var id: String?
        var declarations: [String: String] = [:]
        var order = 0

        var specificity: Int { (id == nil ? 0 : 100) + classes.count * 10 + (tag == nil ? 0 : 1) }
    }

    private var rules: [Rule] = []

    mutating func add(css: String) {
        var text = css
        while let open = text.range(of: "/*") {
            let close = text.range(of: "*/", range: open.upperBound..<text.endIndex)?.upperBound ?? text.endIndex
            text.removeSubrange(open.lowerBound..<close)
        }
        for block in text.split(separator: "}") {
            guard let brace = block.firstIndex(of: "{"), !block[..<brace].contains("@") else {
                continue
            }
            let declarations = SVGStyles.declarations(String(block[block.index(after: brace)...]))
            for selector in block[..<brace].split(separator: ",") {
                let selector = selector.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !selector.isEmpty, !selector.contains(where: { " >+~:[".contains($0) }) else {
                    continue
                }
                var rule = Rule(declarations: declarations, order: rules.count)
                var kind: Character = "t"
                var token = ""
                func finish() {
                    guard !token.isEmpty else { return }
                    switch kind {
                    case ".": rule.classes.append(token)
                    case "#": rule.id = token
                    default: if token != "*" { rule.tag = token }
                    }
                }
                for character in selector {
                    if character == "." || character == "#" {
                        finish()
                        kind = character
                        token = ""
                    } else {
                        token.append(character)
                    }
                }
                finish()
                rules.append(rule)
            }
        }
    }

    /// The declarations that apply to an element, the more specific rule and
    /// then the later one winning.
    func declarations(for node: SVGNode) -> [String: String] {
        guard !rules.isEmpty else {
            return [:]
        }
        let classes = node.attributes["class"]?.split(whereSeparator: \.isWhitespace).map(String.init) ?? []
        let id = node.attributes["id"]
        let matching = rules.filter { rule in
            (rule.tag == nil || rule.tag == node.name) && (rule.id == nil || rule.id == id) && rule.classes.allSatisfy(classes.contains)
        }
        var result: [String: String] = [:]
        for rule in matching.sorted(by: { ($0.specificity, $0.order) < ($1.specificity, $1.order) }) {
            result.merge(rule.declarations) { _, new in new }
        }
        return result
    }

    static func declarations(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for declaration in text.split(separator: ";") {
            guard let colon = declaration.firstIndex(of: ":") else {
                continue
            }
            let name = declaration[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = declaration[declaration.index(after: colon)...]
                .replacingOccurrences(of: "!important", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if !name.isEmpty, !value.isEmpty {
                result[name] = value
            }
        }
        return result
    }
}

private final class SVGTreeBuilder: NSObject, XMLParserDelegate {
    var root: SVGNode?
    var ids: [String: SVGNode] = [:]
    var styles = SVGStyles()
    private var open: [SVGNode] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String]
    ) {
        // `svg:rect` is `rect`.
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let node = SVGNode(name: name, attributes: attributes)
        node.parent = open.last
        open.last?.children.append(node)
        if root == nil {
            root = node
        }
        if let id = attributes["id"], ids[id] == nil {
            ids[id] = node
        }
        open.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        if let node = open.popLast(), node.name == "style" {
            styles.add(css: node.text)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        open.last?.text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        open.last?.text += String(decoding: CDATABlock, as: UTF8.self)
    }
}

// MARK: - Rendering

/// What is inherited down the tree and decides whether a shape shows.
private struct SVGPaint {
    var fills = true
    var strokes = false
    var isVisible = true

    mutating func apply(_ properties: [String: String]) {
        if let fill = properties["fill"], fill != "inherit" {
            fills = fill != "none" && fill != "transparent"
        }
        if let stroke = properties["stroke"], stroke != "inherit" {
            strokes = stroke != "none" && stroke != "transparent"
        }
        switch properties["visibility"] {
        case "hidden", "collapse": isVisible = false
        case "visible": isVisible = true
        default: break
        }
    }
}

private struct SVGRenderer {
    let ids: [String: SVGNode]
    let styles: SVGStyles
    var result = HorizontalDXFImport()
    /// The size percentages are of.
    private var viewport = (width: 0.0, height: 0.0)

    /// Elements that draw nothing where they stand: definitions, effects and
    /// what is not line art.
    private static let unrendered: Set<String> = [
        "defs", "symbol", "clipPath", "mask", "pattern", "marker", "linearGradient", "radialGradient",
        "filter", "style", "script", "metadata", "title", "desc", "foreignObject", "image", "text", "namedview",
    ]

    init(ids: [String: SVGNode], styles: SVGStyles) {
        self.ids = ids
        self.styles = styles
    }

    mutating func render(root: SVGNode) {
        var box: (x: Double, y: Double, width: Double, height: Double)?
        if let viewBox = root.attributes["viewBox"] {
            var scanner = SVGNumberScanner(viewBox)
            if let n = scanner.numbers(4), n[2] > 0, n[3] > 0 {
                box = (n[0], n[1], n[2], n[3])
            }
        }
        var width = SVGLength.pixels(root.attributes["width"])
        var height = SVGLength.pixels(root.attributes["height"])

        // User units to pixels: the view box stretched over the stated size.
        var toPixels = SVGMatrix.identity
        if let box {
            if width == nil, let height { width = height * box.width / box.height }
            if height == nil, let width { height = width * box.height / box.width }
            let factor = min((width ?? box.width) / box.width, (height ?? box.height) / box.height)
            toPixels = SVGMatrix.translation(-box.x, -box.y).then(.scale(factor, factor))
            viewport = (box.width, box.height)
        } else {
            viewport = (width ?? 0, height ?? 0)
        }

        // Pixels, y down, to nanometres, y up.
        let scale = HorizontalSVGImporter.nanometresPerPixel
        var paint = SVGPaint()
        guard properties(of: root, paint: &paint) else {
            return
        }
        for child in root.children {
            render(child, transform: toPixels.then(.scale(scale, -scale)), paint: paint, depth: 0)
        }
    }

    /// Applies the element's own properties to `paint`. False when the
    /// element, and so everything in it, is not displayed.
    private func properties(of node: SVGNode, paint: inout SVGPaint) -> Bool {
        var properties: [String: String] = [:]
        for name in ["fill", "stroke", "display", "visibility"] {
            if let value = node.attributes[name] {
                properties[name] = value.trimmingCharacters(in: .whitespaces).lowercased()
            }
        }
        properties.merge(styles.declarations(for: node)) { _, new in new }
        if let inline = node.attributes["style"] {
            properties.merge(SVGStyles.declarations(inline)) { _, new in new }
        }
        if properties["display"] == "none" {
            return false
        }
        paint.apply(properties)
        return true
    }

    private mutating func render(
        _ node: SVGNode,
        transform parentTransform: SVGMatrix,
        paint parentPaint: SVGPaint,
        depth: Int,
        isReferenced: Bool = false
    ) {
        guard depth < 64, isReferenced || !Self.unrendered.contains(node.name) else {
            return
        }
        var paint = parentPaint
        guard properties(of: node, paint: &paint) else {
            return
        }
        let transform = SVGMatrix.parse(node.attributes["transform"]).then(parentTransform)
        func length(_ name: String, of whole: Double) -> Double {
            SVGLength.pixels(node.attributes[name], percentOf: whole) ?? 0
        }
        let shows = paint.isVisible && (paint.fills || paint.strokes)

        switch node.name {
        case "g", "a", "switch", "svg", "symbol":
            var groupTransform = transform
            if node.name == "svg" {
                groupTransform = SVGMatrix.translation(length("x", of: viewport.width), length("y", of: viewport.height)).then(transform)
            }
            for child in node.children {
                render(child, transform: groupTransform, paint: paint, depth: depth + 1)
            }

        case "use":
            guard let reference = node.attributes["href"] ?? node.attributes["xlink:href"],
                  reference.hasPrefix("#"),
                  let target = ids[String(reference.dropFirst())] else {
                return
            }
            // No element may be drawn inside itself.
            var ancestor: SVGNode? = node
            while let current = ancestor {
                if current === target {
                    return
                }
                ancestor = current.parent
            }
            let placed = SVGMatrix.translation(length("x", of: viewport.width), length("y", of: viewport.height)).then(transform)
            render(target, transform: placed, paint: paint, depth: depth + 1, isReferenced: true)

        case "path" where shows:
            var pen = SVGPen(transform: transform)
            pen.draw(pathData: node.attributes["d"] ?? "")
            result.append(pen.result)

        case "rect" where shows:
            let width = length("width", of: viewport.width)
            let height = length("height", of: viewport.height)
            guard width > 0, height > 0 else {
                return
            }
            let x = length("x", of: viewport.width)
            let y = length("y", of: viewport.height)
            // One corner radius given stands for both.
            var rx = SVGLength.pixels(node.attributes["rx"], percentOf: viewport.width)
            var ry = SVGLength.pixels(node.attributes["ry"], percentOf: viewport.height)
            rx = rx ?? ry
            ry = ry ?? rx
            let cornerX = min(max(rx ?? 0, 0), width / 2)
            let cornerY = min(max(ry ?? 0, 0), height / 2)

            var pen = SVGPen(transform: transform)
            if cornerX > 0, cornerY > 0 {
                func corner(_ x: Double, _ y: Double) {
                    pen.arc(to: HorizontalPoint(x: x, y: y), rx: cornerX, ry: cornerY, rotation: 0, largeArc: false, sweep: true)
                }
                pen.move(to: HorizontalPoint(x: x + cornerX, y: y))
                pen.line(to: HorizontalPoint(x: x + width - cornerX, y: y))
                corner(x + width, y + cornerY)
                pen.line(to: HorizontalPoint(x: x + width, y: y + height - cornerY))
                corner(x + width - cornerX, y + height)
                pen.line(to: HorizontalPoint(x: x + cornerX, y: y + height))
                corner(x, y + height - cornerY)
                pen.line(to: HorizontalPoint(x: x, y: y + cornerY))
                corner(x + cornerX, y)
                pen.close()
            } else {
                pen.move(to: HorizontalPoint(x: x, y: y))
                pen.line(to: HorizontalPoint(x: x + width, y: y))
                pen.line(to: HorizontalPoint(x: x + width, y: y + height))
                pen.line(to: HorizontalPoint(x: x, y: y + height))
                pen.close()
            }
            result.append(pen.result)

        case "circle" where shows, "ellipse" where shows:
            let diagonal = (viewport.width * viewport.width + viewport.height * viewport.height).squareRoot() / 2.0.squareRoot()
            let rx = node.name == "circle" ? length("r", of: diagonal) : length("rx", of: viewport.width)
            let ry = node.name == "circle" ? rx : length("ry", of: viewport.height)
            guard rx > 0, ry > 0 else {
                return
            }
            let cx = length("cx", of: viewport.width)
            let cy = length("cy", of: viewport.height)
            // Two half turns, as the path of a circle is written.
            var pen = SVGPen(transform: transform)
            pen.move(to: HorizontalPoint(x: cx + rx, y: cy))
            pen.arc(to: HorizontalPoint(x: cx - rx, y: cy), rx: rx, ry: ry, rotation: 0, largeArc: false, sweep: true)
            pen.arc(to: HorizontalPoint(x: cx + rx, y: cy), rx: rx, ry: ry, rotation: 0, largeArc: false, sweep: true)
            result.append(pen.result)

        case "line" where paint.isVisible && paint.strokes:
            var pen = SVGPen(transform: transform)
            pen.move(to: HorizontalPoint(x: length("x1", of: viewport.width), y: length("y1", of: viewport.height)))
            pen.line(to: HorizontalPoint(x: length("x2", of: viewport.width), y: length("y2", of: viewport.height)))
            result.append(pen.result)

        case "polyline" where shows, "polygon" where shows:
            var scanner = SVGNumberScanner(node.attributes["points"] ?? "")
            let n = scanner.allNumbers()
            guard n.count >= 4 else {
                return
            }
            var pen = SVGPen(transform: transform)
            pen.move(to: HorizontalPoint(x: n[0], y: n[1]))
            for index in stride(from: 2, to: n.count - 1, by: 2) {
                pen.line(to: HorizontalPoint(x: n[index], y: n[index + 1]))
            }
            if node.name == "polygon" {
                pen.close()
            }
            result.append(pen.result)

        default:
            break
        }
    }
}

private extension HorizontalDXFImport {
    mutating func append(_ other: HorizontalDXFImport) {
        lines += other.lines
        arcs += other.arcs
    }
}

// MARK: - Paths

/// Draws path commands, given in the element's own coordinates, as lines and
/// arcs in the drawing's.
private struct SVGPen {
    let transform: SVGMatrix
    var result = HorizontalDXFImport()
    /// The current point and the subpath's first, in the element's coordinates.
    private(set) var point = HorizontalPoint.zero
    private var start = HorizontalPoint.zero

    init(transform: SVGMatrix) {
        self.transform = transform
    }

    mutating func move(to target: HorizontalPoint) {
        point = target
        start = target
    }

    mutating func line(to target: HorizontalPoint) {
        addLine(transform.apply(point), transform.apply(target))
        point = target
    }

    mutating func close() {
        if point != start {
            line(to: start)
        }
    }

    private mutating func addLine(_ from: HorizontalPoint, _ to: HorizontalPoint) {
        // Shorter than a nanometre is no line once the file rounds it.
        guard abs(from.x - to.x) >= 0.5 || abs(from.y - to.y) >= 0.5 else {
            return
        }
        result.lines.append((from, to))
    }

    mutating func cubic(to target: HorizontalPoint, control1: HorizontalPoint, control2: HorizontalPoint) {
        let p0 = transform.apply(point)
        let p1 = transform.apply(control1)
        let p2 = transform.apply(control2)
        let p3 = transform.apply(target)
        // The curve leaves its chord by at most three quarters of the larger
        // second difference of its control points; cut into n pieces, each
        // piece strays by that over n squared.
        func bend(_ a: HorizontalPoint, _ b: HorizontalPoint, _ c: HorizontalPoint) -> Double {
            let x = a.x - 2 * b.x + c.x
            let y = a.y - 2 * b.y + c.y
            return (x * x + y * y).squareRoot()
        }
        let deviation = 0.75 * max(bend(p0, p1, p2), bend(p1, p2, p3))
        let pieces = min(max(Int((deviation / HorizontalSVGImporter.tolerance).squareRoot().rounded(.up)), 1), 200)
        var previous = p0
        for step in 1...pieces {
            let t = Double(step) / Double(pieces)
            let u = 1 - t
            let next = step == pieces ? p3 : HorizontalPoint(
                x: u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x,
                y: u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y
            )
            addLine(previous, next)
            previous = next
        }
        point = target
    }

    mutating func quadratic(to target: HorizontalPoint, control: HorizontalPoint) {
        let control1 = HorizontalPoint(x: point.x + (control.x - point.x) * 2 / 3, y: point.y + (control.y - point.y) * 2 / 3)
        let control2 = HorizontalPoint(x: target.x + (control.x - target.x) * 2 / 3, y: target.y + (control.y - target.y) * 2 / 3)
        cubic(to: target, control1: control1, control2: control2)
    }

    /// An elliptical arc, by the endpoint-to-centre conversion of the SVG
    /// specification. A circular one that the transform keeps circular stays
    /// an arc; any other becomes Béziers of at most a quarter turn each, and
    /// those become lines.
    mutating func arc(to end: HorizontalPoint, rx radiusX: Double, ry radiusY: Double, rotation: Double, largeArc: Bool, sweep: Bool) {
        let begin = point
        guard begin != end else {
            return
        }
        var rx = abs(radiusX)
        var ry = abs(radiusY)
        guard rx > 0, ry > 0 else {
            line(to: end)
            return
        }

        let cosine = cos(rotation)
        let sine = sin(rotation)
        let dx = (begin.x - end.x) / 2
        let dy = (begin.y - end.y) / 2
        let x1 = cosine * dx + sine * dy
        let y1 = -sine * dx + cosine * dy

        // Radii too small to span the chord grow until they do.
        let lambda = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if lambda > 1 {
            rx *= lambda.squareRoot()
            ry *= lambda.squareRoot()
        }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var factor = denominator > 0 ? max(0, numerator / denominator).squareRoot() : 0
        if largeArc == sweep {
            factor = -factor
        }
        let cx1 = factor * rx * y1 / ry
        let cy1 = -factor * ry * x1 / rx
        let center = HorizontalPoint(
            x: cosine * cx1 - sine * cy1 + (begin.x + end.x) / 2,
            y: sine * cx1 + cosine * cy1 + (begin.y + end.y) / 2
        )

        if abs(rx - ry) < rx * 1e-9, transform.uniformScale != nil {
            // Horizon's arc runs counter-clockwise from its first end. The
            // sweep flag gives the turn in the element's coordinates; a
            // transform that mirrors, as the one to y-up does, reverses it.
            let from = transform.apply(begin)
            let to = transform.apply(end)
            let isCounterClockwise = sweep == (transform.determinant > 0)
            result.arcs.append(isCounterClockwise
                ? (from, to, transform.apply(center))
                : (to, from, transform.apply(center)))
            point = end
            return
        }

        let startAngle = atan2((y1 - cy1) / ry, (x1 - cx1) / rx)
        let endAngle = atan2((-y1 - cy1) / ry, (-x1 - cx1) / rx)
        var delta = endAngle - startAngle
        if sweep, delta < 0 { delta += 2 * .pi }
        if !sweep, delta > 0 { delta -= 2 * .pi }

        func onEllipse(_ angle: Double) -> HorizontalPoint {
            let x = rx * cos(angle)
            let y = ry * sin(angle)
            return HorizontalPoint(x: center.x + cosine * x - sine * y, y: center.y + sine * x + cosine * y)
        }
        func tangent(_ angle: Double) -> HorizontalPoint {
            let x = -rx * sin(angle)
            let y = ry * cos(angle)
            return HorizontalPoint(x: cosine * x - sine * y, y: sine * x + cosine * y)
        }
        let pieces = max(1, Int((abs(delta) / (.pi / 2) - 1e-9).rounded(.up)))
        let step = delta / Double(pieces)
        let handle = 4.0 / 3.0 * tan(step / 4)
        for piece in 0..<pieces {
            let a0 = startAngle + step * Double(piece)
            let a1 = a0 + step
            let p0 = onEllipse(a0)
            let p3 = piece == pieces - 1 ? end : onEllipse(a1)
            let t0 = tangent(a0)
            let t1 = tangent(a1)
            cubic(
                to: p3,
                control1: HorizontalPoint(x: p0.x + handle * t0.x, y: p0.y + handle * t0.y),
                control2: HorizontalPoint(x: p3.x - handle * t1.x, y: p3.y - handle * t1.y)
            )
        }
    }

    /// Draws the commands of a `d` attribute. Like a browser, it keeps what
    /// came before the first thing it cannot read.
    mutating func draw(pathData: String) {
        var scanner = SVGNumberScanner(pathData)
        var lastCubicControl: HorizontalPoint?
        var lastQuadraticControl: HorizontalPoint?

        func reflection(of control: HorizontalPoint?, about point: HorizontalPoint) -> HorizontalPoint {
            guard let control else {
                return point
            }
            return HorizontalPoint(x: 2 * point.x - control.x, y: 2 * point.y - control.y)
        }

        while let command = scanner.letter() {
            let isRelative = command.isLowercase
            let kind = command.lowercased()
            var isFirst = true
            repeat {
                let origin = isRelative ? point : .zero
                func at(_ values: [Double], _ index: Int) -> HorizontalPoint {
                    HorizontalPoint(x: origin.x + values[index], y: origin.y + values[index + 1])
                }
                var cubicControl: HorizontalPoint?
                var quadraticControl: HorizontalPoint?

                switch kind {
                case "m":
                    guard let n = scanner.numbers(2) else { return }
                    // Coordinates after the first are lines.
                    if isFirst {
                        move(to: at(n, 0))
                    } else {
                        line(to: at(n, 0))
                    }
                case "l":
                    guard let n = scanner.numbers(2) else { return }
                    line(to: at(n, 0))
                case "h":
                    guard let x = scanner.number() else { return }
                    line(to: HorizontalPoint(x: origin.x + x, y: point.y))
                case "v":
                    guard let y = scanner.number() else { return }
                    line(to: HorizontalPoint(x: point.x, y: origin.y + y))
                case "c":
                    guard let n = scanner.numbers(6) else { return }
                    cubicControl = at(n, 2)
                    cubic(to: at(n, 4), control1: at(n, 0), control2: at(n, 2))
                case "s":
                    guard let n = scanner.numbers(4) else { return }
                    cubicControl = at(n, 0)
                    cubic(to: at(n, 2), control1: reflection(of: lastCubicControl, about: point), control2: at(n, 0))
                case "q":
                    guard let n = scanner.numbers(4) else { return }
                    quadraticControl = at(n, 0)
                    quadratic(to: at(n, 2), control: at(n, 0))
                case "t":
                    guard let n = scanner.numbers(2) else { return }
                    let reflected = reflection(of: lastQuadraticControl, about: point)
                    quadraticControl = reflected
                    quadratic(to: at(n, 0), control: reflected)
                case "a":
                    guard let radii = scanner.numbers(3),
                          let large = scanner.flag(),
                          let sweep = scanner.flag(),
                          let n = scanner.numbers(2) else { return }
                    arc(to: at(n, 0), rx: radii[0], ry: radii[1], rotation: radii[2] * .pi / 180, largeArc: large, sweep: sweep)
                case "z":
                    close()
                    point = start
                default:
                    return
                }

                lastCubicControl = cubicControl
                lastQuadraticControl = quadraticControl
                isFirst = false
                // More numbers with no new letter repeat the command, except
                // after a close, where they are a mistake.
                if kind == "z" {
                    break
                }
            } while !scanner.isAtEnd && scanner.peekLetter() == nil
        }
    }
}
