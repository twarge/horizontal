import Foundation
import HorizontalProjectIO
import HorizontalPlaneClipper

private struct HorizontalBoardPanelLoadResult {
    var panels: [HorizontalBoardPanel]
    var geometry: HorizontalBoardPanelGeometry

    static let empty = HorizontalBoardPanelLoadResult(panels: [], geometry: .empty)
}

private struct HorizontalBoardPanelGeometry {
    var tracks: [HorizontalSegment] = []
    var netTies: [HorizontalSegment] = []
    var lines: [HorizontalSegment] = []
    var arcs: [HorizontalArc] = []
    var connectionLines: [HorizontalSegment] = []
    var airwires: [HorizontalSegment] = []
    var polygons: [HorizontalPolygon] = []
    var planes: [HorizontalPlane] = []
    var keepouts: [HorizontalKeepout] = []
    var dimensions: [HorizontalDimension] = []
    var decals: [HorizontalBoardDecal] = []
    var holes: [HorizontalHole] = []
    var vias: [HorizontalMarker] = []
    var viaHoles: [HorizontalHole] = []
    var packages: [HorizontalPlacement] = []
    var packagePads: [HorizontalPolygon] = []
    var packageHoles: [HorizontalHole] = []
    var packagePolygons: [HorizontalPolygon] = []
    var packageLines: [HorizontalSegment] = []
    var packageArcs: [HorizontalArc] = []
    var packageTexts: [HorizontalText] = []
    var texts: [HorizontalText] = []

    static let empty = HorizontalBoardPanelGeometry()

    mutating func append(_ other: HorizontalBoardPanelGeometry) {
        tracks.append(contentsOf: other.tracks)
        netTies.append(contentsOf: other.netTies)
        lines.append(contentsOf: other.lines)
        arcs.append(contentsOf: other.arcs)
        connectionLines.append(contentsOf: other.connectionLines)
        airwires.append(contentsOf: other.airwires)
        polygons.append(contentsOf: other.polygons)
        planes.append(contentsOf: other.planes)
        keepouts.append(contentsOf: other.keepouts)
        dimensions.append(contentsOf: other.dimensions)
        decals.append(contentsOf: other.decals)
        holes.append(contentsOf: other.holes)
        vias.append(contentsOf: other.vias)
        viaHoles.append(contentsOf: other.viaHoles)
        packages.append(contentsOf: other.packages)
        packagePads.append(contentsOf: other.packagePads)
        packageHoles.append(contentsOf: other.packageHoles)
        packagePolygons.append(contentsOf: other.packagePolygons)
        packageLines.append(contentsOf: other.packageLines)
        packageArcs.append(contentsOf: other.packageArcs)
        packageTexts.append(contentsOf: other.packageTexts)
        texts.append(contentsOf: other.texts)
    }
}

private struct HorizontalExpandedPadstack {
    var json: JSONDictionary
    var parameterSet: JSONDictionary
}

struct HorizontalParameterProgramEvaluator {
    private static let compileCacheLock = NSLock()
    nonisolated(unsafe) private static var compiledProgramCache = [String: [Token]]()
    nonisolated(unsafe) private static var failedProgramCache = Set<String>()

    private enum Argument {
        case int(Int)
        case string(String)
    }

    private struct Command {
        var name: String
        var arguments: [Argument] = []
    }

    private enum Token {
        case int(Int)
        case command(Command)
    }

    static func apply(program: String?, parameters: JSONDictionary, to json: inout JSONDictionary) {
        guard let program, !program.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        guard let tokens = compiledTokens(for: program) else {
            return
        }

        var stack = [Int]()
        func pop() -> Int? {
            guard let value = stack.popLast() else {
                return nil
            }
            return value
        }

        for token in tokens {
            switch token {
            case .int(let value):
                stack.append(value)
            case .command(let command):
                switch command.name {
                case "dump":
                    continue
                case "get-parameter":
                    guard case .string(let key)? = command.arguments.first,
                          let value = intParameter(key, in: parameters) else {
                        return
                    }
                    stack.append(value)
                case "dup":
                    guard let value = pop() else { return }
                    stack.append(value)
                    stack.append(value)
                case "dupc":
                    guard let b = pop(), let a = pop() else { return }
                    stack.append(a)
                    stack.append(b)
                    stack.append(a)
                    stack.append(b)
                case "swap":
                    guard let b = pop(), let a = pop() else { return }
                    stack.append(b)
                    stack.append(a)
                case "chs":
                    guard let value = pop() else { return }
                    stack.append(-value)
                case "+":
                    guard let b = pop(), let a = pop() else { return }
                    stack.append(a + b)
                case "-":
                    guard let b = pop(), let a = pop() else { return }
                    stack.append(a - b)
                case "*":
                    guard let b = pop(), let a = pop() else { return }
                    stack.append(a * b)
                case "/":
                    guard let b = pop(), let a = pop(), b != 0 else { return }
                    stack.append(a / b)
                case "+xy":
                    guard let c = pop(), let b = pop(), let a = pop() else { return }
                    stack.append(a + c)
                    stack.append(b + c)
                case "-xy":
                    guard let c = pop(), let b = pop(), let a = pop() else { return }
                    stack.append(a - c)
                    stack.append(b - c)
                case "set-shape":
                    guard let pclass = stringArgument(command, at: 0),
                          let form = stringArgument(command, at: 1) else { return }
                    switch form {
                    case "rectangle", "obround":
                        guard let height = pop(), let width = pop() else { return }
                        setShapes(parameterClass: pclass, form: form, params: [width, height], in: &json)
                    case "circle":
                        guard let diameter = pop() else { return }
                        setShapes(parameterClass: pclass, form: form, params: [diameter], in: &json)
                    case "position":
                        guard let y = pop(), let x = pop() else { return }
                        setShapePositions(parameterClass: pclass, x: x, y: y, in: &json)
                    default:
                        return
                    }
                case "set-hole":
                    guard let pclass = stringArgument(command, at: 0),
                          let shape = stringArgument(command, at: 1) else { return }
                    switch shape {
                    case "round":
                        guard let diameter = pop() else { return }
                        setHoles(parameterClass: pclass, shape: shape, diameter: diameter, length: nil, in: &json)
                    case "slot":
                        guard let length = pop(), let diameter = pop() else { return }
                        setHoles(parameterClass: pclass, shape: shape, diameter: diameter, length: length, in: &json)
                    case "position":
                        guard let y = pop(), let x = pop() else { return }
                        setHolePositions(parameterClass: pclass, x: x, y: y, in: &json)
                    default:
                        return
                    }
                case "set-polygon":
                    guard let pclass = stringArgument(command, at: 0),
                          let shape = stringArgument(command, at: 1),
                          let x0 = intArgument(command, at: 2),
                          let y0 = intArgument(command, at: 3) else { return }
                    switch shape {
                    case "rectangle":
                        guard let height = pop(), let width = pop() else { return }
                        setPolygons(parameterClass: pclass, vertices: rectangleVertices(width: width, height: height, x0: x0, y0: y0), in: &json)
                    case "circle":
                        guard let diameter = pop() else { return }
                        setPolygons(parameterClass: pclass, vertices: circleVertices(diameter: diameter, x0: x0, y0: y0), in: &json)
                    default:
                        return
                    }
                case "set-polygon-vertices":
                    guard let pclass = stringArgument(command, at: 0),
                          let count = intArgument(command, at: 1),
                          count > 0,
                          stack.count >= count * 2 else { return }
                    var vertices = [(Int, Int)]()
                    vertices.reserveCapacity(count)
                    for _ in 0..<count {
                        guard let y = pop(), let x = pop() else { return }
                        vertices.append((x, y))
                    }
                    setPolygons(parameterClass: pclass, vertices: vertices, in: &json)
                case "expand-polygon":
                    // <expand> on the stack; <pclass> then coordinate pairs as
                    // command args. Build the polygon, miter-offset it by
                    // `expand`, and replace the matching class's vertices.
                    // Reference: parameter/program_polygon.cpp:98.
                    guard let pclass = stringArgument(command, at: 0),
                          let expand = pop() else { return }
                    var pathPoints = [(Int, Int)]()
                    var argIndex = 1
                    while let x = intArgument(command, at: argIndex),
                          let y = intArgument(command, at: argIndex + 1) {
                        pathPoints.append((x, y))
                        argIndex += 2
                    }
                    guard pathPoints.count >= 3,
                          let expanded = expandPolygon(pathPoints, by: expand) else { return }
                    setPolygons(parameterClass: pclass, vertices: expanded, in: &json)
                default:
                    return
                }
            }
        }
    }

    private static func compiledTokens(for program: String) -> [Token]? {
        compileCacheLock.lock()
        if let cached = compiledProgramCache[program] {
            compileCacheLock.unlock()
            return cached
        }
        if failedProgramCache.contains(program) {
            compileCacheLock.unlock()
            return nil
        }
        compileCacheLock.unlock()

        guard let compiled = compile(program) else {
            compileCacheLock.lock()
            failedProgramCache.insert(program)
            compileCacheLock.unlock()
            return nil
        }

        compileCacheLock.lock()
        compiledProgramCache[program] = compiled
        compileCacheLock.unlock()
        return compiled
    }

    private static func compile(_ program: String) -> [Token]? {
        let rawTokens = program.split { $0.isWhitespace }.map(String.init)
        var tokens = [Token]()
        var argumentMode = false

        for rawToken in rawTokens {
            if rawToken == "[" {
                guard !argumentMode, !tokens.isEmpty else {
                    return nil
                }
                argumentMode = true
                continue
            }
            if rawToken == "]" {
                guard argumentMode else {
                    return nil
                }
                argumentMode = false
                continue
            }

            if argumentMode {
                guard !tokens.isEmpty else {
                    return nil
                }
                let argument: Argument
                if let value = integerToken(rawToken) ?? dimensionToken(rawToken) {
                    argument = .int(value)
                } else if isStringToken(rawToken) || isUUIDToken(rawToken) {
                    argument = .string(rawToken)
                } else {
                    return nil
                }
                guard case .command(var command) = tokens[tokens.count - 1] else {
                    return nil
                }
                command.arguments.append(argument)
                tokens[tokens.count - 1] = .command(command)
            } else if let value = dimensionToken(rawToken) ?? integerToken(rawToken) {
                tokens.append(.int(value))
            } else if isCommandToken(rawToken) {
                tokens.append(.command(Command(name: rawToken)))
            } else {
                return nil
            }
        }

        return argumentMode ? nil : tokens
    }

    private static func integerToken(_ token: String) -> Int? {
        guard wholeMatch(token, #"^[+-]?\d+$"#) else {
            return nil
        }
        return Int(token)
    }

    private static func dimensionToken(_ token: String) -> Int? {
        guard wholeMatch(token, #"^[+-]?(?:\d*\.)?\d+mm$"#) else {
            return nil
        }
        return Double(token.dropLast(2)).map { Int(($0 * 1_000_000.0).rounded()) }
    }

    private static func isStringToken(_ token: String) -> Bool {
        wholeMatch(token, #"^[a-z][a-z-_0-9]*$"#)
    }

    private static func isCommandToken(_ token: String) -> Bool {
        isStringToken(token) || wholeMatch(token, #"^[+\-/*][a-z]*$"#)
    }

    private static func isUUIDToken(_ token: String) -> Bool {
        wholeMatch(token, #"^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"#)
    }

    private static func wholeMatch(_ token: String, _ pattern: String) -> Bool {
        token.range(of: pattern, options: .regularExpression) == token.startIndex..<token.endIndex
    }

    private static func intParameter(_ key: String, in parameters: JSONDictionary) -> Int? {
        parameters.int(key) ?? parameters.double(key).map { Int($0.rounded()) }
    }

    private static func stringArgument(_ command: Command, at index: Int) -> String? {
        guard command.arguments.indices.contains(index),
              case .string(let value) = command.arguments[index] else {
            return nil
        }
        return value
    }

    private static func intArgument(_ command: Command, at index: Int) -> Int? {
        guard command.arguments.indices.contains(index),
              case .int(let value) = command.arguments[index] else {
            return nil
        }
        return value
    }

    private static func setShapes(parameterClass: String, form: String, params: [Int], in json: inout JSONDictionary) {
        mutateMap("shapes", parameterClass: parameterClass, in: &json) { shape in
            shape["form"] = form
            shape["params"] = params
        }
    }

    private static func setShapePositions(parameterClass: String, x: Int, y: Int, in json: inout JSONDictionary) {
        mutateMap("shapes", parameterClass: parameterClass, in: &json) { shape in
            var placement = shape["placement"] as? JSONDictionary ?? [:]
            placement["shift"] = [x, y]
            shape["placement"] = placement
        }
    }

    private static func setHoles(parameterClass: String, shape: String, diameter: Int, length: Int?, in json: inout JSONDictionary) {
        mutateMap("holes", parameterClass: parameterClass, in: &json) { hole in
            hole["shape"] = shape
            hole["diameter"] = diameter
            if let length {
                hole["length"] = length
            }
        }
    }

    private static func setHolePositions(parameterClass: String, x: Int, y: Int, in json: inout JSONDictionary) {
        mutateMap("holes", parameterClass: parameterClass, in: &json) { hole in
            var placement = hole["placement"] as? JSONDictionary ?? [:]
            placement["shift"] = [x, y]
            hole["placement"] = placement
        }
    }

    /// `expandPolygon` for callers outside the evaluator (the silkscreen
    /// generator): a miter offset of one closed contour, nil when Clipper
    /// cannot return exactly one contour.
    static func offsetContour(_ points: [HorizontalPoint], by delta: Double) -> [HorizontalPoint]? {
        expandPolygon(points.map { (Int($0.x.rounded()), Int($0.y.rounded())) }, by: Int(delta.rounded()))?
            .map { HorizontalPoint(x: Double($0.0), y: Double($0.1)) }
    }

    /// Miter-offsets a closed polygon by `delta` nanometers via Clipper,
    /// returning the single resulting contour, or nil if the offset collapses or
    /// splits the polygon (mirroring the expand-polygon "expand error").
    private static func expandPolygon(_ points: [(Int, Int)], by delta: Int) -> [(Int, Int)]? {
        let input = points.map { HorizontalClipperPoint(x: Double($0.0), y: Double($0.1)) }
        let result = input.withUnsafeBufferPointer { buffer in
            HorizontalClipperOffsetPolygon(buffer.baseAddress, Int32(buffer.count), Double(delta), 2 /* jtMiter */)
        }
        defer { HorizontalClipperFreePath(result) }
        guard let pts = result.points, result.count >= 3 else { return nil }
        return (0..<Int(result.count)).map { index in
            (Int(pts[index].x.rounded()), Int(pts[index].y.rounded()))
        }
    }

    private static func setPolygons(parameterClass: String, vertices: [(Int, Int)], in json: inout JSONDictionary) {
        mutateMap("polygons", parameterClass: parameterClass, in: &json) { polygon in
            polygon["vertices"] = vertices.map { x, y in
                [
                    "position": [x, y],
                    "type": "line",
                    "arc_center": [0, 0],
                    "arc_reverse": false
                ] as JSONDictionary
            }
        }
    }

    private static func mutateMap(
        _ key: String,
        parameterClass: String,
        in json: inout JSONDictionary,
        _ mutate: (inout JSONDictionary) -> Void
    ) {
        var map = json[key] as? [String: Any] ?? [:]
        for itemKey in map.keys {
            guard var item = map[itemKey] as? JSONDictionary,
                  item.string("parameter_class") == parameterClass else {
                continue
            }
            mutate(&item)
            map[itemKey] = item
        }
        json[key] = map
    }

    private static func rectangleVertices(width: Int, height: Int, x0: Int, y0: Int) -> [(Int, Int)] {
        [
            (x0 - width / 2, y0 - height / 2),
            (x0 - width / 2, y0 + height / 2),
            (x0 + width / 2, y0 + height / 2),
            (x0 + width / 2, y0 - height / 2)
        ]
    }

    private static func circleVertices(diameter: Int, x0: Int, y0: Int, precision: Int = 48) -> [(Int, Int)] {
        let radius = Double(diameter) / 2
        return (0..<precision).map { index in
            let angle = Double(index) / Double(precision) * Double.pi * 2
            return (
                x0 + Int((cos(angle) * radius).rounded()),
                y0 + Int((sin(angle) * radius).rounded())
            )
        }
    }
}

struct HorizontalBoard {
    var url: URL
    var uuid: String
    var name: String
    var grid: HorizontalGridSettings
    var colors: HorizontalBoardColors
    var stackupLayers: [HorizontalBoardStackupLayer]
    var userLayers: [HorizontalBoardUserLayer]
    var junctions: [String: HorizontalPoint]
    var junctionNetIDs: [String: String]
    /// The nets by id, each with its name and the class it is in. The rules
    /// match by them (`HorizontalRuleMatch`), so a change here is a change to
    /// what the rules give: they are handed the nets as they now are, and a
    /// net put in another class is looked up in that class from then on.
    /// Held apart, the rules kept the classes the board loaded with, and a
    /// track whose net changed class kept the old class's width.
    var netDetails: [String: HorizontalNetDetails] {
        didSet { rules.netDetails = netDetails }
    }
    var rules: HorizontalBoardRules = .empty
    var tracks: [HorizontalSegment]
    var netTies: [HorizontalSegment]
    var lines: [HorizontalSegment]
    var arcs: [HorizontalArc]
    var connectionLines: [HorizontalSegment]
    var airwires: [HorizontalSegment]
    var polygons: [HorizontalPolygon]
    /// Polygon ids the editor has explicitly removed (e.g. converted to a line
    /// loop). `patchPolygons` preserves unknown source entries, so it can't infer
    /// deletion from absence; this set tells it which keys to drop. Transient edit
    /// state — empty after a save+reload (the entry is gone from disk).
    var removedPolygonIDs: Set<String> = []
    /// Dimension ids the editor has explicitly removed, for the same reason
    /// and with the same lifetime as `removedPolygonIDs`.
    var removedDimensionIDs: Set<String> = []
    /// Via ids the editor has removed (deleted, or taken off by a route that
    /// replaces them), for the same reason and with the same lifetime as
    /// `removedPolygonIDs`: `patchVias` keeps entries the model lacks.
    var removedViaIDs: Set<String> = []
    /// Plane ids the editor has removed (Delete Plane, or a selected plane
    /// deleted), for the same reason and with the same lifetime as
    /// `removedPolygonIDs`: `patchPlanes` keeps entries the model lacks.
    var removedPlaneIDs: Set<String> = []
    /// Board hole and keepout ids the editor has removed, for the same reason
    /// and with the same lifetime as `removedPolygonIDs`: `patchHoles` and
    /// `patchKeepouts` keep entries the model lacks.
    var removedHoleIDs: Set<String> = []
    var removedKeepoutIDs: Set<String> = []
    /// Board decal ids the editor has removed, for the same reason: a decal
    /// whose pool item could not be read is never loaded, and `patchDecals`
    /// keeps it.
    var removedDecalIDs: Set<String> = []
    /// The texts a smashed package names, by package id, that the file has
    /// and the load drew none of: its part or pool package could not be read,
    /// or the text draws nothing. The writer keeps them as the file has them
    /// while the package is smashed, so a save never drops smashed silk the
    /// board never had. Every other smashed text is in `packageTexts`, and
    /// one taken out of it (deleted) leaves the file.
    var unloadedSmashTextIDs: [String: [String]] = [:]
    var planes: [HorizontalPlane]
    /// Clear All Planes emptied the fills, and they stay empty until Update
    /// All Planes pours them again: no pour follows an edit meanwhile
    /// (`clearPlaneFills`). Transient: a board read from its files has the
    /// fills they hold.
    var planeFillsCleared = false
    var keepouts: [HorizontalKeepout]
    var dimensions: [HorizontalDimension]
    var decals: [HorizontalBoardDecal]
    var holes: [HorizontalHole]
    var vias: [HorizontalMarker]
    var viaHoles: [HorizontalHole]
    /// Padstack + default geometry for vias the track tool creates. Nil when
    /// the board has no via definition and no existing via to source one from.
    var viaTemplate: HorizontalBoardViaTemplate? = nil
    /// The padstack a default via rule takes on this board: the project
    /// pool's `default_via`, tented, else the tented via Horizontal ships
    /// (`HorizontalProjectArchive.defaultViaPadstack`). The Rules editor gives a
    /// new via rule it, and a board whose rules say nothing about vias is given
    /// a rule with it when it loads.
    var defaultViaPadstackID = HorizontalProjectArchive.defaultViaPadstack(poolDefaultVia: nil)
    /// Named via definitions from the board rules, offered by the via
    /// inspector's Definition picker. Sorted by name.
    var viaDefinitions: [HorizontalViaDefinition] = []
    /// The rules' `via_solder_mask_expansion`, kept so the inspector's live
    /// padstack switch can re-derive mask openings the same way the parse did.
    var ruleViaMaskExpansion: Double = 100_000
    var packages: [HorizontalPlacement]
    var packagePads: [HorizontalPolygon]
    /// Pad path ("package_uuid/pad_uuid", normalized) → pad center, retained
    /// from parse so interactively drawn tracks can end in a direct pad
    /// connection and the applicator can reverse-map that endpoint to the
    /// `{"pad": path}` reference Track::Connection::serialize emits.
    /// Kept in sync by the package move/mirror/rotate editing paths.
    var packagePadPositions: [String: HorizontalPoint] = [:]
    var packageHoles: [HorizontalHole]
    var packagePolygons: [HorizontalPolygon]
    var packageLines: [HorizontalSegment]
    var packageArcs: [HorizontalArc]
    var packageTexts: [HorizontalText]
    var texts: [HorizontalText]
    /// What `$key` in a text stands for here: the block's title-block values,
    /// project_title, rev and the rest. A package's texts add its
    /// component's (`textVariables(forTextID:)`).
    var textVariables = HorizontalTextVariables()
    var boardPanels: [HorizontalBoardPanel]
    var placeableObjects: [HorizontalUnplacedObject] = []
    var unplacedObjects: [HorizontalUnplacedObject] = []
    /// The board rules' `parameters` (courtyard expansion, mask expansions…)
    /// as loaded, for baking a package placed after the load.
    var ruleParameters: [String: Int] = [:]
    /// What the rules checks read of the block and the file that the board
    /// doesn't draw: partless components, net ties, height restrictions.
    var checkFacts = HorizontalBoardCheckFacts()
    var physicalBounds: HorizontalRect
    var bounds: HorizontalRect
    /// Package editor only: the package's pads as editable objects. Their
    /// rendered copper lives in `packagePads`/`packageHoles` under the
    /// `poolItemID` prefix and is re-baked per pad after an edit.
    var pads: [HorizontalPad] = []
    /// Padstack editor only: the padstack's shapes as editable objects, baked
    /// into `packagePads` under `pad/<padstack uuid>/shape/<shape uuid>/…`.
    var padstackShapes: [HorizontalPadstackShape] = []
    /// The pool item a package/padstack/decal editor board stands for; used as
    /// the board-package id of every baked pad.
    var poolItemID: String? = nil
    /// The package's own `parameter_set`, folded into every pad bake the way a
    /// board's rules would be.
    var poolParameterSet: [String: Int] = [:]

    static func load(
        from url: URL,
        blockURL: URL?,
        planesURL: URL?,
        poolURL: URL?,
        visitedProjectURLs: Set<URL> = [],
        flattenedBlock: JSONDictionary? = nil,
        diagnostics: inout [HorizontalDiagnostic]
    ) throws -> HorizontalBoard {
        let json = try BoardLoadTimer.measure("HorizontalBoard.load — parse board.json") {
            try JSONHelper.loadDictionary(from: url)
        }
        let grid = HorizontalGridSettings.load(from: json, fileURL: url, defaultGrid: .boardDefault)
        let colors = parseBoardColors(from: json.dictionary("colors"))
        let stackupLayers = parseStackupLayers(from: json.dictionaryMap("stackup"))
        let userLayers = parseUserLayers(from: json.dictionaryMap("user_layers"))
        let junctions = parseJunctions(from: json)
        let junctionNetIDs = parseJunctionNetIDs(from: json)
        let packageMap = json.dictionaryMap("packages")
        // A hierarchical design's board is the flattened block's, as
        // Horizon's: every instance's components and nets are on it.
        let blockMetadata = flattenedBlock.map { parseBlockMetadata(from: $0, poolURL: poolURL) }
            ?? loadBlockMetadata(from: blockURL, poolURL: poolURL, diagnostics: &diagnostics)
        let ownPackages = BoardLoadTimer.measure("HorizontalBoard.load — parse placements") {
            parsePlacements(
                from: packageMap,
                componentInfo: blockMetadata.components,
                poolURL: poolURL
            )
        }
        let packagePositions = Dictionary(uniqueKeysWithValues: ownPackages.map { (normalizedID($0.id), $0.position) })
        let nInnerLayers = json.int("n_inner_layers") ?? 0
        let boardTexts = json.dictionaryMap("texts")
        let boardParameterSet = boardRuleParameterSet(from: json.dictionary("rules"))
        let boardRules = HorizontalBoardRules(rules: json.dictionary("rules"), netDetails: blockMetadata.netDetails)
        let packageGeometry = BoardLoadTimer.measure("HorizontalBoard.load — parsePackageGeometry") {
            parsePackageGeometry(
                from: packageMap,
                poolURL: poolURL,
                componentInfo: blockMetadata.components,
                boardTexts: boardTexts,
                titleValues: blockMetadata.titleValues,
                nInnerLayers: nInnerLayers,
                boardParameterSet: boardParameterSet,
                diagnostics: &diagnostics
            )
        }
        var ownTracks = parseBoardTracks(
            from: json.dictionaryMap("tracks"),
            junctions: junctions,
            packagePositions: packagePositions,
            packagePadPositions: packageGeometry.padPositions,
            packagePadNetIDs: packageGeometry.padNetIDs,
            stackedPads: HorizontalStackedPadEnds(pads: packageGeometry.pads, padPositions: packageGeometry.padPositions)
        )
        let ownNetTies = parseBoardNetTies(
            from: json.dictionaryMap("net_ties"),
            junctions: junctions,
            junctionNetIDs: junctionNetIDs,
            blockNetTies: blockMetadata.netTies
        )
        let ownLines = parseBoardLines(
            from: json.dictionaryMap("lines"),
            junctions: junctions
        )
        let ownArcs = parseBoardArcs(
            from: json.dictionaryMap("arcs"),
            junctions: junctions
        )
        let ownConnectionLines = parseConnectionLines(
            from: json.dictionaryMap("connection_lines"),
            junctions: junctions,
            junctionNetIDs: junctionNetIDs,
            packagePositions: packagePositions,
            packagePadPositions: packageGeometry.padPositions,
            packagePadNetIDs: packageGeometry.padNetIDs
        )
        let ownDimensions = parseDimensions(from: json.dictionaryMap("dimensions"))
        let ownDecals = parseBoardDecals(
            from: json.dictionaryMap("decals"),
            poolURL: poolURL,
            nInnerLayers: nInnerLayers,
            diagnostics: &diagnostics
        )
        let allPolygons = parsePolygons(from: json.dictionaryMap("polygons"))
        let polygonsByID = Dictionary(uniqueKeysWithValues: allPolygons.map { (normalizedID($0.id), $0) })
        let ownPlanes = BoardLoadTimer.measure("HorizontalBoard.load — parsePlanes") {
            parsePlanes(
                from: json.dictionaryMap("planes"),
                polygonsByID: polygonsByID,
                planesURL: planesURL,
                blockNetIDs: blockMetadata.isLoaded ? Set(blockMetadata.netDetails.keys) : nil,
                diagnostics: &diagnostics
            )
        }
        let ownKeepouts = parseKeepouts(
            from: json.dictionaryMap("keepouts"),
            polygonsByID: polygonsByID,
            diagnostics: &diagnostics
        )
        let planePolygonIDs = Set(ownPlanes.map { normalizedID($0.polygonID) })
        let keepoutPolygonIDs = Set(ownKeepouts.map { normalizedID($0.polygonID) })
        let ownPolygons = allPolygons.filter {
            !planePolygonIDs.contains(normalizedID($0.id))
                && !keepoutPolygonIDs.contains(normalizedID($0.id))
        }
        let ownHoles = parseBoardHoles(from: json.dictionaryMap("holes"), poolURL: poolURL)
        let viaDefinitions = parseViaDefinitions(from: json.dictionary("rules"))
        let viaTemplate = parseViaTemplate(
            viasMap: json.dictionaryMap("vias"),
            viaDefinitions: viaDefinitions
        )
        let viaPadstackDefaults = viaPadstackDefaults(for: json.dictionaryMap("vias"), poolURL: poolURL)
        var ownVias = parseVias(
            from: json.dictionaryMap("vias"),
            junctions: junctions,
            viaDefinitions: viaDefinitions,
            padstackDefaults: viaPadstackDefaults,
            nInnerLayers: nInnerLayers,
            poolURL: poolURL,
            boardParameterSet: boardParameterSet
        )
        var ownViaHoles = parseViaHoles(
            from: json.dictionaryMap("vias"),
            junctions: junctions,
            viaDefinitions: viaDefinitions,
            padstackDefaults: viaPadstackDefaults
        )
        let boardConnectivity = BoardLoadTimer.measure("HorizontalBoard.load — resolveBoardConnectivity") {
            resolveBoardConnectivity(
                tracks: ownTracks,
                vias: ownVias,
                viaHoles: ownViaHoles,
                packagePads: packageGeometry.pads,
                packagePadPositions: packageGeometry.padPositions,
                copperLayers: boardCopperLayers(tracks: ownTracks, pads: packageGeometry.pads),
                anchors: boardNetAnchors(
                    packagePadPositions: packageGeometry.padPositions,
                    packagePadNetIDs: packageGeometry.padNetIDs,
                    packagePads: packageGeometry.pads,
                    packageHoles: packageGeometry.holes,
                    copperLayers: boardCopperLayers(tracks: ownTracks, pads: packageGeometry.pads)
                ),
                junctions: junctions,
                netTies: ownNetTies,
                heldPoints: ownLines.flatMap { [$0.from, $0.to] } + ownArcs.flatMap { [$0.from, $0.to, $0.center] }
            )
        }
        ownTracks = boardConnectivity.tracks
        ownVias = boardConnectivity.vias
        ownViaHoles = boardConnectivity.viaHoles
        let ownAirwires = BoardLoadTimer.measure("HorizontalBoard.load — generateAirwires") {
            generateAirwires(
                junctions: junctions,
                junctionNetIDs: boardConnectivity.junctionNetIDs,
                packagePadPositions: packageGeometry.padPositions,
                packagePadNetIDs: packageGeometry.padNetIDs,
                packagePadLayers: padLayers(from: packageGeometry.pads),
                tracks: ownTracks,
                netTies: ownNetTies,
                vias: ownVias,
                planes: ownPlanes
            )
        }
        let linkedPackageTextIDs = packageTextIDs(from: packageMap)
        let ownTexts = parseTexts(
            from: boardTexts,
            excluding: linkedPackageTextIDs,
            context: BoardTextContext(titleValues: blockMetadata.titleValues)
        )
        let boardPanelResult = loadBoardPanels(
            from: json.dictionaryMap("board_panels"),
            includedBoards: json.dictionaryMap("included_boards"),
            baseURL: url.deletingLastPathComponent(),
            visitedProjectURLs: visitedProjectURLs,
            diagnostics: &diagnostics
        )
        let panelGeometry = boardPanelResult.geometry
        let packages = ownPackages + panelGeometry.packages
        let tracks = ownTracks + panelGeometry.tracks
        let netTies = ownNetTies + panelGeometry.netTies
        let lines = ownLines + panelGeometry.lines
        let arcs = ownArcs + panelGeometry.arcs
        let connectionLines = ownConnectionLines + panelGeometry.connectionLines
        let airwires = ownAirwires + panelGeometry.airwires
        let polygons = ownPolygons + panelGeometry.polygons
        let planes = ownPlanes + panelGeometry.planes
        let keepouts = ownKeepouts + packageGeometry.keepouts + panelGeometry.keepouts
        let dimensions = ownDimensions + panelGeometry.dimensions
        let decals = ownDecals + panelGeometry.decals
        let holes = ownHoles + panelGeometry.holes
        let vias = ownVias + panelGeometry.vias
        let viaHoles = ownViaHoles + panelGeometry.viaHoles
        let packagePads = packageGeometry.pads + panelGeometry.packagePads
        let packageHoles = packageGeometry.holes + panelGeometry.packageHoles
        let packagePolygons = packageGeometry.polygons + panelGeometry.packagePolygons
        let packageLines = packageGeometry.lines + panelGeometry.packageLines
        let packageArcs = packageGeometry.arcs + panelGeometry.packageArcs
        let packageTexts = packageGeometry.texts + panelGeometry.packageTexts
        let texts = ownTexts + panelGeometry.texts

        var points = [HorizontalPoint]()
        points.append(contentsOf: junctions.values)
        points.append(contentsOf: packages.map(\.position))
        points.append(contentsOf: texts.flatMap(\.renderBoundsPoints))
        points.append(contentsOf: holes.flatMap(\.boundsPoints))
        points.append(contentsOf: vias.flatMap(\.boundsPoints))
        points.append(contentsOf: viaHoles.flatMap(\.boundsPoints))
        points.append(contentsOf: tracks.flatMap(\.pathPoints))
        points.append(contentsOf: connectionLines.flatMap { [$0.from, $0.to] })
        points.append(contentsOf: airwires.flatMap { [$0.from, $0.to] })
        points.append(contentsOf: netTies.flatMap { [$0.from, $0.to] })
        points.append(contentsOf: arcs.flatMap { $0.polyline(precision: 24) })
        points.append(contentsOf: polygons.flatMap { $0.renderVertices(arcPrecision: 24) })
        points.append(contentsOf: planes.flatMap(\.points))
        points.append(contentsOf: keepouts.flatMap(\.points))
        points.append(contentsOf: dimensions.flatMap(\.points))
        points.append(contentsOf: decals.flatMap(\.points))
        points.append(contentsOf: packagePads.flatMap { $0.renderVertices(arcPrecision: 24) })
        points.append(contentsOf: packagePolygons.flatMap { $0.renderVertices(arcPrecision: 24) })
        points.append(contentsOf: packageLines.flatMap { [$0.from, $0.to] })
        points.append(contentsOf: packageArcs.flatMap { $0.polyline(precision: 24) })
        points.append(contentsOf: packageTexts.flatMap(\.renderBoundsPoints))
        points.append(contentsOf: packageHoles.flatMap(\.boundsPoints))
        let physicalPoints = boardPhysicalBoundsPoints(
            lines: lines,
            arcs: arcs,
            polygons: polygons,
            panels: boardPanelResult.panels
        )
        let physicalBounds = HorizontalRect(points: physicalPoints.isEmpty ? points : physicalPoints)
        let placeableObjects = boardPlaceableObjects(componentInfo: blockMetadata.components)

        var loadedBoard = HorizontalBoard(
            url: url,
            uuid: json.string("uuid") ?? "unknown-board",
            name: json.string("name") ?? url.deletingPathExtension().lastPathComponent,
            grid: grid,
            colors: colors,
            stackupLayers: stackupLayers,
            userLayers: userLayers,
            junctions: junctions,
            // Every junction is on the net its copper gives it, as Horizon's
            // `Board::propagate_nets` puts it: the file stores none, and one
            // Horizontal once cached there is no more than a stale guess.
            // Planes anchor on a junction only on its layer range, so a
            // junction's net no longer pours a fragment a layer it isn't on.
            junctionNetIDs: boardConnectivity.junctionNetIDs,
            netDetails: blockMetadata.netDetails,
            rules: boardRules,
            tracks: tracks,
            netTies: netTies,
            lines: lines,
            arcs: arcs,
            connectionLines: connectionLines,
            airwires: airwires,
            polygons: polygons,
            planes: planes,
            keepouts: keepouts,
            dimensions: dimensions,
            decals: decals,
            holes: holes,
            vias: vias,
            viaHoles: viaHoles,
            viaTemplate: viaTemplate,
            viaDefinitions: viaDefinitionModels(from: viaDefinitions),
            ruleViaMaskExpansion: boardParameterSet.double("via_solder_mask_expansion") ?? 100_000,
            packages: packages,
            packagePads: packagePads,
            packagePadPositions: packageGeometry.padPositions,
            packageHoles: packageHoles,
            packagePolygons: packagePolygons,
            packageLines: packageLines,
            packageArcs: packageArcs,
            packageTexts: packageTexts,
            texts: texts,
            boardPanels: boardPanelResult.panels,
            placeableObjects: placeableObjects,
            unplacedObjects: unplacedBoardObjects(
                placeableObjects: placeableObjects,
                placedPackages: packages
            ),
            physicalBounds: physicalBounds,
            bounds: HorizontalRect(points: points).padded().orEmptyContentCanvasRegion()
        )
        loadedBoard.unloadedSmashTextIDs = unloadedSmashTextIDs(
            packages: packageMap,
            boardTexts: boardTexts,
            drawn: packageGeometry.texts
        )
        loadedBoard.textVariables = .project(blockMetadata.titleValues)
        loadedBoard.checkFacts = HorizontalBoardCheckFacts(
            componentsWithoutPart: blockMetadata.components
                .filter { $0.value.partID == nil }
                .map { .init(id: $0.key, label: nonEmpty($0.value.displayLabel) ?? String($0.key.prefix(8))) }
                .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending },
            blockNetTies: blockMetadata.netTies,
            netTieBlockIDs: json.dictionaryMap("net_ties").reduce(into: [String: String]()) { result, item in
                if let tie = item.value.string("net_tie") {
                    result[normalizedID(item.key)] = normalizedID(tie)
                }
            },
            heightRestrictions: json.dictionaryMap("height_restrictions").inKeyOrder.compactMap { id, item in
                guard let polygon = item.string("polygon") else { return nil }
                return HorizontalHeightRestriction(id: id, polygonID: normalizedID(polygon), height: item.double("height") ?? 0)
            }.sorted { $0.id < $1.id },
            hasBlock: blockMetadata.isLoaded
        )
        loadedBoard.ruleParameters = (json.dictionary("rules")?.dictionary("parameters") ?? [:])
            .reduce(into: [String: Int]()) { result, item in
                if let value = (item.value as? NSNumber)?.intValue {
                    result[item.key] = value
                }
            }
        loadedBoard.defaultViaPadstackID = HorizontalProjectArchive.defaultViaPadstack(
            poolDefaultVia: poolURL.flatMap(poolDefaultVia(poolURL:)))
        // A board whose rules say nothing about vias, as Horizontal's template
        // wrote them before it gave a new board Horizon's via rule, gets the
        // one Horizon would have given it, so a route's vias are the rules'.
        // The board's next save writes it (`patchUnstatedViaRules`); a board
        // whose via rules were all removed states none, and keeps none.
        if !loadedBoard.rules.statesViaRules, loadedBoard.rules.viaRules.isEmpty {
            loadedBoard.rules.viaRules = [
                HorizontalRuleVia.horizonDefault(boardID: loadedBoard.uuid, padstackID: loadedBoard.defaultViaPadstackID)
            ]
        }
        return loadedBoard
    }

    /// The board's rules as `json` states them, taken in without a reload:
    /// the typed rules (with the via rule a board stating none is given, as
    /// `load` gives it), the via definitions, and the rules' parameters. What
    /// the rules shaped as the board loaded — the mask openings of pads and
    /// vias — waits for the next.
    mutating func takeRules(_ json: JSONDictionary) {
        rules = HorizontalBoardRules(rules: json, netDetails: netDetails)
        if !rules.statesViaRules, rules.viaRules.isEmpty {
            rules.viaRules = [HorizontalRuleVia.horizonDefault(boardID: uuid, padstackID: defaultViaPadstackID)]
        }
        viaDefinitions = Self.viaDefinitionModels(from: Self.parseViaDefinitions(from: json))
        ruleViaMaskExpansion = Self.boardRuleParameterSet(from: json).double("via_solder_mask_expansion") ?? 100_000
        ruleParameters = (json.dictionary("parameters") ?? [:]).reduce(into: [String: Int]()) { result, item in
            if let value = (item.value as? NSNumber)?.intValue {
                result[item.key] = value
            }
        }
    }

    /// The rules `board` has, which `takeRules(_:)` gave it, and the nets
    /// they match by, each in the class `board` has it in: a board that took
    /// the rules alone would look its nets up in them by classes of its own.
    mutating func takeRules(of board: HorizontalBoard) {
        rules = board.rules
        netDetails = board.netDetails
        viaDefinitions = board.viaDefinitions
        ruleViaMaskExpansion = board.ruleViaMaskExpansion
        ruleParameters = board.ruleParameters
    }

    /// `default_via` from the pool's `pool.json`, unless it is the null uuid
    /// Horizon writes for none.
    private static func poolDefaultVia(poolURL: URL) -> String? {
        let pool = try? JSONHelper.loadDictionary(from: poolURL.appendingPathComponent("pool.json"))
        guard let via = pool?.string("default_via"), !via.isEmpty,
              normalizedID(via) != "00000000-0000-0000-0000-000000000000" else {
            return nil
        }
        return via
    }

    var totalSubstrateThickness: Double {
        stackupLayers
            .filter { $0.layer != HorizontalBoardLayers.bottomCopper }
            .reduce(0) { $0 + $1.substrateThickness }
    }

    var copperLayerCount: Int {
        stackupLayers.filter { HorizontalBoardLayers.isCopper($0.layer) }.count
    }

    var topPackageCount: Int {
        packages.filter { !$0.mirrored }.count
    }

    var bottomPackageCount: Int {
        packages.filter(\.mirrored).count
    }

    var topPadCount: Int {
        packagePads.filter { $0.layer == HorizontalBoardLayers.topCopper }.count
    }

    var bottomPadCount: Int {
        packagePads.filter { $0.layer == HorizontalBoardLayers.bottomCopper }.count
    }

    var topPadArea: Double {
        packagePads.filter { $0.layer == HorizontalBoardLayers.topCopper }.reduce(0) { $0 + $1.area }
    }

    var bottomPadArea: Double {
        packagePads.filter { $0.layer == HorizontalBoardLayers.bottomCopper }.reduce(0) { $0 + $1.area }
    }

    var totalTrackLength: Double {
        tracks.reduce(0) { $0 + $1.length }
    }

    var topTrackLength: Double {
        tracks.filter { $0.layer == HorizontalBoardLayers.topCopper }.reduce(0) { $0 + $1.length }
    }

    var innerTrackLength: Double {
        tracks.filter { track in
            guard let layer = track.layer else {
                return false
            }
            return HorizontalBoardLayers.isCopper(layer)
                && layer != HorizontalBoardLayers.topCopper
                && layer != HorizontalBoardLayers.bottomCopper
        }.reduce(0) { $0 + $1.length }
    }

    var bottomTrackLength: Double {
        tracks.filter { $0.layer == HorizontalBoardLayers.bottomCopper }.reduce(0) { $0 + $1.length }
    }

    var planeFragmentCount: Int {
        planes.reduce(0) { $0 + $1.renderFragments.count }
    }

    var totalPlaneArea: Double {
        planes.reduce(0) { total, plane in
            total + plane.renderFragments.reduce(0) { $0 + $1.area }
        }
    }

    var totalKeepoutArea: Double {
        keepouts.reduce(0) { $0 + $1.polygon.area }
    }

    var totalNetTieLength: Double {
        netTies.reduce(0) { $0 + $1.length }
    }

    var totalConnectionLength: Double {
        connectionLines.reduce(0) { $0 + $1.length }
    }

    var drillCount: Int {
        holes.count + viaHoles.count + packageHoles.count
    }

    var platedHoleCount: Int {
        allHoles.filter(\.plated).count
    }

    var unplatedHoleCount: Int {
        allHoles.filter { !$0.plated }.count
    }

    private var allHoles: [HorizontalHole] {
        holes + viaHoles + packageHoles
    }

    private static func parseBoardColors(from json: JSONDictionary?) -> HorizontalBoardColors {
        HorizontalBoardColors(
            silkscreen: parseRGBColor(from: json?.dictionary("silkscreen")),
            solderMask: parseRGBColor(from: json?.dictionary("solder_mask")),
            substrate: parseRGBColor(from: json?.dictionary("substrate"))
        )
    }

    private static func parseRGBColor(from json: JSONDictionary?) -> HorizontalRGBColor? {
        guard let json,
              let red = json.double("r"),
              let green = json.double("g"),
              let blue = json.double("b") else {
            return nil
        }

        return HorizontalRGBColor(red: red, green: green, blue: blue)
    }

    private static func parseStackupLayers(from map: [String: JSONDictionary]) -> [HorizontalBoardStackupLayer] {
        map.inKeyOrder.compactMap { key, item in
            guard let layer = Int(key) else {
                return nil
            }

            return HorizontalBoardStackupLayer(
                layer: layer,
                copperThickness: item.double("thickness") ?? 0,
                substrateThickness: item.double("substrate_thickness") ?? 0
            )
        }
        .sorted { stackupSortKey($0.layer) < stackupSortKey($1.layer) }
    }

    private static func stackupSortKey(_ layer: Int) -> Int {
        if layer == HorizontalBoardLayers.topCopper {
            return 0
        }
        if layer == HorizontalBoardLayers.bottomCopper {
            return 10_000
        }
        return abs(layer)
    }

    private static func parseUserLayers(from map: [String: JSONDictionary]) -> [HorizontalBoardUserLayer] {
        map.inKeyOrder.compactMap { key, item in
            guard let id = Int(key) else {
                return nil
            }
            let colorLayer = item.int("id_color") ?? id

            return HorizontalBoardUserLayer(
                id: id,
                colorLayer: colorLayer,
                name: item.string("name") ?? "User Layer \(id - HorizontalBoardLayers.firstUserLayer)",
                type: item.string("type") ?? "documentation",
                position: item.double("position")
            )
        }
        .sorted { lhs, rhs in
            if let lhsPosition = lhs.position, let rhsPosition = rhs.position, lhsPosition != rhsPosition {
                return lhsPosition < rhsPosition
            }
            return lhs.id < rhs.id
        }
    }

    private static func parseJunctions(from json: JSONDictionary) -> [String: HorizontalPoint] {
        json.dictionaryMap("junctions").reduce(into: [String: HorizontalPoint]()) { result, item in
            if let point = item.value.point("position") {
                result[item.key] = point
            }
        }
    }

    private static func parseJunctionNetIDs(from json: JSONDictionary) -> [String: String] {
        json.dictionaryMap("junctions").reduce(into: [String: String]()) { result, item in
            if let netID = item.value.string("net").map(normalizedID) {
                result[item.key] = netID
            }
        }
    }

    private static func parsePlacements(
        from map: [String: JSONDictionary],
        componentInfo: [String: BoardComponentInfo],
        poolURL: URL?
    ) -> [HorizontalPlacement] {
        var packageCache = [String: JSONDictionary]()
        var partPackageIDCache = [String: String]()
        var missingPartPackageIDs = Set<String>()
        var packageModelMapCache = [String: [String: JSONDictionary]]()
        var partModelIDCache = [String: String]()
        var missingPartModelIDs = Set<String>()
        var package3DModelCache = [String: HorizontalPackage3DModel]()
        var missingPackage3DModels = Set<String>()
        var modelFileURLCache = [String: URL]()
        var missingModelFileURLs = Set<String>()
        return map.inKeyOrder.compactMap { id, item -> HorizontalPlacement? in
            guard let placement = item.dictionary("placement"),
                  let position = placement.point("shift") else {
                return nil
            }

            let componentID = item.string("component").map(normalizedID)
            let componentLabel = componentID
                .flatMap { componentInfo[$0]?.displayLabel }
                .flatMap(nonEmpty)
            let component = componentID.flatMap { componentInfo[$0] }
            let packageModel = poolURL.flatMap { poolURL -> (packageID: String, modelID: String, model: HorizontalPackage3DModel)? in
                resolvedPackage3DModel(
                    for: item,
                    component: component,
                    poolURL: poolURL,
                    packageCache: &packageCache,
                    partPackageIDCache: &partPackageIDCache,
                    missingPartPackageIDs: &missingPartPackageIDs,
                    packageModelMapCache: &packageModelMapCache,
                    partModelIDCache: &partModelIDCache,
                    missingPartModelIDs: &missingPartModelIDs,
                    package3DModelCache: &package3DModelCache,
                    missingPackage3DModels: &missingPackage3DModels,
                    modelFileURLCache: &modelFileURLCache,
                    missingModelFileURLs: &missingModelFileURLs
                )
            }
            return HorizontalPlacement(
                id: id,
                position: position,
                angle: placement.int("angle") ?? 0,
                mirrored: item.bool("flip") ?? placement.bool("mirror") ?? false,
                label: componentLabel ?? item.string("component") ?? String(id.prefix(8)),
                componentID: componentID,
                componentDetails: componentID.flatMap { componentInfo[$0]?.details },
                packageID: packageModel?.packageID,
                modelID: packageModel?.modelID,
                model3D: packageModel?.model,
                smashed: item.bool("smashed") ?? false,
                omitSilkscreen: item.bool("omit_silkscreen") ?? false,
                omitOutline: item.bool("omit_outline") ?? false,
                fixed: item.bool("fixed") ?? false
            )
        }
    }

    private static func loadBoardPanels(
        from map: [String: JSONDictionary],
        includedBoards: [String: JSONDictionary],
        baseURL: URL,
        visitedProjectURLs: Set<URL>,
        diagnostics: inout [HorizontalDiagnostic]
    ) -> HorizontalBoardPanelLoadResult {
        guard !map.isEmpty else {
            return .empty
        }

        let includedProjects = includedBoards.reduce(into: [String: String]()) { result, item in
            if let projectFilename = item.value.string("project_filename") {
                result[normalizedID(item.key)] = projectFilename
            }
        }

        var result = HorizontalBoardPanelLoadResult.empty
        var projectCache = [URL: HorizontalProject]()
        var missingIncludedBoardIDs = Set<String>()

        for (panelID, item) in map.sorted(by: { $0.key.localizedStandardCompare($1.key) == .orderedAscending }) {
            guard let includedBoardID = item.string("included_board") else {
                continue
            }

            guard let projectFilename = includedProjects[normalizedID(includedBoardID)] else {
                missingIncludedBoardIDs.insert(includedBoardID)
                continue
            }

            guard let placement = HorizontalPlacementTransform(json: item.dictionary("placement")) else {
                diagnostics.append(HorizontalDiagnostic(message: "Could not read placement for board panel \(String(panelID.prefix(8)))."))
                continue
            }

            let projectURL = baseURL.appendingPathComponent(projectFilename).standardizedFileURL
            do {
                let project: HorizontalProject
                if let cachedProject = projectCache[projectURL] {
                    project = cachedProject
                } else {
                    project = try HorizontalProject.load(
                        from: projectURL,
                        visitedProjectURLs: visitedProjectURLs
                    )
                    projectCache[projectURL] = project
                    diagnostics.append(
                        contentsOf: project.diagnostics.map {
                            HorizontalDiagnostic(message: "\(project.displayTitle): \($0.message)")
                        }
                    )
                }

                guard let childBoard = project.board else {
                    diagnostics.append(HorizontalDiagnostic(message: "Included project \(projectFilename) has no board."))
                    continue
                }

                let omitOutline = item.bool("omit_outline") ?? false
                let panel = HorizontalBoardPanel(
                    id: panelID,
                    includedBoardID: includedBoardID,
                    projectFilename: projectFilename,
                    boardName: childBoard.name,
                    placement: placement,
                    omitOutline: omitOutline,
                    bounds: transformed(childBoard.physicalBounds, placement: placement)
                )
                result.panels.append(panel)
                result.geometry.append(
                    transformedPanelGeometry(
                        from: childBoard,
                        panelID: panelID,
                        placement: placement,
                        omitOutline: omitOutline
                    )
                )
            } catch {
                diagnostics.append(HorizontalDiagnostic(message: "Could not load included board \(projectFilename): \(error.localizedDescription)"))
            }
        }

        if !missingIncludedBoardIDs.isEmpty {
            diagnostics.append(HorizontalDiagnostic(message: "Could not resolve \(missingIncludedBoardIDs.count) included board references."))
        }

        return result
    }

    private static func transformedPanelGeometry(
        from board: HorizontalBoard,
        panelID: String,
        placement: HorizontalPlacementTransform,
        omitOutline: Bool
    ) -> HorizontalBoardPanelGeometry {
        var geometry = HorizontalBoardPanelGeometry.empty
        geometry.tracks = board.tracks.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.netTies = board.netTies.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.lines = board.lines.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.arcs = board.arcs.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.connectionLines = board.connectionLines.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.airwires = board.airwires.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.polygons = board.polygons
            .filter { !(omitOutline && isBoardOutlineLayer($0.layer)) }
            .map { transformed($0, panelID: panelID, placement: placement) }
        geometry.planes = board.planes.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.keepouts = board.keepouts.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.dimensions = board.dimensions.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.decals = board.decals.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.holes = board.holes.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.vias = board.vias.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.viaHoles = board.viaHoles.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.packages = board.packages.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.packagePads = board.packagePads.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.packageHoles = board.packageHoles.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.packagePolygons = board.packagePolygons.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.packageLines = board.packageLines.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.packageArcs = board.packageArcs.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.packageTexts = board.packageTexts.map { transformed($0, panelID: panelID, placement: placement) }
        geometry.texts = board.texts.map { transformed($0, panelID: panelID, placement: placement) }
        return geometry
    }

    private static func boardPhysicalBoundsPoints(
        lines: [HorizontalSegment],
        arcs: [HorizontalArc],
        polygons: [HorizontalPolygon],
        panels: [HorizontalBoardPanel]
    ) -> [HorizontalPoint] {
        lines
            .filter { isBoardOutlineLayer($0.layer) }
            .flatMap { [$0.from, $0.to] }
            + arcs
            .filter { isBoardOutlineLayer($0.layer) }
            .flatMap { $0.polyline(precision: 24) }
            + polygons
            .filter { isBoardOutlineLayer($0.layer) }
            .flatMap { $0.renderVertices(arcPrecision: 24) }
            + panels.flatMap { panel in
                [
                    HorizontalPoint(x: panel.bounds.minX, y: panel.bounds.minY),
                    HorizontalPoint(x: panel.bounds.minX, y: panel.bounds.maxY),
                    HorizontalPoint(x: panel.bounds.maxX, y: panel.bounds.minY),
                    HorizontalPoint(x: panel.bounds.maxX, y: panel.bounds.maxY)
                ]
            }
    }

    private static func transformed(_ rect: HorizontalRect, placement: HorizontalPlacementTransform) -> HorizontalRect {
        HorizontalRect(
            points: [
                HorizontalPoint(x: rect.minX, y: rect.minY),
                HorizontalPoint(x: rect.minX, y: rect.maxY),
                HorizontalPoint(x: rect.maxX, y: rect.minY),
                HorizontalPoint(x: rect.maxX, y: rect.maxY)
            ].map(placement.applying)
        )
    }

    private static func transformed(
        _ segment: HorizontalSegment,
        panelID: String,
        placement: HorizontalPlacementTransform
    ) -> HorizontalSegment {
        HorizontalSegment(
            id: prefixed(segment.id, panelID: panelID),
            from: placement.applying(to: segment.from),
            to: placement.applying(to: segment.to),
            width: segment.width,
            layer: segment.layer,
            center: segment.center.map { placement.applying(to: $0) },
            reverse: segment.reverse != placement.mirrored,
            netID: segment.netID
        )
    }

    private static func transformed(
        _ arc: HorizontalArc,
        panelID: String,
        placement: HorizontalPlacementTransform
    ) -> HorizontalArc {
        HorizontalArc(
            id: prefixed(arc.id, panelID: panelID),
            from: placement.applying(to: arc.from),
            to: placement.applying(to: arc.to),
            center: placement.applying(to: arc.center),
            width: arc.width,
            layer: arc.layer,
            reverse: arc.reverse != placement.mirrored,
            netID: arc.netID
        )
    }

    private static func transformed(
        _ marker: HorizontalMarker,
        panelID: String,
        placement: HorizontalPlacementTransform
    ) -> HorizontalMarker {
        // Mutate a copy so panel vias keep every non-positional field (padstack,
        // parameter set, mask openings) rather than being rebuilt lossily.
        var marker = marker
        marker.id = prefixed(marker.id, panelID: panelID)
        marker.position = placement.applying(to: marker.position)
        return marker
    }

    private static func transformed(
        _ hole: HorizontalHole,
        panelID: String,
        placement: HorizontalPlacementTransform
    ) -> HorizontalHole {
        HorizontalHole(
            id: prefixed(hole.id, panelID: panelID),
            position: placement.applying(to: hole.position),
            diameter: hole.diameter,
            length: hole.length,
            shape: hole.shape,
            angle: placement.accumulated(with: HorizontalPlacementTransform(shift: hole.position, angle: hole.angle, mirrored: false)).angle,
            plated: hole.plated,
            netID: hole.netID
        )
    }

    private static func transformed(
        _ polygon: HorizontalPolygon,
        panelID: String,
        placement: HorizontalPlacementTransform
    ) -> HorizontalPolygon {
        HorizontalPolygon(
            id: prefixed(polygon.id, panelID: panelID),
            polygonVertices: polygon.polygonVertices.map {
                $0.transformed(placement.applying, flipsArcReverse: placement.mirrored)
            },
            layer: polygon.layer,
            netID: polygon.netID,
            metadata: polygon.metadata,
            // Compose the pad-label placement with the panel placement so
            // panelised boards keep the intrinsic label frame instead of
            // dropping back to the polygon-edge heuristic.
            padLabelFrame: polygon.padLabelFrame.map { frame in
                let composed = placement.accumulated(
                    with: HorizontalPlacementTransform(
                        shift: frame.center,
                        angle: frame.angle,
                        mirrored: frame.mirrored
                    )
                )
                return PadLabelFrameDescriptor(
                    center: composed.shift,
                    halfWidth: frame.halfWidth,
                    halfHeight: frame.halfHeight,
                    angle: composed.angle,
                    mirrored: composed.mirrored
                )
            }
        )
    }

    private static func transformed(
        _ plane: HorizontalPlane,
        panelID: String,
        placement: HorizontalPlacementTransform
    ) -> HorizontalPlane {
        HorizontalPlane(
            id: prefixed(plane.id, panelID: panelID),
            netID: plane.netID,
            polygonID: prefixed(plane.polygonID, panelID: panelID),
            layer: plane.layer,
            priority: plane.priority,
            fillStyle: plane.fillStyle,
            minWidth: plane.minWidth,
            keepOrphans: plane.keepOrphans,
            fragments: plane.fragments.map { fragment in
                HorizontalPlaneFragment(
                    paths: fragment.paths.map { $0.map(placement.applying) },
                    orphan: fragment.orphan
                )
            },
            fallbackPolygon: plane.fallbackPolygon.map { transformed($0, panelID: panelID, placement: placement) },
            fromRules: plane.fromRules,
            settings: plane.settings
        )
    }

    private static func transformed(
        _ keepout: HorizontalKeepout,
        panelID: String,
        placement: HorizontalPlacementTransform
    ) -> HorizontalKeepout {
        HorizontalKeepout(
            id: prefixed(keepout.id, panelID: panelID),
            polygonID: prefixed(keepout.polygonID, panelID: panelID),
            polygon: transformed(keepout.polygon, panelID: panelID, placement: placement),
            keepoutClass: keepout.keepoutClass,
            allCopperLayers: keepout.allCopperLayers,
            exposedCopperOnly: keepout.exposedCopperOnly,
            copperPatchTypes: keepout.copperPatchTypes
        )
    }

    private static func transformed(
        _ dimension: HorizontalDimension,
        panelID: String,
        placement: HorizontalPlacementTransform
    ) -> HorizontalDimension {
        transformedDimension(
            dimension,
            id: prefixed(dimension.id, panelID: panelID),
            placement: placement
        )
    }

    private static func transformedDimension(
        _ dimension: HorizontalDimension,
        id: String,
        placement: HorizontalPlacementTransform
    ) -> HorizontalDimension {
        let geometry = dimension.measurementGeometry
        let p0 = placement.applying(to: geometry.p0Projected)
        let p1 = placement.applying(to: geometry.p1Projected)
        let localNormalPoint = geometry.p0Projected + geometry.normal
        let transformedNormal = (placement.applying(to: localNormalPoint) - p0).normalized
        let placedDimension = HorizontalDimension(
            id: id,
            p0: p0,
            p1: p1,
            labelDistance: dimension.labelDistance,
            labelSize: dimension.labelSize,
            mode: .distance
        )
        let normal = placedDimension.measurementGeometry.normal
        let sameSide = transformedNormal.x * normal.x + transformedNormal.y * normal.y >= 0

        return HorizontalDimension(
            id: id,
            p0: p0,
            p1: p1,
            labelDistance: sameSide ? dimension.labelDistance : -dimension.labelDistance,
            labelSize: dimension.labelSize,
            mode: .distance
        )
    }

    private static func transformed(
        _ decal: HorizontalBoardDecal,
        panelID: String,
        placement: HorizontalPlacementTransform
    ) -> HorizontalBoardDecal {
        HorizontalBoardDecal(
            id: prefixed(decal.id, panelID: panelID),
            decalID: decal.decalID,
            name: decal.name,
            polygons: decal.polygons.map { transformed($0, panelID: panelID, placement: placement) },
            lines: decal.lines.map { transformed($0, panelID: panelID, placement: placement) },
            arcs: decal.arcs.map { transformed($0, panelID: panelID, placement: placement) },
            texts: decal.texts.map { transformed($0, panelID: panelID, placement: placement) }
        )
    }

    private static func transformed(
        _ text: HorizontalText,
        panelID: String,
        placement: HorizontalPlacementTransform
    ) -> HorizontalText {
        // `text` is as the included board draws it, so the panel carries it
        // as it carries the rest of that board: moved by the placement and
        // turned by its angle, whichever side the text is on and whether or
        // not it is mirrored. (Horizon adds the panel's angle to the angle a
        // text is drawn at.) A mirrored placement, which Horizon has no way
        // to make, takes the text's mirror image first.
        let textPlacement = HorizontalPlacementTransform(
            shift: placement.applying(to: text.position),
            angle: (placement.mirrored ? 32_768 - text.angle : text.angle) + placement.angle,
            mirrored: placement.mirrored != text.mirrored
        )
        return HorizontalText(
            id: prefixed(text.id, panelID: panelID),
            text: text.text,
            position: textPlacement.shift,
            size: text.size,
            layer: text.layer,
            netID: text.netID,
            angle: textPlacement.angle,
            mirrored: textPlacement.mirrored,
            width: text.width,
            origin: text.origin,
            font: text.font,
            allowUpsideDown: text.allowUpsideDown,
            centered: text.centered
        )
    }

    private static func transformed(
        _ package: HorizontalPlacement,
        panelID: String,
        placement: HorizontalPlacementTransform
    ) -> HorizontalPlacement {
        let childPlacement = HorizontalPlacementTransform(
            shift: package.position,
            angle: package.angle,
            mirrored: package.mirrored
        )
        let packagePlacement = placement.accumulated(with: childPlacement)
        return HorizontalPlacement(
            id: prefixed(package.id, panelID: panelID),
            position: packagePlacement.shift,
            angle: packagePlacement.angle,
            mirrored: packagePlacement.mirrored,
            label: package.label,
            componentID: package.componentID,
            componentDetails: package.componentDetails,
            packageID: package.packageID,
            modelID: package.modelID,
            model3D: package.model3D
        )
    }

    private static func prefixed(_ id: String, panelID: String) -> String {
        "\(panelID)/\(id)"
    }

    private static func isBoardOutlineLayer(_ layer: Int?) -> Bool {
        guard let layer else {
            return false
        }
        return HorizontalBoardLayers.isOutline(layer)
    }

    private static func isBoardSilkscreenLayer(_ layer: Int?) -> Bool {
        guard let layer else {
            return false
        }
        return HorizontalBoardLayers.isSilkscreen(layer)
    }

    private static func parseBoardTracks(
        from map: [String: JSONDictionary],
        junctions: [String: HorizontalPoint],
        packagePositions: [String: HorizontalPoint],
        packagePadPositions: [String: HorizontalPoint],
        packagePadNetIDs: [String: String],
        stackedPads: HorizontalStackedPadEnds
    ) -> [HorizontalSegment] {
        map.inKeyOrder.compactMap { id, item in
            guard let from = endpointPoint(
                item.dictionary("from"),
                junctions: junctions,
                packagePositions: packagePositions,
                packagePadPositions: packagePadPositions
            ),
                  let to = endpointPoint(
                    item.dictionary("to"),
                    junctions: junctions,
                    packagePositions: packagePositions,
                    packagePadPositions: packagePadPositions
                  ) else {
                return nil
            }

            // The junction each end is on, as the file names it: a point can
            // hold one per layer (`HorizontalBoard+TrackJunctions`).
            func junctionID(_ end: String) -> String? {
                item.dictionary(end)?.string("junc").flatMap { junctions[$0] == nil ? nil : $0 }
            }
            return HorizontalSegment(
                id: id,
                from: from,
                to: to,
                width: item.double("width") ?? 0,
                layer: item.int("layer"),
                center: item.point("center"),
                // Only a pad end names a net here: the rest comes from the
                // copper the track joins (`resolveBoardConnectivity`), as
                // Horizon's propagate_nets gives it. The net a drawn track and
                // its junctions store is the one it was drawn on, which a
                // deleted pad or a pin moved to another net leaves behind.
                // The pad is the one on the track's layer: an end naming the
                // pad stacked over it on the other side seeded that pad's net,
                // two nets met on the copper and it got neither
                // (`HorizontalStackedPadEnds`).
                netID: padEndpointNetID(item.dictionary("from"), layer: item.int("layer"),
                                        packagePadNetIDs: packagePadNetIDs, stackedPads: stackedPads)
                    ?? padEndpointNetID(item.dictionary("to"), layer: item.int("layer"),
                                        packagePadNetIDs: packagePadNetIDs, stackedPads: stackedPads),
                fromJunctionID: junctionID("from"),
                toJunctionID: junctionID("to"),
                widthFromRules: item.bool("width_from_net_class") ?? true,
                locked: item.bool("locked") ?? false
            )
        }
    }

    /// Net seeds, keyed by LAYER NODE rather than by bare coordinate.
    ///
    /// A pad only seeds the layers it actually has copper on. Seeding every
    /// layer at its coordinate is what let a bottom track inherit a top pad's
    /// net — see `HorizontalCopperConnectivity`.
    ///
    /// Pads and package holes are the seeds, with the pinned vias the
    /// resolver reads from the vias themselves. A junction seeds nothing: the
    /// net a file stores on one (the track tool and `place_track` write the
    /// net a track was drawn on) outlives the pad it came from.
    private static func boardNetAnchors(
        packagePadPositions: [String: HorizontalPoint],
        packagePadNetIDs: [String: String],
        packagePads: [HorizontalPolygon],
        packageHoles: [HorizontalHole],
        copperLayers: [Int]
    ) -> [String: Set<String>] {
        var anchors = [String: Set<String>]()

        func add(_ point: HorizontalPoint, layer: Int, netID: String?) {
            guard let netID else {
                return
            }
            anchors[HorizontalCopperConnectivity.node(point, layer: layer), default: []]
                .insert(normalizedID(netID))
        }

        /// A drill hole has no layer of its own; it spans the stackup, so its
        /// net applies to every copper layer it meets.
        func addSpanning(_ point: HorizontalPoint, netID: String?) {
            for layer in copperLayers {
                add(point, layer: layer, netID: netID)
            }
        }

        for pad in packagePads where pad.layer.map(HorizontalBoardLayers.isCopper) == true {
            add(
                HorizontalRect(points: pad.renderVertices(arcPrecision: 24)).center,
                layer: pad.layer ?? HorizontalBoardLayers.topCopper,
                netID: pad.netID
            )
        }
        // A drawn track snaps to the pad's placement centre, which need not be
        // the centroid of any one shape, so seed that coordinate on each copper
        // layer the pad actually occupies.
        let padLayers = padCopperLayersByPath(packagePads)
        for (padPath, point) in packagePadPositions {
            for layer in padLayers[padPath] ?? [] {
                add(point, layer: layer, netID: packagePadNetIDs[padPath])
            }
        }
        for hole in packageHoles {
            addSpanning(hole.position, netID: hole.netID)
        }

        return anchors
    }

    /// The copper layers this board actually uses. Derived from the geometry
    /// rather than the stackup so a spanning object only ever joins layers that
    /// carry copper; top and bottom are always included because a via reaches
    /// them whether or not anything is routed there yet.
    private static func boardCopperLayers(
        tracks: [HorizontalSegment],
        pads: [HorizontalPolygon]
    ) -> [Int] {
        var layers: Set<Int> = [HorizontalBoardLayers.topCopper, HorizontalBoardLayers.bottomCopper]
        for track in tracks {
            if let layer = track.layer, HorizontalBoardLayers.isCopper(layer) { layers.insert(layer) }
        }
        for pad in pads {
            if let layer = pad.layer, HorizontalBoardLayers.isCopper(layer) { layers.insert(layer) }
        }
        return layers.sorted()
    }

    /// "package/pad" path -> the copper layers that pad has shapes on. A
    /// through-hole pad spans several; an SMD pad has exactly one.
    private static func padCopperLayersByPath(_ pads: [HorizontalPolygon]) -> [String: Set<Int>] {
        var result = [String: Set<Int>]()
        for pad in pads {
            guard let layer = pad.layer, HorizontalBoardLayers.isCopper(layer) else { continue }
            let parts = pad.id.split(separator: "/").map(String.init)
            guard parts.count >= 3, parts[1] == "pad" else { continue }
            result[parts[0] + "/" + parts[2], default: []].insert(layer)
        }
        return result
    }

    /// Fills in the nets of tracks and vias from the one net on their copper,
    /// and finds the same for each junction on single-net copper. The only
    /// nets that come in are the pads' (the anchors, and a track's pad end)
    /// and a pinned via's, so copper no pad reaches has none, as Horizon's
    /// propagate_nets leaves it, and the canvas draws it orange. Horizon
    /// stores no net on a board junction, and a track ending at a bend joins
    /// nothing in the rats' nest unless that junction is a node of its net: on
    /// Board A the loader drew 328 airwires where the editor, which derives
    /// junction nets, drew 32. Copper that joins two nets gives its junctions
    /// neither, as the editor's pass does. The airwires take these junction
    /// nets in place of any the file stores, and the board only where it
    /// stores one.
    private static func resolveBoardConnectivity(
        tracks: [HorizontalSegment],
        vias: [HorizontalMarker],
        viaHoles: [HorizontalHole],
        packagePads: [HorizontalPolygon],
        packagePadPositions: [String: HorizontalPoint],
        copperLayers: [Int],
        anchors: [String: Set<String>],
        junctions: [String: HorizontalPoint] = [:],
        netTies: [HorizontalSegment] = [],
        heldPoints: [HorizontalPoint] = []
    ) -> (tracks: [HorizontalSegment], vias: [HorizontalMarker], viaHoles: [HorizontalHole],
          junctionNetIDs: [String: String]) {
        var resolvedTracks = tracks
        var resolvedVias = vias
        var resolvedViaHoles = viaHoles
        var graph = HorizontalCopperConnectivity()
        var trackIndicesByPoint = [String: [Int]]()
        var viaIndicesByPoint = [String: [Int]]()
        var viaHoleIndicesByPoint = [String: [Int]]()
        var allPointKeys = Set<String>()
        // Track ends on junctions of their own at one point, which the
        // editor's pass keeps apart where their nets differ.
        let junctionNodes = HorizontalCopperConnectivity.JunctionNodes(
            tracks: tracks, junctions: junctions, vias: vias, viaHoles: viaHoles, copperLayers: copperLayers)

        for (index, track) in resolvedTracks.enumerated() {
            // A track lives on exactly one layer; data with none is treated as
            // spanning rather than dropped, so it keeps its old behaviour.
            let layers = track.layer.map { [$0] } ?? copperLayers
            for layer in layers {
                let fromKey = junctionNodes.node(
                    track.from, layer: layer, junction: track.layer == nil ? nil : track.fromJunctionID)
                let toKey = junctionNodes.node(
                    track.to, layer: layer, junction: track.layer == nil ? nil : track.toJunctionID)
                graph.connect(fromKey, toKey)
                trackIndicesByPoint[fromKey, default: []].append(index)
                trackIndicesByPoint[toKey, default: []].append(index)
                allPointKeys.insert(fromKey)
                allPointKeys.insert(toKey)
            }
        }

        // Vias and drill holes are what legitimately tie layers together at one
        // coordinate.
        for (index, via) in resolvedVias.enumerated() {
            // A blind or buried via spans only its own layers; an empty list
            // means a plain through-hole via.
            let listed = via.connectedLayers.filter(HorizontalBoardLayers.isCopper)
            let nodes = (listed.isEmpty ? copperLayers : listed).map { junctionNodes.node(of: via, layer: $0) }
            graph.join(nodes)
            for key in nodes {
                viaIndicesByPoint[key, default: []].append(index)
                allPointKeys.insert(key)
            }
        }

        for (index, hole) in resolvedViaHoles.enumerated() {
            let nodes = copperLayers.map { junctionNodes.node(ofViaHole: hole, layer: $0) }
            graph.join(nodes)
            for key in nodes {
                viaHoleIndicesByPoint[key, default: []].append(index)
                allPointKeys.insert(key)
            }
        }

        // One physical pad is one electrical object even when its copper spans
        // several layers, so tie its shapes (and its placement centre, which is
        // where drawn tracks land) together.
        let padLayers = padCopperLayersByPath(packagePads)
        var padNodesByPath = [String: [String]]()
        for pad in packagePads {
            guard let layer = pad.layer, HorizontalBoardLayers.isCopper(layer) else { continue }
            let parts = pad.id.split(separator: "/").map(String.init)
            guard parts.count >= 3, parts[1] == "pad" else { continue }
            let center = HorizontalRect(points: pad.renderVertices(arcPrecision: 24)).center
            padNodesByPath[parts[0] + "/" + parts[2], default: []]
                .append(HorizontalCopperConnectivity.node(center, layer: layer))
        }
        for (padPath, point) in packagePadPositions {
            for layer in padLayers[padPath] ?? [] {
                padNodesByPath[padPath, default: []]
                    .append(HorizontalCopperConnectivity.node(point, layer: layer))
            }
        }
        for nodes in padNodesByPath.values {
            graph.join(nodes)
            allPointKeys.formUnion(nodes)
        }

        if !junctionNodes.isEmpty {
            // The nets each node brings, as the flood below gathers them.
            var seeds = anchors
            func seed(_ indices: [String: [Int]], _ netID: (Int) -> String?) {
                for (key, here) in indices {
                    for index in here {
                        if let netID = netID(index) {
                            seeds[key, default: []].insert(normalizedID(netID))
                        }
                    }
                }
            }
            seed(trackIndicesByPoint) { resolvedTracks[$0].netID }
            seed(viaIndicesByPoint) { resolvedVias[$0].netID }
            seed(viaHoleIndicesByPoint) { resolvedViaHoles[$0].netID }
            graph.join(junctionNodes, seeds: seeds)
        }

        let neighbors = graph.neighbors
        allPointKeys.formUnion(anchors.keys)
        var visited = Set<String>()
        var netForKey = [String: String]()
        for startKey in allPointKeys where !visited.contains(startKey) {
            var stack = [startKey]
            var componentKeys = [String]()
            var componentTrackIndices = Set<Int>()
            var componentViaIndices = Set<Int>()
            var componentViaHoleIndices = Set<Int>()
            var componentNetIDs = Set<String>()
            visited.insert(startKey)

            while let key = stack.popLast() {
                componentKeys.append(key)
                componentNetIDs.formUnion(anchors[key] ?? [])

                for index in trackIndicesByPoint[key] ?? [] {
                    componentTrackIndices.insert(index)
                    if let netID = resolvedTracks[index].netID {
                        componentNetIDs.insert(normalizedID(netID))
                    }
                }
                for index in viaIndicesByPoint[key] ?? [] {
                    componentViaIndices.insert(index)
                    if let netID = resolvedVias[index].netID {
                        componentNetIDs.insert(normalizedID(netID))
                    }
                }
                for index in viaHoleIndicesByPoint[key] ?? [] {
                    componentViaHoleIndices.insert(index)
                    if let netID = resolvedViaHoles[index].netID {
                        componentNetIDs.insert(normalizedID(netID))
                    }
                }

                for nextKey in neighbors[key] ?? [] where !visited.contains(nextKey) {
                    visited.insert(nextKey)
                    stack.append(nextKey)
                }
            }

            guard componentNetIDs.count == 1,
                  let netID = componentNetIDs.first else {
                continue
            }
            for key in componentKeys { netForKey[key] = netID }

            for index in componentTrackIndices where resolvedTracks[index].netID == nil {
                resolvedTracks[index].netID = netID
            }
            for index in componentViaIndices where resolvedVias[index].netID == nil {
                resolvedVias[index].netID = netID
            }
            for index in componentViaHoleIndices where resolvedViaHoles[index].netID == nil {
                resolvedViaHoles[index].netID = netID
            }
        }

        // A junction carries no layer, so it takes the net of the copper at its
        // point, on the layers the editor's pass reads it on too
        // (`JunctionHolds.netLayers`): those of the tracks that name it, or
        // every layer where a via or an end that names none holds it. Read
        // on every layer always, a bend lying over a bend of another net on
        // another layer gave both junctions no net, and each net an airwire
        // there that went with the first edit or pour: one board opened with
        // twelve where it had none.
        let holds = junctionHolds(junctions: junctions, segments: resolvedTracks + netTies,
                                  vias: resolvedVias, copperLayers: copperLayers, heldPoints: heldPoints)
        var junctionNetIDs = [String: String]()
        for (id, point) in junctions {
            if let netID = holds.net(of: id, at: point, copperLayers: copperLayers, netOn: {
                netForKey[junctionNodes.node(point, layer: $0, junction: id)]
            }) {
                junctionNetIDs[id] = netID
            }
        }

        return (resolvedTracks, resolvedVias, resolvedViaHoles, junctionNetIDs)
    }

    private static func generateAirwires(
        junctions: [String: HorizontalPoint],
        junctionNetIDs: [String: String],
        packagePadPositions: [String: HorizontalPoint],
        packagePadNetIDs: [String: String],
        packagePadLayers: [String: Set<Int>] = [:],
        tracks: [HorizontalSegment],
        netTies: [HorizontalSegment],
        vias: [HorizontalMarker],
        planes: [HorizontalPlane] = []
    ) -> [HorizontalSegment] {
        var nodesByNet = [String: [BoardAirwireNode]]()

        func add(_ point: HorizontalPoint, netID: String?, layers: Set<Int>? = nil) {
            guard let netID = netID.map(normalizedID) else {
                return
            }
            nodesByNet[netID, default: []].append(BoardAirwireNode(point: point, layers: layers))
        }

        let junctionLayers = airwireJunctionLayers(tracks: tracks)
        for (junctionID, point) in junctions {
            let netID = junctionNetIDs[junctionID].map(normalizedID)
            add(point, netID: netID, layers: netID.flatMap { junctionLayers[$0]?[pointKey(point)] })
        }
        for (padPath, point) in packagePadPositions {
            add(point, netID: packagePadNetIDs[padPath], layers: packagePadLayers[padPath] ?? [airwireAnyLayer])
        }
        for via in vias {
            let layers: Set<Int>
            if !via.connectedLayers.isEmpty {
                layers = Set(via.connectedLayers)
            } else if let layer = via.layer {
                layers = [layer]
            } else {
                layers = [airwireAnyLayer]
            }
            add(via.position, netID: via.netID, layers: layers)
        }
        // Poured plane copper: every pad and via of the plane's net that sits
        // inside one of its fragments on that layer is one connected piece.
        let planesByNet = Dictionary(grouping: planes.filter { $0.netID != nil && $0.layer != nil }) { normalizedID($0.netID!) }

        var fixedSegmentsByNet = [String: [HorizontalSegment]]()
        func addFixedSegments(_ segments: [HorizontalSegment]) {
            for segment in segments {
                guard let netID = segment.netID.map(normalizedID) else {
                    continue
                }
                fixedSegmentsByNet[netID, default: []].append(segment)
            }
        }
        addFixedSegments(tracks)
        addFixedSegments(netTies)

        var airwires = [HorizontalSegment]()

        for netID in nodesByNet.keys.sorted() {
            guard let nodes = nodesByNet[netID], nodes.count > 1 else {
                continue
            }

            var disjointSet = BoardAirwireDisjointSet(count: nodes.count)
            var nodeIndicesByPoint = [String: [Int]]()
            for (index, node) in nodes.enumerated() {
                nodeIndicesByPoint[pointKey(node.point), default: []].append(index)
            }

            for indices in nodeIndicesByPoint.values where indices.count > 1 {
                for index in indices.dropFirst() {
                    _ = disjointSet.union(indices[0], index)
                }
            }

            for segment in fixedSegmentsByNet[netID] ?? [] {
                guard let fromIndices = nodeIndicesByPoint[pointKey(segment.from)],
                      let toIndices = nodeIndicesByPoint[pointKey(segment.to)] else {
                    continue
                }

                for fromIndex in fromIndices {
                    for toIndex in toIndices {
                        _ = disjointSet.union(fromIndex, toIndex)
                    }
                }
            }

            for plane in planesByNet[netID] ?? [] {
                guard let layer = plane.layer else {
                    continue
                }
                for fragment in plane.fragments where !fragment.paths.isEmpty {
                    let paths = fragment.containmentPaths
                    var first: Int?
                    for (index, node) in nodes.enumerated() {
                        guard let layers = node.layers,
                              layers.contains(layer) || layers.contains(airwireAnyLayer) else {
                            continue
                        }
                        let point = node.point
                        // Even-odd over the fragment's paths: inside the outer
                        // path and outside its holes.
                        var crossings = 0
                        for path in paths where path.contains(point) {
                            crossings += 1
                        }
                        guard crossings % 2 == 1 else {
                            continue
                        }
                        if let first {
                            _ = disjointSet.union(first, index)
                        } else {
                            first = index
                        }
                    }
                }
            }

            for edge in minimumAirwireEdges(nodes: nodes, disjointSet: &disjointSet) {
                guard edge.weightSquared > 0 else {
                    continue
                }

                airwires.append(
                    HorizontalSegment(
                        id: "airwire/\(netID)/\(airwires.count + 1)",
                        from: nodes[edge.from].point,
                        to: nodes[edge.to].point,
                        width: 0,
                        layer: nil,
                        netID: netID
                    )
                )
            }
        }

        return airwires
    }

    /// One path of a poured fragment, set up for testing many points against
    /// it. A fragment is its outline plus a hole for every pad, via and track
    /// it clears, and every node of the plane's net is tested against all of
    /// them — on a real board, hundreds of nodes against an outline of
    /// fifteen thousand vertices, on each layer. Two shortcuts give the same
    /// answer as `HorizontalBoardOutlines.contains` for less:
    /// - a point outside the path's box crosses it an even number of times,
    ///   so it is outside;
    /// - an edge can only be crossed by a point whose height it spans, so a
    ///   long path files its edges by height band and a point walks only its
    ///   band. Each of those edges is tested exactly as `contains` tests it.
    struct PlanePath {
        private var minX = Double.infinity, minY = Double.infinity
        private var maxX = -Double.infinity, maxY = -Double.infinity
        private let points: [HorizontalPoint]
        private var bandHeight = 0.0
        private var bands = [[Int32]]()

        init(_ points: [HorizontalPoint]) {
            self.points = points
            for point in points {
                minX = min(minX, point.x)
                minY = min(minY, point.y)
                maxX = max(maxX, point.x)
                maxY = max(maxY, point.y)
            }
            guard points.count >= 64, maxY > minY else {
                return
            }
            let count = min(1024, points.count / 8)
            bandHeight = (maxY - minY) / Double(count)
            bands = Array(repeating: [], count: count)
            var previous = points.count - 1
            for index in points.indices {
                let a = points[index].y, b = points[previous].y
                for band in band(min(a, b))...band(max(a, b)) {
                    bands[band].append(Int32(index))
                }
                previous = index
            }
        }

        private func band(_ y: Double) -> Int {
            min(bands.count - 1, max(0, Int((y - minY) / bandHeight)))
        }

        func contains(_ point: HorizontalPoint) -> Bool {
            guard points.count >= 3,
                  point.x >= minX, point.x <= maxX, point.y >= minY, point.y <= maxY else {
                return false
            }
            guard !bands.isEmpty else {
                return HorizontalBoardOutlines.contains(point, in: points)
            }
            var inside = false
            for edge in bands[band(point.y)] {
                let index = Int(edge)
                let a = points[index]
                let b = points[index == 0 ? points.count - 1 : index - 1]
                if (a.y > point.y) != (b.y > point.y) {
                    let crossing = (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x
                    if point.x < crossing {
                        inside.toggle()
                    }
                }
            }
            return inside
        }
    }

    /// Pad polygons are `<board package>/pad/<pad>/shape/…`; the pad maps key
    /// on `<board package>/<pad>`, lowercased. Nil for any other id. Every
    /// airwire pass asks this of every pad shape on the board, so the usual
    /// id is read in place; anything with an empty segment takes the
    /// split-and-join path the result has to match.
    static func padPath(forPadPolygonID id: String) -> String? {
        let utf8 = id.utf8
        // ASCII only: a slash a combining mark follows is no separator to `split`.
        if utf8.allSatisfy({ $0 < 0x80 }),
           let firstSlash = utf8.firstIndex(of: UInt8(ascii: "/")), firstSlash > id.startIndex {
            let kindStart = id.index(after: firstSlash)
            if id[kindStart...].hasPrefix("pad/") {
                let padStart = id.index(kindStart, offsetBy: 4)
                let padEnd = utf8[padStart...].firstIndex(of: UInt8(ascii: "/")) ?? id.endIndex
                if padEnd > padStart {
                    return normalizedID(String(id[..<firstSlash]) + "/" + id[padStart..<padEnd])
                }
            }
        }
        let components = id.split(separator: "/")
        guard components.count >= 3, components[1] == "pad" else {
            return nil
        }
        return normalizedUUIDPath("\(components[0])/\(components[2])")
    }

    /// Pad path (`package/pad`, normalized) to the copper layers its pad
    /// polygons lie on; polygon ids are `<board package>/pad/<pad>/shape/…`.
    private static func padLayers(from pads: [HorizontalPolygon]) -> [String: Set<Int>] {
        var layers = [String: Set<Int>]()
        for pad in pads {
            guard let layer = pad.layer else {
                continue
            }
            guard let padPath = padPath(forPadPolygonID: pad.id) else {
                continue
            }
            layers[padPath, default: []].insert(layer)
        }
        return layers
    }

    private static func minimumAirwireEdges(
        nodes: [BoardAirwireNode],
        disjointSet: inout BoardAirwireDisjointSet
    ) -> [BoardAirwireCandidate] {
        var componentIndicesByRoot = [Int: Int]()
        var componentNodes = [[Int]]()
        var nodeComponent = Array(repeating: 0, count: nodes.count)

        for index in nodes.indices {
            let root = disjointSet.find(index)
            let componentIndex: Int
            if let existing = componentIndicesByRoot[root] {
                componentIndex = existing
            } else {
                componentIndex = componentNodes.count
                componentIndicesByRoot[root] = componentIndex
                componentNodes.append([])
            }
            nodeComponent[index] = componentIndex
            componentNodes[componentIndex].append(index)
        }

        guard componentNodes.count > 1 else {
            return []
        }

        var visited = Array(repeating: false, count: componentNodes.count)
        var bestByComponent = Array<BoardAirwireCandidate?>(repeating: nil, count: componentNodes.count)
        var edges = [BoardAirwireCandidate]()
        edges.reserveCapacity(componentNodes.count - 1)

        func updateCandidates(from sourceComponent: Int) {
            for sourceNode in componentNodes[sourceComponent] {
                let sourcePoint = nodes[sourceNode].point
                for targetNode in nodes.indices {
                    let targetComponent = nodeComponent[targetNode]
                    guard targetComponent != sourceComponent,
                          !visited[targetComponent] else {
                        continue
                    }

                    let fromNode = min(sourceNode, targetNode)
                    let toNode = max(sourceNode, targetNode)
                    let weightSquared = squaredDistance(sourcePoint, nodes[targetNode].point)
                    let candidate = BoardAirwireCandidate(
                        from: fromNode,
                        to: toNode,
                        targetComponent: targetComponent,
                        weightSquared: weightSquared
                    )
                    if isBetterAirwireCandidate(candidate, than: bestByComponent[targetComponent]) {
                        bestByComponent[targetComponent] = candidate
                    }
                }
            }
        }

        visited[0] = true
        updateCandidates(from: 0)

        while edges.count < componentNodes.count - 1 {
            var next: BoardAirwireCandidate?
            for component in componentNodes.indices where !visited[component] {
                guard let candidate = bestByComponent[component] else {
                    continue
                }
                if isBetterAirwireCandidate(candidate, than: next) {
                    next = candidate
                }
            }

            guard let next else {
                break
            }

            visited[next.targetComponent] = true
            edges.append(next)
            updateCandidates(from: next.targetComponent)
        }

        return edges
    }

    private static func isBetterAirwireCandidate(_ candidate: BoardAirwireCandidate, than current: BoardAirwireCandidate?) -> Bool {
        guard let current else {
            return true
        }
        if candidate.weightSquared != current.weightSquared {
            return candidate.weightSquared < current.weightSquared
        }
        if candidate.from != current.from {
            return candidate.from < current.from
        }
        return candidate.to < current.to
    }

    private static func squaredDistance(_ lhs: HorizontalPoint, _ rhs: HorizontalPoint) -> Double {
        let dx = lhs.x - rhs.x
        let dy = lhs.y - rhs.y
        return dx * dx + dy * dy
    }

    private static func parseBoardNetTies(
        from map: [String: JSONDictionary],
        junctions: [String: HorizontalPoint],
        junctionNetIDs: [String: String],
        blockNetTies: [HorizontalNetTieDetails] = []
    ) -> [HorizontalSegment] {
        // A tie's copper is its block tie's primary net, as Horizon's patch
        // of it is; the clearance check lets it touch the secondary.
        let primaryNets = blockNetTies.reduce(into: [String: String]()) { $0[$1.id] = $1.primaryID }
        return map.inKeyOrder.compactMap { id, item in
            guard let fromID = item.string("from"),
                  let toID = item.string("to"),
                  let from = junctions[fromID],
                  let to = junctions[toID] else {
                return nil
            }

            return HorizontalSegment(
                id: id,
                from: from,
                to: to,
                width: item.double("width") ?? 0,
                layer: item.int("layer"),
                netID: item.string("net").map(normalizedID)
                    ?? item.string("net_tie").flatMap { primaryNets[normalizedID($0)] }
                    ?? junctionNetIDs[fromID]
                    ?? junctionNetIDs[toID],
                fromJunctionID: fromID,
                toJunctionID: toID,
                widthFromRules: item.bool("width_from_rules") ?? true
            )
        }
    }

    private static func parseBoardLines(
        from map: [String: JSONDictionary],
        junctions: [String: HorizontalPoint]
    ) -> [HorizontalSegment] {
        map.inKeyOrder.compactMap { id, item -> HorizontalSegment? in
            guard let fromID = item.string("from"),
                  let toID = item.string("to"),
                  let from = junctions[fromID],
                  let to = junctions[toID] else {
                return nil
            }

            return HorizontalSegment(
                id: id,
                from: from,
                to: to,
                width: item.double("width") ?? 0,
                layer: item.int("layer")
            )
        }
    }

    private static func parseBoardArcs(
        from map: [String: JSONDictionary],
        junctions: [String: HorizontalPoint]
    ) -> [HorizontalArc] {
        map.inKeyOrder.compactMap { id, item -> HorizontalArc? in
            guard let fromID = item.string("from"),
                  let toID = item.string("to"),
                  let centerID = item.string("center"),
                  let from = junctions[fromID],
                  let to = junctions[toID],
                  let center = junctions[centerID] else {
                return nil
            }

            return HorizontalArc(
                id: id,
                from: from,
                to: to,
                center: center,
                width: item.double("width") ?? 0,
                layer: item.int("layer")
            )
        }
    }

    private static func parseConnectionLines(
        from map: [String: JSONDictionary],
        junctions: [String: HorizontalPoint],
        junctionNetIDs: [String: String],
        packagePositions: [String: HorizontalPoint],
        packagePadPositions: [String: HorizontalPoint],
        packagePadNetIDs: [String: String]
    ) -> [HorizontalSegment] {
        map.inKeyOrder.compactMap { id, item in
            guard let from = endpointPoint(
                item.dictionary("from"),
                junctions: junctions,
                packagePositions: packagePositions,
                packagePadPositions: packagePadPositions
            ),
                  let to = endpointPoint(
                    item.dictionary("to"),
                    junctions: junctions,
                    packagePositions: packagePositions,
                    packagePadPositions: packagePadPositions
                  ),
                  from != to else {
                return nil
            }

            return HorizontalSegment(
                id: id,
                from: from,
                to: to,
                width: 0,
                layer: nil,
                netID: item.string("net").map(normalizedID)
                    ?? endpointNetID(item.dictionary("from"), junctionNetIDs: junctionNetIDs, packagePadNetIDs: packagePadNetIDs)
                    ?? endpointNetID(item.dictionary("to"), junctionNetIDs: junctionNetIDs, packagePadNetIDs: packagePadNetIDs)
            )
        }
    }

    private static func parseDimensions(from map: [String: JSONDictionary]) -> [HorizontalDimension] {
        map.inKeyOrder.compactMap { id, item in
            guard let p0 = item.point("p0"),
                  let p1 = item.point("p1"),
                  let labelDistance = item.double("label_distance"),
                  let modeValue = item.string("mode"),
                  let mode = HorizontalDimensionMode(rawValue: modeValue) else {
                return nil
            }

            return HorizontalDimension(
                id: id,
                p0: p0,
                p1: p1,
                labelDistance: labelDistance,
                labelSize: item.double("label_size") ?? 1_500_000,
                mode: mode
            )
        }
    }

    private static func parseBoardDecals(
        from map: [String: JSONDictionary],
        poolURL: URL?,
        nInnerLayers: Int,
        diagnostics: inout [HorizontalDiagnostic]
    ) -> [HorizontalBoardDecal] {
        guard !map.isEmpty else {
            return []
        }

        guard let poolURL else {
            diagnostics.append(HorizontalDiagnostic(message: "Project has board decals but no pool directory was available."))
            return []
        }

        var cache = [String: JSONDictionary]()
        var missingIDs = Set<String>()
        let decals = map.inKeyOrder.compactMap { id, item -> HorizontalBoardDecal? in
            guard let decalID = item.string("decal").map(normalizedID),
                  let placement = HorizontalPlacementTransform(json: item.dictionary("placement"), mirrorOverride: item.bool("flip")) else {
                return nil
            }

            guard let decalJSON = loadDecal(decalID, poolURL: poolURL, cache: &cache) else {
                missingIDs.insert(decalID)
                return nil
            }

            return parseSingleBoardDecal(
                id: id,
                decalID: decalID,
                boardDecal: item,
                decalJSON: decalJSON,
                placement: placement,
                nInnerLayers: nInnerLayers
            )
        }

        if !missingIDs.isEmpty {
            diagnostics.append(HorizontalDiagnostic(message: "Could not resolve \(missingIDs.count) board decal files from the project pool."))
        }

        return decals
    }

    /// A board decal drawn from an entry of the board file's `decals` and
    /// the pool item it names, as the loader draws one: what the place-decal
    /// tool shows following the cursor and puts on the board, so it draws as
    /// the file will once read again. Nil for an entry naming no decal or
    /// placement.
    static func boardDecal(
        id: String,
        entry: JSONDictionary,
        decalJSON: JSONDictionary,
        nInnerLayers: Int
    ) -> HorizontalBoardDecal? {
        guard let decalID = entry.string("decal").map(normalizedID),
              let placement = HorizontalPlacementTransform(json: entry.dictionary("placement"), mirrorOverride: entry.bool("flip")) else {
            return nil
        }
        return parseSingleBoardDecal(
            id: id,
            decalID: decalID,
            boardDecal: entry,
            decalJSON: decalJSON,
            placement: placement,
            nInnerLayers: nInnerLayers
        )
    }

    /// The pool decal `decalID` as the loader reads it from the project pool,
    /// for drawing a board decal again at another angle, flip or scale; nil
    /// when the pool has none to read.
    static func poolDecalJSON(_ decalID: String, poolURL: URL) -> JSONDictionary? {
        var cache = [String: JSONDictionary]()
        return loadDecal(decalID, poolURL: poolURL, cache: &cache)
    }

    private static func parseSingleBoardDecal(
        id: String,
        decalID: String,
        boardDecal: JSONDictionary,
        decalJSON: JSONDictionary,
        placement: HorizontalPlacementTransform,
        nInnerLayers: Int
    ) -> HorizontalBoardDecal {
        let scale = boardDecal.double("scale") ?? 1
        let flipped = boardDecal.bool("flip") ?? placement.mirrored
        // Horizon draws a flipped decal as it does a flipped package: with the
        // placement's angle inverted, turned and then mirrored
        // (`Canvas::render(const BoardDecal &)`). That is this placement's
        // mirror-then-turn by the angle as the file has it, so the angle is
        // not inverted again here.
        let renderPlacement = HorizontalPlacementTransform(
            shift: placement.shift,
            angle: placement.angle,
            mirrored: flipped
        )
        let transform: (HorizontalPoint) -> HorizontalPoint = { point in
            renderPlacement.applying(to: point * scale)
        }
        let layerTransform: (Int?) -> Int? = { layer in
            packageLayer(layer, flipped: flipped, nInnerLayers: nInnerLayers)
        }
        let junctions = parseJunctions(from: decalJSON).mapValues(transform)

        return HorizontalBoardDecal(
            id: id,
            decalID: decalID,
            name: decalJSON.string("name") ?? String(decalID.prefix(8)),
            polygons: parseDecalPolygons(
                from: decalJSON.dictionaryMap("polygons"),
                decalID: id,
                transform: transform,
                flipsArcReverse: flipped,
                layerTransform: layerTransform
            ),
            lines: parseDecalLines(
                from: decalJSON.dictionaryMap("lines"),
                decalID: id,
                junctions: junctions,
                scale: scale,
                layerTransform: layerTransform
            ),
            arcs: parseDecalArcs(
                from: decalJSON.dictionaryMap("arcs"),
                decalID: id,
                junctions: junctions,
                scale: scale,
                reverse: flipped,
                layerTransform: layerTransform
            ),
            texts: parseDecalTexts(
                from: decalJSON.dictionaryMap("texts"),
                decalID: id,
                placement: renderPlacement,
                scale: scale,
                layerTransform: layerTransform
            ),
            position: placement.shift,
            angle: placement.angle,
            flip: flipped,
            scale: scale
        )
    }

    private static func parseDecalPolygons(
        from map: [String: JSONDictionary],
        decalID: String,
        transform: (HorizontalPoint) -> HorizontalPoint,
        flipsArcReverse: Bool,
        layerTransform: (Int?) -> Int?
    ) -> [HorizontalPolygon] {
        map.inKeyOrder.compactMap { id, item in
            let vertices = parsePolygonVertexList(
                from: item.dictionaryArray("vertices"),
                transform: transform,
                flipsArcReverse: flipsArcReverse
            )
            guard vertices.count >= 2 else {
                return nil
            }

            return HorizontalPolygon(id: "\(decalID)/polygon/\(id)", polygonVertices: vertices, layer: layerTransform(item.int("layer")))
        }
    }

    private static func parseDecalLines(
        from map: [String: JSONDictionary],
        decalID: String,
        junctions: [String: HorizontalPoint],
        scale: Double,
        layerTransform: (Int?) -> Int?
    ) -> [HorizontalSegment] {
        map.inKeyOrder.compactMap { id, item -> HorizontalSegment? in
            guard let fromID = item.string("from"),
                  let toID = item.string("to"),
                  let from = junctions[fromID],
                  let to = junctions[toID] else {
                return nil
            }

            return HorizontalSegment(
                id: "\(decalID)/line/\(id)",
                from: from,
                to: to,
                width: (item.double("width") ?? 0) * scale,
                layer: layerTransform(item.int("layer"))
            )
        }
    }

    private static func parseDecalArcs(
        from map: [String: JSONDictionary],
        decalID: String,
        junctions: [String: HorizontalPoint],
        scale: Double,
        reverse: Bool,
        layerTransform: (Int?) -> Int?
    ) -> [HorizontalArc] {
        map.inKeyOrder.compactMap { id, item -> HorizontalArc? in
            guard let fromID = item.string("from"),
                  let toID = item.string("to"),
                  let centerID = item.string("center"),
                  let from = junctions[fromID],
                  let to = junctions[toID],
                  let center = junctions[centerID] else {
                return nil
            }

            return HorizontalArc(
                id: "\(decalID)/arc/\(id)",
                from: from,
                to: to,
                center: center,
                width: (item.double("width") ?? 0) * scale,
                layer: layerTransform(item.int("layer")),
                reverse: reverse
            )
        }
    }

    private static func parseDecalTexts(
        from map: [String: JSONDictionary],
        decalID: String,
        placement: HorizontalPlacementTransform,
        scale: Double,
        layerTransform: (Int?) -> Int?
    ) -> [HorizontalText] {
        map.inKeyOrder.compactMap { id, item in
            guard let text = item.string("text"),
                  let textTransform = HorizontalPlacementTransform(json: item.dictionary("placement")) else {
                return nil
            }

            let scaledTextTransform = HorizontalPlacementTransform(
                shift: textTransform.shift * scale,
                angle: textTransform.angle,
                mirrored: textTransform.mirrored
            )
            let transformed = placement.accumulatedBoardText(with: scaledTextTransform)
            return HorizontalText(
                id: "\(decalID)/text/\(id)",
                text: text,
                position: transformed.shift,
                size: (item.double("size") ?? 1_000_000) * scale,
                layer: layerTransform(item.int("layer")),
                angle: transformed.angle,
                mirrored: transformed.mirrored,
                width: (item.double("width") ?? 0) * scale,
                origin: item.horizonTextOrigin(),
                font: item.horizonTextFont(),
                allowUpsideDown: item.bool("allow_upside_down") ?? false
            )
        }
    }

    private static func parsePolygons(from map: [String: JSONDictionary]) -> [HorizontalPolygon] {
        map.inKeyOrder.compactMap { id, item in
            let vertices = parsePolygonVertexList(from: item.dictionaryArray("vertices"))
            guard vertices.count >= 2 else {
                return nil
            }
            return HorizontalPolygon(
                id: id,
                polygonVertices: vertices,
                layer: item.int("layer"),
                parameterClass: item.string("parameter_class") ?? ""
            )
        }
    }

    /// A plane on a net the block doesn't have is left out, as Horizon leaves
    /// it out when it opens the board ("net … not found"), and said so: the
    /// app used to draw it until a board sync dropped it without a word. Its
    /// entry stays in the file for an edit to remove; its polygon is drawn as
    /// a polygon. `blockNetIDs` is nil when there was no block to check against.
    private static func parsePlanes(
        from map: [String: JSONDictionary],
        polygonsByID: [String: HorizontalPolygon],
        planesURL: URL?,
        blockNetIDs: Set<String>? = nil,
        diagnostics: inout [HorizontalDiagnostic]
    ) -> [HorizontalPlane] {
        guard !map.isEmpty else {
            return []
        }

        let fragmentsByPlaneID = loadPlaneFragments(from: planesURL, diagnostics: &diagnostics)
        if fragmentsByPlaneID.isEmpty, planesURL == nil {
            diagnostics.append(HorizontalDiagnostic(message: "Project does not declare planes_filename; showing plane source polygons."))
        }

        return map.inKeyOrder.compactMap { id, item in
            guard let polygonID = item.string("polygon") else {
                return nil
            }

            let fallbackPolygon = polygonsByID[normalizedID(polygonID)]
            let netID = item.string("net").map(normalizedID)
            if let blockNetIDs, !(netID.map(blockNetIDs.contains) ?? false) {
                let layer = fallbackPolygon?.layer.map { " on \(HorizontalBoardLayers.name(for: $0))" } ?? ""
                let net = netID.map { "is on net \($0), which the block doesn't have" } ?? "has no net"
                diagnostics.append(HorizontalDiagnostic(
                    message: "Plane \(id)\(layer) \(net). Horizon leaves such a plane out when it opens the board, and so does Horizontal; remove_plane takes it out of the file."
                ))
                return nil
            }
            let settings = item.dictionary("settings")
            let planeSettings = HorizontalPlaneSettings(json: settings)
            return HorizontalPlane(
                id: id,
                netID: netID,
                polygonID: polygonID,
                layer: fallbackPolygon?.layer,
                priority: item.int("priority") ?? 0,
                fillStyle: settings?.string("fill_style") ?? item.string("fill_style") ?? "solid",
                minWidth: settings?.double("min_width") ?? 0,
                keepOrphans: settings?.bool("keep_orphans") ?? false,
                fragments: fragmentsByPlaneID[normalizedID(id)] ?? [],
                fallbackPolygon: fallbackPolygon,
                fromRules: item.bool("from_rules") ?? true,
                settings: planeSettings
            )
        }
        .sorted { lhs, rhs in
            if lhs.priority == rhs.priority {
                return lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
            }
            return lhs.priority < rhs.priority
        }
    }

    private static func loadPlaneFragments(
        from planesURL: URL?,
        diagnostics: inout [HorizontalDiagnostic]
    ) -> [String: [HorizontalPlaneFragment]] {
        BoardLoadTimer.measure("loadPlaneFragments") {
            guard let planesURL else {
                return [:]
            }

            do {
                let data = try BoardLoadTimer.measure("loadPlaneFragments: load data") {
                    try Data(contentsOf: planesURL)
                }
                let typedResult = try? BoardLoadTimer.measure("loadPlaneFragments: decode typed") {
                    try decodePlaneFragments(from: data)
                }
                if let result = typedResult {
                    return result
                }

                let json = try BoardLoadTimer.measure("loadPlaneFragments: load JSON fallback") {
                    let object = try JSONSerialization.jsonObject(with: data, options: [])
                    guard let dictionary = object as? JSONDictionary else {
                        throw HorizontalJSONError.invalidRoot(planesURL)
                    }
                    return dictionary
                }
                let result = BoardLoadTimer.measure("loadPlaneFragments: parse fragments fallback") {
                    json.dictionaryMap("planes").reduce(into: [String: [HorizontalPlaneFragment]]()) { result, item in
                        result[normalizedID(item.key)] = parsePlaneFragments(from: item.value)
                    }
                }
                return result
            } catch {
                diagnostics.append(HorizontalDiagnostic(message: "Could not load \(planesURL.lastPathComponent): \(error.localizedDescription). Showing plane source polygons."))
                return [:]
            }
        }
    }

    private static func decodePlaneFragments(from data: Data) throws -> [String: [HorizontalPlaneFragment]] {
        let document = try JSONDecoder().decode(PlaneFragmentsDocument.self, from: data)
        var result = [String: [HorizontalPlaneFragment]]()
        result.reserveCapacity(document.planes.count)

        for (planeID, plane) in document.planes {
            let fragments = plane.fragments.compactMap { fragment -> HorizontalPlaneFragment? in
                let paths = fragment.paths.filter { $0.count >= 3 }
                guard !paths.isEmpty else {
                    return nil
                }
                return HorizontalPlaneFragment(paths: paths, orphan: fragment.orphan)
            }
            result[normalizedID(planeID)] = fragments
        }
        return result
    }

    private static func parsePlaneFragments(from json: JSONDictionary) -> [HorizontalPlaneFragment] {
        let rawFragments = json.dictionaryArray("fragments")
        var result = [HorizontalPlaneFragment]()
        result.reserveCapacity(rawFragments.count)

        for fragment in rawFragments {
            let paths = parsePlanePaths(fragment["paths"])
            if !paths.isEmpty {
                result.append(HorizontalPlaneFragment(paths: paths, orphan: fragment.bool("orphan") ?? false))
            }
        }
        return result
    }

    private static func parsePlanePaths(_ value: Any?) -> [[HorizontalPoint]] {
        guard let rawPaths = value as? [Any] else {
            return []
        }

        var paths = [[HorizontalPoint]]()
        paths.reserveCapacity(rawPaths.count)

        for rawPath in rawPaths {
            guard let rawPoints = rawPath as? [Any], rawPoints.count >= 3 else {
                continue
            }

            var points = [HorizontalPoint]()
            points.reserveCapacity(rawPoints.count)
            for rawPoint in rawPoints {
                guard let coordinate = rawPoint as? [Any], coordinate.count >= 2 else {
                    continue
                }

                points.append(
                    HorizontalPoint(
                        x: JSONHelper.doubleValue(coordinate[0]),
                        y: JSONHelper.doubleValue(coordinate[1])
                    )
                )
            }

            if points.count >= 3 {
                paths.append(points)
            }
        }
        return paths
    }

    private static func parseKeepouts(
        from map: [String: JSONDictionary],
        polygonsByID: [String: HorizontalPolygon],
        diagnostics: inout [HorizontalDiagnostic]
    ) -> [HorizontalKeepout] {
        var missingPolygonIDs = Set<String>()
        let keepouts = map.inKeyOrder.compactMap { id, item -> HorizontalKeepout? in
            guard let polygonID = item.string("polygon") else {
                return nil
            }

            guard let polygon = polygonsByID[normalizedID(polygonID)] else {
                missingPolygonIDs.insert(polygonID)
                return nil
            }

            return HorizontalKeepout(
                id: id,
                polygonID: polygonID,
                polygon: polygon,
                keepoutClass: item.string("keepout_class") ?? "",
                allCopperLayers: item.bool("all_cu_layers") ?? false,
                exposedCopperOnly: item.bool("exposed_cu_only") ?? false,
                copperPatchTypes: item["patch_types_cu"] as? [String] ?? []
            )
        }

        if !missingPolygonIDs.isEmpty {
            diagnostics.append(HorizontalDiagnostic(message: "Could not resolve \(missingPolygonIDs.count) keepout polygons."))
        }

        return keepouts
    }

    private static func parseBoardHoles(from map: [String: JSONDictionary], poolURL: URL?) -> [HorizontalHole] {
        map.inKeyOrder.flatMap { id, item -> [HorizontalHole] in
            guard let placement = HorizontalPlacementTransform(json: item.dictionary("placement")) else {
                return []
            }

            if let padstackID = item.string("padstack"),
               let padstackJSON = loadPoolPadstack(padstackID, poolURL: poolURL) {
                return boardHoles(
                    id: id,
                    padstackID: padstackID,
                    padstackJSON: padstackJSON,
                    placement: placement,
                    parameterSet: item.dictionary("parameter_set"),
                    netID: item.string("net")
                )
            }

            guard let diameter = holeDiameter(for: item, parameterSet: item.dictionary("parameter_set")) else {
                return []
            }

            let length = holeLength(for: item, parameterSet: item.dictionary("parameter_set"), diameter: diameter)
            return [HorizontalHole(
                id: id,
                position: placement.shift,
                diameter: diameter,
                length: length,
                shape: holeShape(for: item, length: length, diameter: diameter),
                angle: placement.angle,
                plated: item.bool("plated") ?? false,
                padstackID: item.string("padstack"),
                parameterSet: doubleParameters(item.dictionary("parameter_set"))
            )]
        }
    }

    /// A board hole on a padstack (Horizon's BoardHole), as the board draws
    /// one: each of the padstack's holes, placed by `placement` at
    /// `parameterSet`. A padstack with several holes numbers them
    /// "<id>/hole/<n>"; with one, the hole is the board hole's own id.
    static func boardHoles(
        id: String,
        padstackID: String,
        padstackJSON: JSONDictionary,
        placement: HorizontalPlacementTransform,
        parameterSet: JSONDictionary?,
        netID: String?
    ) -> [HorizontalHole] {
        let holes = padstackHoles(padstackJSON, idPrefix: id, transform: placement, parameterSet: parameterSet)
        return holes.enumerated().map { index, hole in
            var hole = hole
            hole.id = holes.count == 1 ? id : "\(id)/hole/\(index + 1)"
            hole.netID = netID.map(normalizedID)
            hole.padstackID = padstackID
            hole.parameterSet = doubleParameters(parameterSet)
            return hole
        }
    }

    private static func parseVias(
        from map: [String: JSONDictionary],
        junctions: [String: HorizontalPoint],
        viaDefinitions: [String: JSONDictionary],
        padstackDefaults: [String: JSONDictionary] = [:],
        nInnerLayers: Int,
        poolURL: URL?,
        boardParameterSet: JSONDictionary
    ) -> [HorizontalMarker] {
        var maskCache = [String: (top: Double?, bottom: Double?)]()
        return map.inKeyOrder.compactMap { id, item in
            guard let junctionID = item.string("junction"),
                  let position = junctions[junctionID] else {
                return nil
            }

            let parameterSet = viaParameterSet(for: item, viaDefinitions: viaDefinitions)
            // Its sizes as Horizon draws them: what its parameter set leaves
            // out, its padstack's defaults give (`viaEffectiveParameters`).
            let effective = viaEffectiveParameters(parameterSet, item: item, padstackDefaults: padstackDefaults)
            let size = effective?.double("via_diameter") ?? 450_000
            let maskExpansions = viaMaskExpansions(
                padstackID: item.string("padstack"),
                parameterSet: parameterSet,
                viaDiameter: size,
                poolURL: poolURL,
                boardParameterSet: boardParameterSet,
                cache: &maskCache
            )
            return HorizontalMarker(
                id: id,
                position: position,
                size: size,
                holeSize: effective?.double("hole_diameter"),
                layer: nil,
                connectedLayers: viaConnectedLayers(
                    for: item,
                    viaDefinitions: viaDefinitions,
                    nInnerLayers: nInnerLayers
                ),
                // A via's net is its own only when it is pinned (net_set);
                // otherwise the copper it stands on gives it one.
                netID: item.string("net_set").map(normalizedID),
                netSetID: item.string("net_set").map(normalizedID),
                padstackID: item.string("padstack"),
                definitionID: item.string("definition"),
                fromRules: item.bool("from_rules")
                    ?? (item.string("source").map { $0 == "rules" } ?? true),
                parameterSet: doubleParameters(parameterSet),
                topMaskExpansion: maskExpansions.top,
                bottomMaskExpansion: maskExpansions.bottom,
                locked: item.bool("locked") ?? false,
                junctionID: junctionID
            )
        }
    }

    /// Derives a via's solder-mask openings the way Horizon's board expand
    /// does: run the via padstack's parameter program with the via's parameter
    /// set (injecting the rules' `via_solder_mask_expansion` when the via
    /// doesn't carry one) and read the resulting mask-layer shapes back. A
    /// tented padstack (one with no mask shapes) yields nil. horizon-pool's
    /// vias load without a pool, from the copies Horizontal ships; when any
    /// other padstack can't be loaded, the openings fall back to plain
    /// rule-expansion circles on both sides, so a via whose padstack is
    /// nowhere still shows and exports an opening rather than none.
    private static func viaMaskExpansions(
        padstackID: String?,
        parameterSet: JSONDictionary?,
        viaDiameter: Double,
        poolURL: URL?,
        boardParameterSet: JSONDictionary,
        cache: inout [String: (top: Double?, bottom: Double?)]
    ) -> (top: Double?, bottom: Double?) {
        let boardExpansion = boardParameterSet.double("via_solder_mask_expansion") ?? 100_000
        guard let padstackID,
              let padstackJSON = loadPoolPadstack(padstackID, poolURL: poolURL) else {
            return viaMaskExpansions(
                padstackJSON: nil,
                parameterSet: parameterSet ?? [:],
                viaDiameter: viaDiameter,
                boardMaskExpansion: boardExpansion
            )
        }

        let cacheKey = normalizedID(padstackID)
            + "|" + parameterSetCacheKey(parameterSet ?? [:])
            + "|\(viaDiameter)"
        if let cached = cache[cacheKey] {
            return cached
        }

        let result = viaMaskExpansions(
            padstackJSON: padstackJSON,
            parameterSet: parameterSet ?? [:],
            viaDiameter: viaDiameter,
            boardMaskExpansion: boardExpansion
        )
        cache[cacheKey] = result
        return result
    }

    /// A via's openings as the board loads them (`parseVias`): its
    /// padstack's, expanded with the via's own `via_solder_mask_expansion`
    /// or else the rules' (`boardMaskExpansion`), and that expansion on both
    /// sides where the padstack is nowhere (`padstackJSON` nil).
    static func viaMaskExpansions(
        padstackJSON: JSONDictionary?,
        parameterSet: JSONDictionary,
        viaDiameter: Double,
        boardMaskExpansion: Double
    ) -> (top: Double?, bottom: Double?) {
        let ruleExpansion = parameterSet.double("via_solder_mask_expansion") ?? boardMaskExpansion
        guard let padstackJSON else {
            return (ruleExpansion, ruleExpansion)
        }
        return viaMaskExpansions(
            padstackJSON: padstackJSON,
            parameterSet: parameterSet,
            viaDiameter: viaDiameter,
            ruleMaskExpansion: ruleExpansion
        )
    }

    /// `via` with the solder-mask openings its padstack gives a via of its
    /// shape, derived as the board derives a loaded via's, so a via dropped
    /// with it (`BoardTrackRouting.dropVia`) opens the mask on the canvas and
    /// in the fabrication output, which are drawn from the board as edited,
    /// as it will once the project is reopened. The padstack is read as the
    /// board reads it after its next save (`viaPadstack`).
    func viaWithMaskOpenings(_ via: HorizontalBoardViaTemplate, poolURL: URL?) -> HorizontalBoardViaTemplate {
        let parameters = via.viaParameterSet.reduce(into: JSONDictionary()) { result, item in
            result[item.key] = item.value
        }
        let expansions = Self.viaMaskExpansions(
            padstackJSON: Self.viaPadstack(via.padstackID, poolURL: poolURL),
            parameterSet: parameters,
            viaDiameter: via.diameter,
            boardMaskExpansion: ruleViaMaskExpansion
        )
        var via = via
        via.topMaskExpansion = expansions.top
        via.bottomMaskExpansion = expansions.bottom
        return via
    }

    /// Core of the mask-opening derivation, shared by the parse and the
    /// inspector's live padstack switch: expand the padstack's parameter
    /// program and read the mask-layer shapes back as expansions relative to
    /// the via diameter.
    static func viaMaskExpansions(
        padstackJSON: JSONDictionary,
        parameterSet: JSONDictionary,
        viaDiameter: Double,
        ruleMaskExpansion: Double
    ) -> (top: Double?, bottom: Double?) {
        var parameters = parameterSet
        if parameters["via_solder_mask_expansion"] == nil {
            parameters["via_solder_mask_expansion"] = Int(ruleMaskExpansion)
        }
        let expanded = expandedPadstack(padstackJSON, padParameterSet: parameters)

        func expansion(onLayer layer: Int) -> Double? {
            let diameters = expanded.json.dictionaryMap("shapes").values.compactMap { shape -> Double? in
                guard shape.int("layer") == layer else {
                    return nil
                }
                return shapeParameters(for: shape, parameterSet: expanded.parameterSet).max()
            }
            guard let diameter = diameters.max(), diameter > 0 else {
                return nil
            }
            return (diameter - viaDiameter) / 2
        }

        return (
            top: expansion(onLayer: HorizontalBoardLayers.topMask),
            bottom: expansion(onLayer: HorizontalBoardLayers.bottomMask)
        )
    }

    /// Flattens a JSON parameter set into the nanometer values the model
    /// carries; non-numeric entries are dropped (Horizon parameters are int64).
    private static func doubleParameters(_ parameters: JSONDictionary?) -> [String: Double] {
        (parameters ?? [:]).reduce(into: [String: Double]()) { result, item in
            switch item.value {
            case let value as Double:
                result[item.key] = value
            case let value as Int:
                result[item.key] = Double(value)
            case let value as NSNumber:
                result[item.key] = value.doubleValue
            default:
                break
            }
        }
    }

    /// Converts the raw via-definition JSON map into the sidebar-facing models,
    /// sorted by display name for a stable picker order.
    private static func viaDefinitionModels(
        from viaDefinitions: [String: JSONDictionary]
    ) -> [HorizontalViaDefinition] {
        viaDefinitions
            .map { id, definition in
                HorizontalViaDefinition(
                    id: id,
                    name: definition.string("name") ?? String(id.prefix(8)),
                    padstackID: definition.string("padstack"),
                    parameters: doubleParameters(definition.dictionary("parameters")),
                    span: HorizontalViaSpan(json: definition.dictionary("span"))
                )
            }
            .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    private static func parseViaHoles(
        from map: [String: JSONDictionary],
        junctions: [String: HorizontalPoint],
        viaDefinitions: [String: JSONDictionary],
        padstackDefaults: [String: JSONDictionary] = [:]
    ) -> [HorizontalHole] {
        map.inKeyOrder.compactMap { id, item in
            let parameterSet = viaEffectiveParameters(
                viaParameterSet(for: item, viaDefinitions: viaDefinitions), item: item, padstackDefaults: padstackDefaults)
            guard let junctionID = item.string("junction"),
                  let position = junctions[junctionID],
                  let diameter = parameterSet?.double("hole_diameter") else {
                return nil
            }

            return HorizontalHole(
                id: "\(id)/hole",
                position: position,
                diameter: diameter,
                length: diameter,
                shape: .round,
                plated: true,
                netID: item.string("net_set").map(normalizedID)
            )
        }
    }

    /// Harvests a usable via template: prefer a via definition (carries the
    /// pool padstack + default parameters), else clone an existing via's
    /// padstack + parameter_set. Deterministic (sorted) so repeated loads agree.
    private static func parseViaTemplate(
        viasMap: [String: JSONDictionary],
        viaDefinitions: [String: JSONDictionary]
    ) -> HorizontalBoardViaTemplate? {
        if let key = viaDefinitions.keys.sorted().first,
           let definition = viaDefinitions[key],
           let padstack = definition.string("padstack") {
            let parameters = definition.dictionary("parameters")
            return HorizontalBoardViaTemplate(
                padstackID: padstack,
                diameter: parameters?.double("via_diameter") ?? 500_000,
                holeDiameter: parameters?.double("hole_diameter") ?? 200_000
            )
        }
        for key in viasMap.keys.sorted() {
            guard let via = viasMap[key], let padstack = via.string("padstack") else {
                continue
            }
            let parameters = via.dictionary("parameter_set")
            return HorizontalBoardViaTemplate(
                padstackID: padstack,
                diameter: parameters?.double("via_diameter") ?? 500_000,
                holeDiameter: parameters?.double("hole_diameter") ?? 200_000
            )
        }
        return nil
    }

    private static func parseViaDefinitions(from rules: JSONDictionary?) -> [String: JSONDictionary] {
        rules?
            .dictionary("via_definitions")?
            .dictionaryMap("via_definitions")
            .reduce(into: [String: JSONDictionary]()) { result, item in
                result[normalizedID(item.key)] = item.value
            } ?? [:]
    }

    /// The default `parameter_set` of each padstack the board's vias name,
    /// by lowercased id, read once for the load.
    private static func viaPadstackDefaults(for vias: [String: JSONDictionary], poolURL: URL?) -> [String: JSONDictionary] {
        var defaults = [String: JSONDictionary]()
        for padstackID in Set(vias.values.compactMap { $0.string("padstack") }) {
            if let parameters = loadPoolPadstack(padstackID, poolURL: poolURL)?.dictionary("parameter_set") {
                defaults[normalizedID(padstackID)] = parameters
            }
        }
        return defaults
    }

    /// A via's parameters as Horizon draws it: its padstack's defaults, with
    /// what its own parameter set gives over them (`Padstack::apply_parameter_set`).
    /// A via whose set leaves out its hole, as a rule-shaped one written
    /// with only a diameter can, gets the padstack's hole, where it had none
    /// and so no drill on the canvas or in the drill file. Horizon gives such
    /// a via its rule's parameters only when the rules are applied, not when
    /// it opens the board.
    private static func viaEffectiveParameters(
        _ parameterSet: JSONDictionary?,
        item: JSONDictionary,
        padstackDefaults: [String: JSONDictionary]
    ) -> JSONDictionary? {
        guard let padstackID = item.string("padstack"),
              var effective = padstackDefaults[normalizedID(padstackID)] else {
            return parameterSet
        }
        for (key, value) in parameterSet ?? [:] {
            effective[key] = value
        }
        return effective.isEmpty ? nil : effective
    }

    private static func viaParameterSet(
        for via: JSONDictionary,
        viaDefinitions: [String: JSONDictionary]
    ) -> JSONDictionary? {
        var parameters = via.string("definition")
            .map(normalizedID)
            .flatMap { viaDefinitions[$0]?.dictionary("parameters") } ?? [:]

        for (key, value) in via.dictionary("parameter_set") ?? [:] {
            parameters[key] = value
        }

        return parameters.isEmpty ? nil : parameters
    }

    private static func viaConnectedLayers(
        for via: JSONDictionary,
        viaDefinitions: [String: JSONDictionary],
        nInnerLayers: Int
    ) -> [Int] {
        let span = via.dictionary("span")
            ?? via.string("definition").map(normalizedID).flatMap { viaDefinitions[$0]?.dictionary("span") }
        let start = span?.int("start") ?? HorizontalBoardLayers.topCopper
        let end = span?.int("end") ?? HorizontalBoardLayers.bottomCopper
        let lower = min(start, end)
        let upper = max(start, end)
        return boardCopperLayers(nInnerLayers: nInnerLayers).filter { layer in
            lower <= layer && layer <= upper
        }
    }

    private static func boardCopperLayers(nInnerLayers: Int) -> [Int] {
        let innerLayers = nInnerLayers > 0 ? (1...nInnerLayers).map { -$0 } : []
        return [HorizontalBoardLayers.topCopper]
            + innerLayers
            + [HorizontalBoardLayers.bottomCopper]
    }

    private static func parseTexts(
        from map: [String: JSONDictionary],
        excluding excludedIDs: Set<String> = [],
        context: BoardTextContext = BoardTextContext()
    ) -> [HorizontalText] {
        map.inKeyOrder.compactMap { id, item in
            guard !excludedIDs.contains(normalizedID(id)) else {
                return nil
            }

            return parseAbsoluteText(id: id, item: item, context: context)
        }
    }

    private static func parseAbsoluteText(
        id: String,
        item: JSONDictionary,
        context: BoardTextContext
    ) -> HorizontalText? {
        guard let placement = HorizontalPlacementTransform(json: item.dictionary("placement")),
              let text = item.string("text") else {
            return nil
        }

        let substitutedText = substituteText(text, context: context)
        guard !substitutedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let textPlacement = HorizontalPlacementTransform.identity.accumulatedText(with: placement)
        return HorizontalText(
            id: id,
            text: substitutedText,
            position: textPlacement.shift,
            size: item.double("size") ?? 1_000_000,
            layer: item.int("layer"),
            angle: textPlacement.angle,
            mirrored: textPlacement.mirrored,
            width: item.double("width") ?? 0,
            origin: item.horizonTextOrigin(),
            font: item.horizonTextFont(),
            allowUpsideDown: item.bool("allow_upside_down") ?? false,
            placeholder: placeholder(stored: text, drawn: substitutedText)
        )
    }

    /// Kept so a save can write the stored form back rather than what it drew.
    private static func placeholder(stored: String, drawn: String) -> HorizontalTextPlaceholder? {
        stored == drawn ? nil : HorizontalTextPlaceholder(stored: stored, drawn: drawn)
    }

    private static func parsePackageGeometry(
        from packageMap: [String: JSONDictionary],
        poolURL: URL?,
        componentInfo: [String: BoardComponentInfo],
        boardTexts: [String: JSONDictionary],
        titleValues: [String: String],
        nInnerLayers: Int,
        boardParameterSet: JSONDictionary,
        diagnostics: inout [HorizontalDiagnostic]
    ) -> HorizontalPackageGeometry {
        guard !packageMap.isEmpty else {
            return .empty
        }

        guard let poolURL else {
            return .empty
        }

        guard !componentInfo.isEmpty else {
            return .empty
        }

        var result = HorizontalPackageGeometry.empty
        let boardTextsByID = BoardLoadTimer.measure("package geometry: index board texts") {
            boardTexts.reduce(into: [String: JSONDictionary]()) { result, item in
                result[normalizedID(item.key)] = item.value
            }
        }
        var packageCache = [String: JSONDictionary]()
        var padstackCache = [String: JSONDictionary]()
        var missingPadstackCache = Set<String>()
        var expandedPadstackCache = [String: HorizontalExpandedPadstack]()
        var padstackShapeTemplateCache = [String: PadstackShapeGeometry]()
        var partPadGatePinPathCache = [String: [String: String]]()
        var missingPartPadGatePinPaths = Set<String>()
        var partPackageIDCache = [String: String]()
        var missingPartPackageIDs = Set<String>()
        var missingPackageIDs = Set<String>()

        for (boardPackageID, boardPackage) in packageMap.inKeyOrder {
            guard let componentID = boardPackage.string("component").map(normalizedID),
                  let component = componentInfo[componentID],
                  let partID = component.partID else {
                continue
            }

            guard let placement = HorizontalPlacementTransform(
                json: boardPackage.dictionary("placement"),
                mirrorOverride: boardPackage.bool("flip")
            ) else {
                continue
            }

            guard let packageSelection = BoardLoadTimer.measure("package geometry: resolve package", {
                resolvedBoardPackage(
                    for: partID,
                    boardPackage: boardPackage,
                    poolURL: poolURL,
                    cache: &packageCache,
                    partPackageIDCache: &partPackageIDCache,
                    missingPartPackageIDs: &missingPartPackageIDs
                )
            }) else {
                if let packageID = boardPackage.string("alternate_package").map(normalizedID)
                    ?? resolvePackageID(
                        for: partID,
                        poolURL: poolURL,
                        cache: &partPackageIDCache,
                        missingCache: &missingPartPackageIDs
                    ) {
                    missingPackageIDs.insert(packageID)
                }
                continue
            }

            result.append(
                BoardLoadTimer.measure("package geometry: parse single package") {
                    parseSinglePackageGeometry(
                        boardPackageID: boardPackageID,
                        packageID: packageSelection.packageID,
                        boardPackage: boardPackage,
                        packageJSON: packageSelection.packageJSON,
                        packageTransform: placement,
                        component: component,
                        boardTexts: boardTextsByID,
                        titleValues: titleValues,
                        poolURL: poolURL,
                        nInnerLayers: nInnerLayers,
                        boardParameterSet: boardParameterSet,
                        padstackCache: &padstackCache,
                        missingPadstackCache: &missingPadstackCache,
                        expandedPadstackCache: &expandedPadstackCache,
                        padstackShapeTemplateCache: &padstackShapeTemplateCache,
                        partPadGatePinPathCache: &partPadGatePinPathCache,
                        missingPartPadGatePinPaths: &missingPartPadGatePinPaths
                    )
                }
            )
        }

        if !missingPackageIDs.isEmpty {
            diagnostics.append(HorizontalDiagnostic(message: "Could not resolve \(missingPackageIDs.count) package footprint files from the project pool."))
        }

        return result
    }

    private static func loadBlockMetadata(
        from blockURL: URL?,
        poolURL: URL?,
        diagnostics: inout [HorizontalDiagnostic]
    ) -> BoardBlockMetadata {
        guard let blockURL else {
            return BoardBlockMetadata()
        }

        do {
            return try parseBlockMetadata(from: blockURL, poolURL: poolURL)
        } catch {
            diagnostics.append(HorizontalDiagnostic(message: "Could not load board metadata from \(blockURL.lastPathComponent): \(error.localizedDescription)"))
            return BoardBlockMetadata()
        }
    }

    private static func parseBlockMetadata(from blockURL: URL, poolURL: URL?) throws -> BoardBlockMetadata {
        parseBlockMetadata(from: try JSONHelper.loadDictionary(from: blockURL), poolURL: poolURL)
    }

    private static func parseBlockMetadata(from json: JSONDictionary, poolURL: URL?) -> BoardBlockMetadata {
        var packageCache = [String: JSONDictionary]()
        var partDetailsCache = [String: PartDetails]()
        var missingPartDetails = Set<String>()
        let components = json.dictionaryMap("components").reduce(into: [String: BoardComponentInfo]()) { result, item in
            let value = item.value
            let componentID = normalizedID(item.key)
            let partID = value.string("part").map(normalizedID)
            let partDetails = partID.flatMap { partID in
                poolURL.flatMap {
                    loadPartDetails(
                        partID,
                        poolURL: $0,
                        packageCache: &packageCache,
                        detailsCache: &partDetailsCache,
                        missingDetails: &missingPartDetails
                    )
                }
            }
            let componentValue = partDetails?.value ?? value.string("value") ?? ""
            let connections = parseConnectionNetIDs(from: value.dictionaryMap("connections"))
            let componentInfo = BoardComponentInfo(
                partID: partID,
                refdes: value.string("refdes") ?? "",
                value: componentValue,
                noPopulate: value.bool("nopopulate") ?? false,
                connections: connections,
                details: HorizontalComponentDetails(
                    componentID: componentID,
                    refdes: value.string("refdes") ?? "",
                    value: componentValue,
                    partID: partID,
                    noPopulate: value.bool("nopopulate") ?? false,
                    mpn: partDetails?.mpn,
                    manufacturer: partDetails?.manufacturer,
                    packageName: partDetails?.packageName,
                    description: partDetails?.description,
                    datasheet: partDetails?.datasheet,
                    connections: connections,
                    excludeFromBOM: partDetails?.part.excludeFromBOM ?? false,
                    excludeFromPnP: partDetails?.part.excludeFromPnP ?? false
                )
            )
            result[componentID] = componentInfo
        }
        let netClassNames = parseNetClassNames(from: json.dictionaryMap("net_classes"))
        var netDetails = json.dictionaryMap("nets").reduce(into: [String: HorizontalNetDetails]()) { result, item in
            let netID = normalizedID(item.key)
            let netClassID = item.value.string("net_class").map(normalizedID)
            result[netID] = HorizontalNetDetails(
                id: netID,
                name: item.value.string("name") ?? String(item.key.prefix(8)),
                netClassID: netClassID,
                netClassName: netClassID.flatMap { netClassNames[$0] },
                isPower: item.value.bool("is_power") ?? false,
                isPort: item.value.bool("is_port") ?? false,
                portDirection: item.value.string("port_direction"),
                powerSymbolStyle: item.value.string("power_symbol_style")
            )
        }
        // Each net's partner: the board routes and tunes a pair together.
        HorizontalDiffpairs.annotate(&netDetails, nets: json.dictionaryMap("nets"))

        let netTies = json.dictionaryMap("net_ties").inKeyOrder.map { id, item -> HorizontalNetTieDetails in
            let primary = item.string("net_primary").map(normalizedID)
            let secondary = item.string("net_secondary").map(normalizedID)
            func name(_ net: String?) -> String {
                nonEmpty(net.flatMap { netDetails[$0]?.name }) ?? net.map { String($0.prefix(8)) } ?? "no net"
            }
            return HorizontalNetTieDetails(id: normalizedID(id), primaryID: primary, secondaryID: secondary,
                                           primaryName: name(primary), secondaryName: name(secondary))
        }.sorted { $0.id < $1.id }

        return BoardBlockMetadata(
            components: components,
            netDetails: netDetails,
            netTies: netTies,
            titleValues: parseProjectMeta(from: json.dictionary("project_meta")),
            isLoaded: true
        )
    }

    private static func parseProjectMeta(from json: JSONDictionary?) -> [String: String] {
        guard let json else {
            return [:]
        }

        return json.reduce(into: [String: String]()) { result, item in
            guard let value = stringValue(item.value) else {
                return
            }
            result[item.key] = value
        }
    }

    private static func parseNetClassNames(from map: [String: JSONDictionary]) -> [String: String] {
        map.reduce(into: [String: String]()) { result, item in
            if let name = item.value.string("name").flatMap(nonEmpty) {
                result[normalizedID(item.key)] = name
            }
        }
    }

    private static func parseConnectionNetIDs(from map: [String: JSONDictionary]) -> [String: String] {
        map.reduce(into: [String: String]()) { result, connection in
            if let netID = connection.value.string("net").map(normalizedID) {
                result[normalizedUUIDPath(connection.key)] = netID
            }
        }
    }

    private static let zeroUUID = "00000000-0000-0000-0000-000000000000"
    private static let legacyModelUUID = "96c366ee-a963-41a0-9cc8-54c646979695"

    private static func resolvedPackage3DModel(
        for boardPackage: JSONDictionary,
        component: BoardComponentInfo?,
        poolURL: URL,
        packageCache: inout [String: JSONDictionary],
        partPackageIDCache: inout [String: String],
        missingPartPackageIDs: inout Set<String>,
        packageModelMapCache: inout [String: [String: JSONDictionary]],
        partModelIDCache: inout [String: String],
        missingPartModelIDs: inout Set<String>,
        package3DModelCache: inout [String: HorizontalPackage3DModel],
        missingPackage3DModels: inout Set<String>,
        modelFileURLCache: inout [String: URL],
        missingModelFileURLs: inout Set<String>
    ) -> (packageID: String, modelID: String, model: HorizontalPackage3DModel)? {
        guard let component,
              let partID = component.partID else {
            return nil
        }

        let packageID = boardPackage.string("alternate_package").map(normalizedID)
            ?? resolvePackageID(
                for: partID,
                poolURL: poolURL,
                cache: &partPackageIDCache,
                missingCache: &missingPartPackageIDs
            )
        guard let packageID,
              let packageJSON = loadPackage(packageID, poolURL: poolURL, cache: &packageCache) else {
            return nil
        }

        let modelMap = BoardLoadTimer.measure("placements: package 3D model map") {
            package3DModelMap(
                for: packageID,
                packageJSON: packageJSON,
                cache: &packageModelMapCache
            )
        }
        guard !modelMap.isEmpty else {
            return nil
        }

        let alternateSingleModelID: String?
        if boardPackage.string("alternate_package") != nil,
           modelMap.count == 1 {
            alternateSingleModelID = modelMap.keys.first
        } else {
            alternateSingleModelID = nil
        }

        let partModelID = BoardLoadTimer.measure("placements: resolve part model") {
            resolvePartModelID(
                for: partID,
                poolURL: poolURL,
                cache: &partModelIDCache,
                missingCache: &missingPartModelIDs
            )
        }
        let candidateModelIDs = [
            boardPackage.string("model").map(normalizedID),
            alternateSingleModelID,
            partModelID,
            packageJSON.string("default_model").map(normalizedID),
            modelMap.keys.min()
        ]

        for candidateModelID in candidateModelIDs {
            guard let modelID = candidateModelID,
                  !isZeroUUID(modelID),
                  let modelJSON = modelMap[modelID],
                  let model = BoardLoadTimer.measure("placements: parse 3D model", {
                    parsePackage3DModel(
                        modelID,
                        from: modelJSON,
                        poolURL: poolURL,
                        cacheKey: "\(packageID)/\(modelID)",
                        modelCache: &package3DModelCache,
                        missingModelCache: &missingPackage3DModels,
                        modelFileURLCache: &modelFileURLCache,
                        missingModelFileURLs: &missingModelFileURLs
                    )
                  }) else {
                continue
            }
            return (packageID, modelID, model)
        }

        return nil
    }

    private static func package3DModelMap(
        for packageID: String,
        packageJSON: JSONDictionary,
        cache: inout [String: [String: JSONDictionary]]
    ) -> [String: JSONDictionary] {
        let packageID = normalizedID(packageID)
        if let cached = cache[packageID] {
            return cached
        }

        let modelMap = package3DModelMap(from: packageJSON)
        cache[packageID] = modelMap
        return modelMap
    }

    private static func package3DModelMap(from packageJSON: JSONDictionary) -> [String: JSONDictionary] {
        var modelMap = packageJSON.dictionaryMap("models").reduce(into: [String: JSONDictionary]()) { result, item in
            result[normalizedID(item.key)] = item.value
        }

        if modelMap.isEmpty,
           let legacyFilename = packageJSON.string("model_filename").flatMap(nonEmpty) {
            modelMap[legacyModelUUID] = [
                "filename": legacyFilename,
                "x": 0,
                "y": 0,
                "z": 0,
                "roll": 0,
                "pitch": 0,
                "yaw": 0
            ]
        }

        return modelMap
    }

    private static func parsePackage3DModel(
        _ modelID: String,
        from modelJSON: JSONDictionary,
        poolURL: URL,
        cacheKey: String,
        modelCache: inout [String: HorizontalPackage3DModel],
        missingModelCache: inout Set<String>,
        modelFileURLCache: inout [String: URL],
        missingModelFileURLs: inout Set<String>
    ) -> HorizontalPackage3DModel? {
        if let cached = modelCache[cacheKey] {
            return cached
        }
        guard !missingModelCache.contains(cacheKey) else {
            return nil
        }

        guard let filename = modelJSON.string("filename").flatMap(nonEmpty),
              let fileURL = modelFileURL(
                filename: filename,
                poolURL: poolURL,
                cache: &modelFileURLCache,
                missingCache: &missingModelFileURLs
              ) else {
            missingModelCache.insert(cacheKey)
            return nil
        }

        let model = HorizontalPackage3DModel(
            id: modelID,
            filename: filename,
            fileURL: fileURL,
            x: modelJSON.double("x") ?? 0,
            y: modelJSON.double("y") ?? 0,
            z: modelJSON.double("z") ?? 0,
            roll: modelJSON.int("roll") ?? 0,
            pitch: modelJSON.int("pitch") ?? 0,
            yaw: modelJSON.int("yaw") ?? 0,
            heightTop: modelJSON.double("height_top") ?? 0,
            heightBottom: modelJSON.double("height_bot") ?? 0
        )
        modelCache[cacheKey] = model
        return model
    }

    private static func modelFileURL(
        filename: String,
        poolURL: URL,
        cache: inout [String: URL],
        missingCache: inout Set<String>
    ) -> URL? {
        let cacheKey = "\(poolURL.path)\u{0}\(filename)"
        if let cached = cache[cacheKey] {
            return cached
        }
        guard !missingCache.contains(cacheKey) else {
            return nil
        }

        guard let fileURL = modelFileURL(filename: filename, poolURL: poolURL) else {
            missingCache.insert(cacheKey)
            return nil
        }

        cache[cacheKey] = fileURL
        return fileURL
    }

    private static func modelFileURL(filename: String, poolURL: URL) -> URL? {
        let candidateURL: URL
        if filename.hasPrefix("/") {
            candidateURL = URL(fileURLWithPath: filename)
        } else {
            candidateURL = filename
                .split(separator: "/")
                .reduce(poolURL) { url, component in
                    url.appendingPathComponent(String(component))
                }
        }

        return existingFileURL(candidateURL)
    }

    private static func resolvePartModelID(
        for partID: String,
        poolURL: URL,
        visited: Set<String> = []
    ) -> String? {
        var cache = [String: String]()
        var missingCache = Set<String>()
        return resolvePartModelID(
            for: partID,
            poolURL: poolURL,
            cache: &cache,
            missingCache: &missingCache,
            visited: visited
        )
    }

    private static func resolvePartModelID(
        for partID: String,
        poolURL: URL,
        cache: inout [String: String],
        missingCache: inout Set<String>,
        visited: Set<String> = []
    ) -> String? {
        let partID = normalizedID(partID)
        if let cached = cache[partID] {
            return cached
        }
        guard !missingCache.contains(partID),
              !visited.contains(partID),
              let partJSON = loadPart(partID, poolURL: poolURL) else {
            missingCache.insert(partID)
            return nil
        }

        if partJSON.bool("inherit_model") ?? true,
           let basePartID = partJSON.string("base") {
            guard let modelID = resolvePartModelID(
                for: basePartID,
                poolURL: poolURL,
                cache: &cache,
                missingCache: &missingCache,
                visited: visited.union([partID])
            ) else {
                missingCache.insert(partID)
                return nil
            }
            cache[partID] = modelID
            return modelID
        }

        guard let modelID = partJSON.string("model").map(normalizedID) else {
            missingCache.insert(partID)
            return nil
        }

        cache[partID] = modelID
        return modelID
    }

    private static func isZeroUUID(_ id: String) -> Bool {
        normalizedID(id) == zeroUUID
    }

    private static func loadPartPadNetIDs(
        partID: String,
        component: BoardComponentInfo,
        poolURL: URL,
        cache: inout [String: [String: String]],
        missingCache: inout Set<String>
    ) -> [String: String] {
        guard !component.connections.isEmpty else {
            return [:]
        }

        let padGatePinPaths = loadPartPadGatePinPaths(
            partID: partID,
            poolURL: poolURL,
            cache: &cache,
            missingCache: &missingCache
        )

        return padGatePinPaths.reduce(into: [String: String]()) { result, item in
            if let netID = component.connections[item.value] {
                result[item.key] = netID
            }
        }
    }

    private static func loadPartPadGatePinPaths(
        partID: String,
        poolURL: URL,
        cache: inout [String: [String: String]],
        missingCache: inout Set<String>,
        visited: Set<String> = []
    ) -> [String: String] {
        let partID = normalizedID(partID)
        if let cached = cache[partID] {
            return cached
        }
        guard !missingCache.contains(partID) else {
            return [:]
        }
        guard !visited.contains(partID) else {
            return [:]
        }

        guard let partJSON = loadPart(partID, poolURL: poolURL) else {
            missingCache.insert(partID)
            return [:]
        }

        let basePartID = partJSON.string("base")
        var result = basePartID.map {
            loadPartPadGatePinPaths(
                partID: $0,
                poolURL: poolURL,
                cache: &cache,
                missingCache: &missingCache,
                visited: visited.union([partID])
            )
        } ?? [:]

        if basePartID == nil {
            partJSON.dictionaryMap("pad_map").forEach { item in
                guard let gateID = item.value.string("gate"),
                      let pinID = item.value.string("pin") else {
                    return
                }

                let padName = item.value.string("pad") ?? item.key
                let gatePinPath = normalizedUUIDPath("\(gateID)/\(pinID)")
                result[normalizedID(padName)] = gatePinPath
            }
        }

        cache[partID] = result
        return result
    }

    private static func loadPart(_ partID: String, poolURL: URL) -> JSONDictionary? {
        let candidatePartURL = poolURL
            .appendingPathComponent("parts")
            .appendingPathComponent("cache")
            .appendingPathComponent("\(normalizedID(partID)).json")

        guard let partURL = existingFileURL(candidatePartURL)
                ?? HorizontalProjectPoolIndex.url(.part, partID, poolURL: poolURL) else {
            return nil
        }

        return try? JSONHelper.loadDictionary(from: partURL)
    }

    private static func loadPartDetails(
        _ partID: String,
        poolURL: URL,
        packageCache: inout [String: JSONDictionary],
        detailsCache: inout [String: PartDetails],
        missingDetails: inout Set<String>
    ) -> PartDetails? {
        let partID = normalizedID(partID)
        if let cached = detailsCache[partID] {
            return cached
        }
        guard !missingDetails.contains(partID),
              let partJSON = loadPart(partID, poolURL: poolURL) else {
            missingDetails.insert(partID)
            return nil
        }

        let baseDetails = partJSON.string("base").flatMap {
            loadPartDetails(
                $0,
                poolURL: poolURL,
                packageCache: &packageCache,
                detailsCache: &detailsCache,
                missingDetails: &missingDetails
            )
        }
        let packageID = baseDetails == nil ? partJSON.string("package").map(normalizedID) : nil
        let packageName = packageID
            .flatMap { loadPackage($0, poolURL: poolURL, cache: &packageCache) }?
            .string("name")
            ?? baseDetails?.packageName
        let part = HorizontalPartRecord(json: partJSON).resolved(base: baseDetails?.part)

        let details = PartDetails(
            value: nonEmpty(part.displayValue),
            mpn: nonEmpty(part.mpn),
            manufacturer: nonEmpty(part.manufacturer),
            packageName: packageName,
            description: nonEmpty(part.description),
            datasheet: nonEmpty(part.datasheet),
            part: part
        )
        detailsCache[partID] = details
        return details
    }

    private static func resolvePackageID(
        for partID: String,
        poolURL: URL
    ) -> String? {
        var cache = [String: String]()
        var missingCache = Set<String>()
        return resolvePackageID(
            for: partID,
            poolURL: poolURL,
            cache: &cache,
            missingCache: &missingCache
        )
    }

    private static func resolvePackageID(
        for partID: String,
        poolURL: URL,
        cache: inout [String: String],
        missingCache: inout Set<String>,
        visited: Set<String> = []
    ) -> String? {
        let partID = normalizedID(partID)
        if let cached = cache[partID] {
            return cached
        }
        guard !missingCache.contains(partID),
              !visited.contains(partID) else {
            return nil
        }

        let candidatePartURL = poolURL
            .appendingPathComponent("parts")
            .appendingPathComponent("cache")
            .appendingPathComponent("\(partID).json")

        guard let partURL = existingFileURL(candidatePartURL)
                ?? HorizontalProjectPoolIndex.url(.part, partID, poolURL: poolURL) else {
            missingCache.insert(partID)
            return nil
        }

        guard let partJSON = try? JSONHelper.loadDictionary(from: partURL) else {
            missingCache.insert(partID)
            return nil
        }

        if let basePartID = partJSON.string("base") {
            guard let packageID = resolvePackageID(
                for: normalizedID(basePartID),
                poolURL: poolURL,
                cache: &cache,
                missingCache: &missingCache,
                visited: visited.union([normalizedID(partID)])
            ) else {
                missingCache.insert(partID)
                return nil
            }
            cache[partID] = packageID
            return packageID
        }

        if let packageID = partJSON.string("package") {
            let packageID = normalizedID(packageID)
            cache[partID] = packageID
            return packageID
        }

        missingCache.insert(partID)
        return nil
    }

    private static func resolvedBoardPackage(
        for partID: String,
        boardPackage: JSONDictionary,
        poolURL: URL,
        cache: inout [String: JSONDictionary],
        partPackageIDCache: inout [String: String],
        missingPartPackageIDs: inout Set<String>
    ) -> (packageID: String, packageJSON: JSONDictionary)? {
        guard let primaryPackageID = resolvePackageID(
                for: partID,
                poolURL: poolURL,
                cache: &partPackageIDCache,
                missingCache: &missingPartPackageIDs
              ),
              let primaryPackageJSON = loadPackage(primaryPackageID, poolURL: poolURL, cache: &cache) else {
            return nil
        }

        guard let alternatePackageID = boardPackage.string("alternate_package").map(normalizedID) else {
            return (primaryPackageID, primaryPackageJSON)
        }

        guard let alternatePackageJSON = loadPackage(alternatePackageID, poolURL: poolURL, cache: &cache),
              let remappedPackageJSON = remappedAlternatePackage(
                primaryPackageID: primaryPackageID,
                primaryPackageJSON: primaryPackageJSON,
                alternatePackageID: alternatePackageID,
                alternatePackageJSON: alternatePackageJSON,
                poolURL: poolURL
              ) else {
            return (primaryPackageID, primaryPackageJSON)
        }

        return (alternatePackageID, remappedPackageJSON)
    }

    private static func remappedAlternatePackage(
        primaryPackageID: String,
        primaryPackageJSON: JSONDictionary,
        alternatePackageID: String,
        alternatePackageJSON: JSONDictionary,
        poolURL: URL
    ) -> JSONDictionary? {
        let primaryPads = primaryPackageJSON.dictionaryMap("pads")
        let alternatePads = alternatePackageJSON.dictionaryMap("pads")
        var primaryPadIDsByName = [String: String]()
        var padstackMechanical = [String: Bool]()

        for (padID, pad) in primaryPads {
            guard !isMechanicalPad(pad, packageID: primaryPackageID, poolURL: poolURL, cache: &padstackMechanical) else {
                continue
            }
            guard let padName = pad.string("name").flatMap(nonEmpty),
                  primaryPadIDsByName[padName] == nil else {
                return nil
            }
            primaryPadIDsByName[padName] = normalizedID(padID)
        }

        var alternatePadNames = Set<String>()
        var remappedPads = [String: Any]()

        for (padID, pad) in alternatePads {
            if isMechanicalPad(pad, packageID: alternatePackageID, poolURL: poolURL, cache: &padstackMechanical) {
                remappedPads[normalizedID(padID)] = pad
                continue
            }

            guard let padName = pad.string("name").flatMap(nonEmpty),
                  alternatePadNames.insert(padName).inserted,
                  let primaryPadID = primaryPadIDsByName[padName] else {
                return nil
            }

            remappedPads[primaryPadID] = pad
        }

        guard Set(primaryPadIDsByName.keys) == alternatePadNames else {
            return nil
        }

        var packageJSON = alternatePackageJSON
        packageJSON["pads"] = remappedPads
        return packageJSON
    }

    private static func isMechanicalPad(
        _ pad: JSONDictionary,
        packageID: String,
        poolURL: URL,
        cache: inout [String: Bool]
    ) -> Bool {
        guard let padstackID = pad.string("padstack").map(normalizedID) else {
            return false
        }

        let cacheKey = "\(normalizedID(packageID))/\(padstackID)"
        if let cached = cache[cacheKey] {
            return cached
        }

        let isMechanical = loadPadstack(padstackID, packageID: packageID, poolURL: poolURL)?
            .string("padstack_type") == "mechanical"
        cache[cacheKey] = isMechanical
        return isMechanical
    }

    private static func boardRuleParameterSet(from rules: JSONDictionary?) -> JSONDictionary {
        let parameters = rules?.dictionary("parameters") ?? [:]
        return [
            "courtyard_expansion": parameters.int("courtyard_expansion") ?? 250_000,
            "paste_mask_contraction": parameters.int("paste_mask_contraction") ?? 0,
            "solder_mask_expansion": parameters.int("solder_mask_expansion") ?? 100_000,
            "via_solder_mask_expansion": parameters.int("via_solder_mask_expansion") ?? 100_000,
            "hole_solder_mask_expansion": parameters.int("hole_solder_mask_expansion") ?? 100_000
        ]
    }

    private static func resolvedPackageParameterSet(
        packageJSON: JSONDictionary,
        boardParameterSet: JSONDictionary
    ) -> JSONDictionary {
        var parameters = packageJSON.dictionary("parameter_set") ?? [:]
        let fixed = stringSet(packageJSON["parameters_fixed"])
        copyParameters(
            from: boardParameterSet,
            to: &parameters,
            keys: [
                "courtyard_expansion",
                "solder_mask_expansion",
                "paste_mask_contraction",
                "hole_solder_mask_expansion"
            ],
            fixed: fixed
        )
        return parameters
    }

    private static func resolvedPadParameterSet(
        padJSON: JSONDictionary,
        packageParameterSet: JSONDictionary
    ) -> JSONDictionary {
        var parameters = padJSON.dictionary("parameter_set") ?? [:]
        copyParameters(
            from: packageParameterSet,
            to: &parameters,
            keys: [
                "solder_mask_expansion",
                "paste_mask_contraction",
                "hole_solder_mask_expansion"
            ],
            fixed: stringSet(padJSON["parameters_fixed"])
        )
        return parameters
    }

    private static func resolvedPadstackParameterSet(
        padstackJSON: JSONDictionary,
        padParameterSet: JSONDictionary
    ) -> JSONDictionary {
        var parameters = padstackJSON.dictionary("parameter_set") ?? [:]
        copyParameters(
            from: padParameterSet,
            to: &parameters,
            keys: [
                "pad_height",
                "pad_width",
                "pad_diameter",
                "solder_mask_expansion",
                "paste_mask_contraction",
                "hole_diameter",
                "hole_length",
                "courtyard_expansion",
                "via_diameter",
                "hole_solder_mask_expansion",
                "via_solder_mask_expansion",
                "hole_annular_ring",
                "corner_radius"
            ],
            fixed: []
        )
        return parameters
    }

    private static func copyParameters(
        from source: JSONDictionary,
        to destination: inout JSONDictionary,
        keys: [String],
        fixed: Set<String>
    ) {
        for key in keys where !fixed.contains(key) {
            if let value = source[key] {
                destination[key] = value
            }
        }
    }

    private static func stringSet(_ value: Any?) -> Set<String> {
        Set((value as? [Any])?.compactMap { $0 as? String } ?? [])
    }

    private static func loadPackage(
        _ packageID: String,
        poolURL: URL,
        cache: inout [String: JSONDictionary]
    ) -> JSONDictionary? {
        let packageID = normalizedID(packageID)
        if let cached = cache[packageID] {
            return cached
        }

        guard let packageDirectory = packageDirectory(for: packageID, poolURL: poolURL) else {
            return nil
        }

        let packageURL = packageDirectory.appendingPathComponent("package.json")

        guard let packageJSON = try? JSONHelper.loadDictionary(from: packageURL) else {
            return nil
        }

        cache[packageID] = packageJSON
        return packageJSON
    }

    private static func loadDecal(
        _ decalID: String,
        poolURL: URL,
        cache: inout [String: JSONDictionary]
    ) -> JSONDictionary? {
        let decalID = normalizedID(decalID)
        if let cached = cache[decalID] {
            return cached
        }

        let decalURL = poolURL
            .appendingPathComponent("decals")
            .appendingPathComponent("cache")
            .appendingPathComponent("\(decalID).json")

        guard let existingURL = existingFileURL(decalURL) ?? HorizontalProjectPoolIndex.url(.decal, decalID, poolURL: poolURL),
              let decalJSON = try? JSONHelper.loadDictionary(from: existingURL) else {
            return nil
        }

        cache[decalID] = decalJSON
        return decalJSON
    }

    private static func parseSinglePackageGeometry(
        boardPackageID: String,
        packageID: String,
        boardPackage: JSONDictionary,
        packageJSON: JSONDictionary,
        packageTransform: HorizontalPlacementTransform,
        component: BoardComponentInfo,
        boardTexts: [String: JSONDictionary],
        titleValues: [String: String],
        poolURL: URL,
        nInnerLayers: Int,
        boardParameterSet: JSONDictionary,
        padstackCache: inout [String: JSONDictionary],
        missingPadstackCache: inout Set<String>,
        expandedPadstackCache: inout [String: HorizontalExpandedPadstack],
        padstackShapeTemplateCache: inout [String: PadstackShapeGeometry],
        partPadGatePinPathCache: inout [String: [String: String]],
        missingPartPadGatePinPaths: inout Set<String>
    ) -> HorizontalPackageGeometry {
        var expandedPackageJSON = packageJSON
        let packageParameterSet = BoardLoadTimer.measure("package geometry: resolve package parameters") {
            resolvedPackageParameterSet(
                packageJSON: packageJSON,
                boardParameterSet: boardParameterSet
            )
        }
        BoardLoadTimer.measure("package geometry: apply package parameter program") {
            HorizontalParameterProgramEvaluator.apply(
                program: expandedPackageJSON.string("parameter_program"),
                parameters: packageParameterSet,
                to: &expandedPackageJSON
            )
        }

        let localJunctions = BoardLoadTimer.measure("package geometry: parse package junctions") {
            parseJunctions(from: expandedPackageJSON)
        }
        let transformedJunctions = BoardLoadTimer.measure("package geometry: transform package junctions") {
            localJunctions.mapValues(packageTransform.applying)
        }
        let padNetIDsByName = BoardLoadTimer.measure("package geometry: resolve pad net map") {
            component.partID.map {
                loadPartPadNetIDs(
                    partID: $0,
                    component: component,
                    poolURL: poolURL,
                    cache: &partPadGatePinPathCache,
                    missingCache: &missingPartPadGatePinPaths
                )
            } ?? [:]
        }
        let packagePads = BoardLoadTimer.measure("package geometry: parse package pads") {
            parsePackagePads(
                from: expandedPackageJSON.dictionaryMap("pads"),
                boardPackageID: boardPackageID,
                packageID: packageID,
                packageTransform: packageTransform,
                padNetIDsByName: padNetIDsByName,
                poolURL: poolURL,
                nInnerLayers: nInnerLayers,
                packageParameterSet: packageParameterSet,
                padstackCache: &padstackCache,
                missingPadstackCache: &missingPadstackCache,
                expandedPadstackCache: &expandedPadstackCache,
                padstackShapeTemplateCache: &padstackShapeTemplateCache
            )
        }
        // omit_silkscreen / omit_outline are NOT filtered at load — all package
        // geometry (and silk text) is loaded and the metal render gates it by the
        // package's flags so the toggles work live. The loader still drops the
        // package's own silk *text* for a `smashed` package (its editable
        // from-smash copies render instead); omit_silkscreen additionally hides
        // non-smashed silk text at render time.
        // A package keepout references one of the package's polygons. Horizon
        // gives that polygon a Keepout usage: it renders as a keepout and stays
        // out of the fabrication output. Pull those polygons out of the plain
        // polygon list so they never become copper here either.
        let packagePolygonMap = expandedPackageJSON.dictionaryMap("polygons")
        let packageKeepouts = BoardLoadTimer.measure("package geometry: parse package keepouts") {
            parsePackageKeepouts(
                from: expandedPackageJSON.dictionaryMap("keepouts"),
                polygons: packagePolygonMap,
                boardPackageID: boardPackageID,
                packageTransform: packageTransform,
                nInnerLayers: nInnerLayers
            )
        }
        return HorizontalPackageGeometry(
            pads: packagePads.pads,
            polygons: BoardLoadTimer.measure("package geometry: parse package polygons") {
                parsePackagePolygons(
                    from: packagePolygonMap,
                    boardPackageID: boardPackageID,
                    packageTransform: packageTransform,
                    omitSilkscreen: false,
                    omitOutline: false,
                    nInnerLayers: nInnerLayers,
                    excludingPolygonIDs: Set(packageKeepouts.map { normalizedID($0.sourcePolygonID) })
                )
            },
            lines: BoardLoadTimer.measure("package geometry: parse package lines") {
                parsePackageLines(
                    from: expandedPackageJSON.dictionaryMap("lines"),
                    boardPackageID: boardPackageID,
                    junctions: transformedJunctions,
                    flipped: packageTransform.mirrored,
                    omitSilkscreen: false,
                    nInnerLayers: nInnerLayers
                )
            },
            arcs: BoardLoadTimer.measure("package geometry: parse package arcs") {
                parsePackageArcs(
                    from: expandedPackageJSON.dictionaryMap("arcs"),
                    boardPackageID: boardPackageID,
                    junctions: transformedJunctions,
                    flipped: packageTransform.mirrored,
                    omitSilkscreen: false,
                    nInnerLayers: nInnerLayers
                )
            },
            texts: BoardLoadTimer.measure("package geometry: parse package texts") {
                packageTexts(
                    from: boardPackage,
                    boardPackageID: boardPackageID,
                    packageJSON: expandedPackageJSON,
                    packageTransform: packageTransform,
                    component: component,
                    boardTexts: boardTexts,
                    titleValues: titleValues,
                    omitSilkscreen: false,
                    nInnerLayers: nInnerLayers
                )
            },
            holes: packagePads.holes,
            padPositions: packagePads.positions,
            padNetIDs: packagePads.netIDs,
            keepouts: packageKeepouts.map(\.keepout)
        )
    }

    /// Places one package polygon on the board: the same layer mapping
    /// (flip, inner-layer expansion) and vertex transform for every polygon the
    /// package owns, whether it ends up as artwork or as a keepout region.
    private static func placedPackagePolygon(
        id polygonID: String,
        item: JSONDictionary,
        boardPackageID: String,
        packageTransform: HorizontalPlacementTransform,
        nInnerLayers: Int
    ) -> HorizontalPolygon? {
        let layer = packageLayer(item.int("layer"), flipped: packageTransform.mirrored, nInnerLayers: nInnerLayers)
        let vertices = parsePolygonVertexList(
            from: item.dictionaryArray("vertices"),
            transform: packageTransform.applying,
            flipsArcReverse: packageTransform.mirrored
        )
        guard vertices.count >= 2 else {
            return nil
        }
        return HorizontalPolygon(
            id: "\(boardPackageID)/polygon/\(polygonID)",
            polygonVertices: vertices,
            layer: layer
        )
    }

    private static func parsePackagePolygons(
        from map: [String: JSONDictionary],
        boardPackageID: String,
        packageTransform: HorizontalPlacementTransform,
        omitSilkscreen: Bool,
        omitOutline: Bool,
        nInnerLayers: Int,
        excludingPolygonIDs excludedPolygonIDs: Set<String> = []
    ) -> [HorizontalPolygon] {
        map.inKeyOrder.compactMap { id, item in
            guard !excludedPolygonIDs.contains(normalizedID(id)),
                  let polygon = placedPackagePolygon(
                      id: id,
                      item: item,
                      boardPackageID: boardPackageID,
                      packageTransform: packageTransform,
                      nInnerLayers: nInnerLayers
                  ) else {
                return nil
            }
            guard !(omitSilkscreen && isBoardSilkscreenLayer(polygon.layer)),
                  !(omitOutline && isBoardOutlineLayer(polygon.layer)) else {
                return nil
            }
            return polygon
        }
    }

    /// A placed package keepout plus the pool-local id of the polygon it took,
    /// so the caller can keep that polygon out of the artwork list.
    private struct PackageKeepout {
        var keepout: HorizontalKeepout
        var sourcePolygonID: String
    }

    /// Horizon `Package::keepouts`: `{ polygon, keepout_class, all_cu_layers,
    /// exposed_cu_only, patch_types_cu }`, the same shape as a board keepout
    /// (`parseKeepouts`), referencing one of the package's own polygons.
    private static func parsePackageKeepouts(
        from map: [String: JSONDictionary],
        polygons: [String: JSONDictionary],
        boardPackageID: String,
        packageTransform: HorizontalPlacementTransform,
        nInnerLayers: Int
    ) -> [PackageKeepout] {
        guard !map.isEmpty else {
            return []
        }
        let polygonsByID = polygons.reduce(into: [String: (id: String, item: JSONDictionary)]()) { result, entry in
            result[normalizedID(entry.key)] = (entry.key, entry.value)
        }
        return map.inKeyOrder.compactMap { keepoutID, item in
            guard let polygonRef = item.string("polygon"),
                  let source = polygonsByID[normalizedID(polygonRef)],
                  let polygon = placedPackagePolygon(
                      id: source.id,
                      item: source.item,
                      boardPackageID: boardPackageID,
                      packageTransform: packageTransform,
                      nInnerLayers: nInnerLayers
                  ) else {
                return nil
            }
            return PackageKeepout(
                keepout: HorizontalKeepout(
                    id: "\(boardPackageID)/keepout/\(keepoutID)",
                    polygonID: polygon.id,
                    polygon: polygon,
                    keepoutClass: item.string("keepout_class") ?? "",
                    allCopperLayers: item.bool("all_cu_layers") ?? false,
                    exposedCopperOnly: item.bool("exposed_cu_only") ?? false,
                    copperPatchTypes: item["patch_types_cu"] as? [String] ?? []
                ),
                sourcePolygonID: source.id
            )
        }
    }

    private static func parsePackageLines(
        from map: [String: JSONDictionary],
        boardPackageID: String,
        junctions: [String: HorizontalPoint],
        flipped: Bool,
        omitSilkscreen: Bool,
        nInnerLayers: Int
    ) -> [HorizontalSegment] {
        map.inKeyOrder.compactMap { id, item -> HorizontalSegment? in
            guard let fromID = item.string("from"),
                  let toID = item.string("to"),
                  let from = junctions[fromID],
                  let to = junctions[toID] else {
                return nil
            }
            let layer = packageLayer(item.int("layer"), flipped: flipped, nInnerLayers: nInnerLayers)
            guard !(omitSilkscreen && isBoardSilkscreenLayer(layer)) else {
                return nil
            }

            return HorizontalSegment(
                id: "\(boardPackageID)/line/\(id)",
                from: from,
                to: to,
                width: item.double("width") ?? 0,
                layer: layer
            )
        }
    }

    private static func parsePackageArcs(
        from map: [String: JSONDictionary],
        boardPackageID: String,
        junctions: [String: HorizontalPoint],
        flipped: Bool,
        omitSilkscreen: Bool,
        nInnerLayers: Int
    ) -> [HorizontalArc] {
        map.inKeyOrder.compactMap { id, item -> HorizontalArc? in
            guard let fromID = item.string("from"),
                  let toID = item.string("to"),
                  let centerID = item.string("center"),
                  let from = junctions[fromID],
                  let to = junctions[toID],
                  let center = junctions[centerID] else {
                return nil
            }

            let layer = packageLayer(item.int("layer"), flipped: flipped, nInnerLayers: nInnerLayers)
            guard !(omitSilkscreen && isBoardSilkscreenLayer(layer)) else {
                return nil
            }

            return HorizontalArc(
                id: "\(boardPackageID)/arc/\(id)",
                from: from,
                to: to,
                center: center,
                width: item.double("width") ?? 0,
                layer: layer,
                reverse: flipped
            )
        }
    }

    private static func parsePackageTexts(
        from map: [String: JSONDictionary],
        boardPackageID: String,
        packageTransform: HorizontalPlacementTransform,
        context: BoardTextContext,
        omitSilkscreen: Bool,
        nInnerLayers: Int
    ) -> [HorizontalText] {
        map.inKeyOrder.compactMap { id, item in
            guard let text = item.string("text"),
                  let textTransform = HorizontalPlacementTransform(json: item.dictionary("placement")) else {
                return nil
            }
            let layer = packageLayer(item.int("layer"), flipped: packageTransform.mirrored, nInnerLayers: nInnerLayers)
            guard !(omitSilkscreen && isBoardSilkscreenLayer(layer)) else {
                return nil
            }

            let substitutedText = substituteText(text, context: context)
            guard !substitutedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }

            let transformed = packageTransform.accumulatedBoardText(with: textTransform)
            return HorizontalText(
                id: "\(boardPackageID)/text/\(id)",
                text: substitutedText,
                position: transformed.shift,
                size: item.double("size") ?? 1_000_000,
                layer: layer,
                angle: transformed.angle,
                mirrored: transformed.mirrored,
                width: item.double("width") ?? 0,
                origin: item.horizonTextOrigin(),
                font: item.horizonTextFont(),
                allowUpsideDown: item.bool("allow_upside_down") ?? false,
                // Smash copies a package text, and Horizon's smash keeps "$RD".
                placeholder: placeholder(stored: text, drawn: substitutedText)
            )
        }
    }

    private static func packageTexts(
        from boardPackage: JSONDictionary,
        boardPackageID: String,
        packageJSON: JSONDictionary,
        packageTransform: HorizontalPlacementTransform,
        component: BoardComponentInfo,
        boardTexts: [String: JSONDictionary],
        titleValues: [String: String],
        omitSilkscreen: Bool,
        nInnerLayers: Int
    ) -> [HorizontalText] {
        let context = BoardTextContext(component: component, titleValues: titleValues)
        let smashed = boardPackage.bool("smashed") == true
        let packageTexts = parsePackageTexts(
            from: packageJSON.dictionaryMap("texts"),
            boardPackageID: boardPackageID,
            packageTransform: packageTransform,
            context: context,
            omitSilkscreen: omitSilkscreen || smashed,
            nInnerLayers: nInnerLayers
        )

        if smashed {
            let smashedTexts: [HorizontalText] = packageTextIDs(from: boardPackage).compactMap { textID in
                guard let textJSON = boardTexts[normalizedID(textID)] else {
                    return nil
                }

                return parseAbsoluteText(
                    id: "\(boardPackageID)/text/\(textID)",
                    item: textJSON,
                    context: context
                )
                .flatMap { text in
                    guard !(omitSilkscreen && isBoardSilkscreenLayer(text.layer)) else {
                        return nil
                    }
                    var smashedText = text
                    smashedText.fromSmash = true
                    return smashedText
                }
            }

            return packageTexts + smashedTexts
        }

        return packageTexts
    }

    /// Re-derives a placed package's own silk texts from the pool — used by
    /// Unsmash to restore the package silk after the editable from-smash copies
    /// are removed. Reads the pool package by the placement's already-resolved
    /// `packageID` and re-applies the refdes/value substitution from
    /// `componentDetails`, so no board JSON or load-time context is needed.
    /// (Package-parameter substitution in text — rare — is not re-applied.)
    static func packageSilkTexts(
        for placement: HorizontalPlacement,
        poolURL: URL,
        copperLayerCount: Int
    ) -> [HorizontalText] {
        // `placement.packageID` is only populated as a 3D-model side-effect, so
        // fall back to resolving the package from the part for footprints without
        // a 3D model.
        guard let packageID = placement.packageID
            ?? placement.componentDetails?.partID.flatMap({ resolvePackageID(for: $0, poolURL: poolURL) }) else {
            return []
        }
        var cache = [String: JSONDictionary]()
        guard let packageJSON = loadPackage(packageID, poolURL: poolURL, cache: &cache) else {
            return []
        }
        let component = BoardComponentInfo(
            partID: placement.componentDetails?.partID,
            refdes: placement.componentDetails?.refdes ?? "",
            value: placement.componentDetails?.value ?? "",
            noPopulate: placement.componentDetails?.noPopulate ?? false,
            connections: [:],
            details: placement.componentDetails
        )
        return parsePackageTexts(
            from: packageJSON.dictionaryMap("texts"),
            boardPackageID: placement.id,
            packageTransform: HorizontalPlacementTransform(
                shift: placement.position,
                angle: placement.angle,
                mirrored: placement.mirrored
            ),
            context: BoardTextContext(component: component, titleValues: [:]),
            omitSilkscreen: false,
            nInnerLayers: max(copperLayerCount - 2, 0)
        )
    }

    private static func packageTextIDs(from packageMap: [String: JSONDictionary]) -> Set<String> {
        packageMap.reduce(into: Set<String>()) { result, item in
            for textID in packageTextIDs(from: item.value) {
                result.insert(normalizedID(textID))
            }
        }
    }

    private static func packageTextIDs(from package: JSONDictionary) -> [String] {
        package["texts"] as? [String] ?? []
    }

    /// `HorizontalBoard.unloadedSmashTextIDs`: what each smashed package
    /// names, in the file's order, that `texts` has and `drawn` doesn't. A
    /// name with no text is left out, as Horizon's load prunes it
    /// (`BoardPackage::update_texts`).
    private static func unloadedSmashTextIDs(
        packages: [String: JSONDictionary],
        boardTexts: [String: JSONDictionary],
        drawn: [HorizontalText]
    ) -> [String: [String]] {
        let present = Set(boardTexts.keys.map(normalizedID))
        let loaded = Set(drawn.filter(\.fromSmash).map { normalizedID($0.id) })
        return packages.reduce(into: [String: [String]]()) { result, entry in
            guard entry.value.bool("smashed") == true else {
                return
            }
            let unloaded = packageTextIDs(from: entry.value).filter { textID in
                present.contains(normalizedID(textID)) && !loaded.contains(normalizedID("\(entry.key)/text/\(textID)"))
            }
            if !unloaded.isEmpty {
                result[normalizedID(entry.key)] = unloaded
            }
        }
    }

    private static func parsePackagePads(
        from map: [String: JSONDictionary],
        boardPackageID: String,
        packageID: String,
        packageTransform: HorizontalPlacementTransform,
        padNetIDsByName: [String: String],
        poolURL: URL,
        nInnerLayers: Int,
        packageParameterSet: JSONDictionary,
        padstackCache: inout [String: JSONDictionary],
        missingPadstackCache: inout Set<String>,
        expandedPadstackCache: inout [String: HorizontalExpandedPadstack],
        padstackShapeTemplateCache: inout [String: PadstackShapeGeometry]
    ) -> (pads: [HorizontalPolygon], holes: [HorizontalHole], positions: [String: HorizontalPoint], netIDs: [String: String]) {
        var pads = [HorizontalPolygon]()
        var holes = [HorizontalHole]()
        var positions = [String: HorizontalPoint]()
        var netIDs = [String: String]()
        var padMetadataParameterCache = [String: [String: String]]()

        for (padID, item) in map.inKeyOrder {
            guard let padTransform = HorizontalPlacementTransform(json: item.dictionary("placement")) else {
                continue
            }

            let transformed = packageTransform.accumulated(with: padTransform)
            let padPath = normalizedUUIDPath("\(boardPackageID)/\(padID)")
            let netID = padNetIDsByName[normalizedID(padID)]
            positions[padPath] = transformed.shift
            if let netID {
                netIDs[padPath] = netID
            }
            let padParameterSet = BoardLoadTimer.measure("package pads: resolve pad parameters") {
                resolvedPadParameterSet(
                    padJSON: item,
                    packageParameterSet: packageParameterSet
                )
            }
            let padstackID = item.string("padstack")
            var expandedPadstackKey: String?
            var padstackJSON = BoardLoadTimer.measure("package pads: load padstack") {
                padstackID.flatMap {
                    loadPadstack(
                        $0,
                        packageID: packageID,
                        poolURL: poolURL,
                        cache: &padstackCache,
                        missingCache: &missingPadstackCache
                    )
                }
            }
            let padstackParameterSet: JSONDictionary?
            if let padstackID,
               let loadedPadstackJSON = padstackJSON {
                let cacheKey = expandedPadstackCacheKey(
                    packageID: packageID,
                    padstackID: padstackID,
                    padParameterSet: padParameterSet
                )
                expandedPadstackKey = cacheKey
                if let cached = expandedPadstackCache[cacheKey] {
                    padstackJSON = cached.json
                    padstackParameterSet = cached.parameterSet
                } else {
                    let expanded = BoardLoadTimer.measure("package pads: expand padstack") {
                        expandedPadstack(
                            loadedPadstackJSON,
                            padParameterSet: padParameterSet
                        )
                    }
                    padstackJSON = expanded.json
                    padstackParameterSet = expanded.parameterSet
                    expandedPadstackCache[cacheKey] = expanded
                }
            } else {
                padstackParameterSet = nil
            }
            let effectiveParameterSet = padstackParameterSet ?? padParameterSet
            let padMetadata = BoardLoadTimer.measure("package pads: metadata") {
                Self.padMetadata(
                    padID: padID,
                    item: item,
                    parameterSet: effectiveParameterSet,
                    parameterCache: &padMetadataParameterCache
                )
            }
            let padHoles = BoardLoadTimer.measure("package pads: holes") {
                padstackHoles(
                    padstackJSON,
                    boardPackageID: boardPackageID,
                    padID: padID,
                    padTransform: transformed,
                    parameterSet: effectiveParameterSet
                )
            }
            if padHoles.isEmpty,
               let diameter = effectiveParameterSet.double("hole_diameter") {
                let length = holeLength(for: [:], parameterSet: effectiveParameterSet, diameter: diameter)
                holes.append(
                    HorizontalHole(
                        id: "\(boardPackageID)/pad/\(padID)/hole",
                        position: transformed.shift,
                        diameter: diameter,
                        length: length,
                        // Synthesized fallback when no padstack JSON is available; there's
                        // no explicit `shape` to consult here, unlike the `holeShape(...)`
                        // path used by parseBoardHoles/padstackHoles. length > diameter is
                        // the only signal we have.
                        shape: length > diameter ? .slot : .round,
                        angle: transformed.angle,
                        plated: true,
                        netID: netID
                    )
                )
            } else {
                holes.append(contentsOf: padHoles.map { hole in
                    var hole = hole
                    hole.netID = netID
                    return hole
                })
            }

            let padstackLayer = packageLayer(
                padLayer(for: padstackJSON?.string("padstack_type")),
                flipped: packageTransform.mirrored,
                nInnerLayers: nInnerLayers
            )
            let padstackType = padstackJSON?.string("padstack_type")

            if let parameterPad = BoardLoadTimer.measure("package pads: parameter pad polygon", {
                parameterPadPolygon(
                    padID: "\(boardPackageID)/pad/\(padID)",
                    parameterSet: padstackJSON == nil ? effectiveParameterSet : nil,
                    padstackType: padstackType,
                    transform: transformed,
                    layer: padstackLayer,
                    netID: netID,
                    metadata: padMetadata
                )
            }) {
                pads.append(parameterPad)
                if let padstackJSON {
                    pads.append(
                        contentsOf: padstackMaskShapes(
                            padstackJSON,
                            boardPackageID: boardPackageID,
                            padID: padID,
                            padTransform: transformed,
                            flipped: packageTransform.mirrored,
                            nInnerLayers: nInnerLayers,
                            parameterSet: effectiveParameterSet,
                            netID: netID,
                            metadata: padMetadata
                        )
                    )
                }
                continue
            }

            if let padstackJSON {
                let geometry = BoardLoadTimer.measure("package pads: shape templates lookup") {
                    padstackShapeGeometry(
                        padstackJSON,
                        packageID: packageID,
                        expandedPadstackKey: expandedPadstackKey,
                        flipped: packageTransform.mirrored,
                        nInnerLayers: nInnerLayers,
                        parameterSet: effectiveParameterSet,
                        cache: &padstackShapeTemplateCache
                    )
                }
                // Every pad — through-hole, via, mechanical, shape-defined or
                // polygon-defined — gets the same intrinsic label frame Horizon
                // uses, so the label renderer never has to guess an orientation
                // from a tessellated outline.
                let labelFrame = padLabelFrameDescriptor(
                    localBounds: geometry.localBounds,
                    transform: transformed
                )
                pads.append(
                    contentsOf: BoardLoadTimer.measure("package pads: shape polygons") {
                        padstackShapePolygons(
                            geometry.templates,
                            idPrefix: "\(boardPackageID)/pad/\(padID)",
                            padTransform: transformed,
                            netID: netID,
                            metadata: padMetadata,
                            labelFrame: labelFrame
                        )
                    }
                )
                pads.append(
                    contentsOf: BoardLoadTimer.measure("package pads: padstack polygons") {
                        padstackPolygonPolygons(
                            padstackJSON,
                            boardPackageID: boardPackageID,
                            padID: padID,
                            padTransform: transformed,
                            flipped: packageTransform.mirrored,
                            nInnerLayers: nInnerLayers,
                            netID: netID,
                            metadata: padMetadata,
                            labelFrame: labelFrame
                        )
                    }
                )
            }
        }

        return (pads, holes, positions, netIDs)
    }

    /// A package pad's padstack: the package's own, found by its uuid whatever
    /// its file is called (`HorizontalPackagePadstacks`), else the pool's.
    private static func loadPadstack(_ padstackID: String, packageID: String, poolURL: URL) -> JSONDictionary? {
        let padstackID = normalizedID(padstackID)
        if let packageDirectory = packageDirectory(for: packageID, poolURL: poolURL),
           let packagePadstack = HorizontalPackagePadstacks.json(padstackID, packageDirectory: packageDirectory) {
            return packagePadstack
        }

        let globalPadstackURL = poolURL
            .appendingPathComponent("padstacks")
            .appendingPathComponent("cache")
            .appendingPathComponent("\(padstackID).json")
        if let globalPadstackURL = existingFileURL(globalPadstackURL)
            ?? HorizontalProjectPoolIndex.url(.padstack, padstackID, poolURL: poolURL) {
            return try? JSONHelper.loadDictionary(from: globalPadstackURL)
        }

        return nil
    }

    private static func loadPadstack(
        _ padstackID: String,
        packageID: String,
        poolURL: URL,
        cache: inout [String: JSONDictionary],
        missingCache: inout Set<String>
    ) -> JSONDictionary? {
        let key = "\(normalizedID(packageID))/\(normalizedID(padstackID))"
        if let cached = cache[key] {
            return cached
        }
        if missingCache.contains(key) {
            return nil
        }
        guard let loaded = loadPadstack(padstackID, packageID: packageID, poolURL: poolURL) else {
            missingCache.insert(key)
            return nil
        }
        cache[key] = loaded
        return loaded
    }

    private static func expandedPadstack(
        _ padstackJSON: JSONDictionary,
        padParameterSet: JSONDictionary
    ) -> HorizontalExpandedPadstack {
        var expandedPadstackJSON = padstackJSON
        let parameters = resolvedPadstackParameterSet(
            padstackJSON: expandedPadstackJSON,
            padParameterSet: padParameterSet
        )
        HorizontalParameterProgramEvaluator.apply(
            program: expandedPadstackJSON.string("parameter_program"),
            parameters: parameters,
            to: &expandedPadstackJSON
        )
        return HorizontalExpandedPadstack(json: expandedPadstackJSON, parameterSet: parameters)
    }

    private static func expandedPadstackCacheKey(
        packageID: String,
        padstackID: String,
        padParameterSet: JSONDictionary
    ) -> String {
        [
            normalizedID(packageID),
            normalizedID(padstackID),
            parameterSetCacheKey(padParameterSet)
        ].joined(separator: "|")
    }

    private static func parameterSetCacheKey(_ parameters: JSONDictionary) -> String {
        parameters.keys.sorted().map { key in
            "\(key)=\(parameterCacheValue(parameters[key]))"
        }.joined(separator: ";")
    }

    private static func parameterCacheValue(_ value: Any?) -> String {
        switch value {
        case let value as Int:
            return "i:\(value)"
        case let value as Double:
            return "d:\(value)"
        case let value as String:
            return "s:\(value)"
        case let value as Bool:
            return "b:\(value)"
        case let values as [Any]:
            return "[" + values.map(parameterCacheValue).joined(separator: ",") + "]"
        case let dictionary as JSONDictionary:
            return "{" + parameterSetCacheKey(dictionary) + "}"
        case nil:
            return "nil"
        default:
            return String(describing: value)
        }
    }

    private static func padstackHoles(
        _ padstackJSON: JSONDictionary?,
        boardPackageID: String,
        padID: String,
        padTransform: HorizontalPlacementTransform,
        parameterSet: JSONDictionary?
    ) -> [HorizontalHole] {
        padstackHoles(
            padstackJSON,
            idPrefix: "\(boardPackageID)/pad/\(padID)/hole",
            transform: padTransform,
            parameterSet: parameterSet
        )
    }

    private static func padstackHoles(
        _ padstackJSON: JSONDictionary?,
        idPrefix: String,
        transform: HorizontalPlacementTransform,
        parameterSet: JSONDictionary?
    ) -> [HorizontalHole] {
        guard let padstackJSON else {
            return []
        }

        return padstackJSON.dictionaryMap("holes").inKeyOrder.compactMap { holeID, hole in
            guard let holeTransform = HorizontalPlacementTransform(json: hole.dictionary("placement")),
                  let diameter = holeDiameter(for: hole, parameterSet: parameterSet) else {
                return nil
            }

            let transformed = transform.accumulated(with: holeTransform)
            let length = holeLength(for: hole, parameterSet: parameterSet, diameter: diameter)
            return HorizontalHole(
                id: "\(idPrefix)/\(holeID)",
                position: transformed.shift,
                diameter: diameter,
                length: length,
                shape: holeShape(for: hole, length: length, diameter: diameter),
                angle: transformed.angle,
                plated: hole.bool("plated") ?? false
            )
        }
    }

    /// The padstack from the project pool, else, for one of horizon-pool's
    /// vias the pool hasn't cached yet, the copy Horizontal ships
    /// (`HorizontalBuiltInPool`), which is the same file.
    private static func loadPoolPadstack(_ padstackID: String, poolURL: URL?) -> JSONDictionary? {
        projectPoolPadstack(padstackID, poolURL: poolURL) ?? builtInPadstack(padstackID)
    }

    /// A via's padstack as the board reads it once the via is saved: the
    /// project pool's, else the file the save caches there for it
    /// (`HorizontalPoolPadstacks.cacheSource`), a base pool's or, for one of
    /// horizon-pool's vias, the copy Horizontal ships.
    static func viaPadstack(_ padstackID: String, poolURL: URL?) -> JSONDictionary? {
        projectPoolPadstack(padstackID, poolURL: poolURL)
            ?? poolURL
                .flatMap { HorizontalPoolPadstacks.cacheSource(id: padstackID, poolURL: $0) }
                .flatMap { try? JSONHelper.loadDictionary(from: $0) }
            ?? builtInPadstack(padstackID)
    }

    private static func projectPoolPadstack(_ padstackID: String, poolURL: URL?) -> JSONDictionary? {
        guard let poolURL else {
            return nil
        }
        let padstackID = normalizedID(padstackID)
        let candidateURLs = [
            poolURL
                .appendingPathComponent("padstacks")
                .appendingPathComponent("cache")
                .appendingPathComponent("\(padstackID).json"),
            poolURL
                .appendingPathComponent("padstacks")
                .appendingPathComponent("\(padstackID).json")
        ]
        return candidateURLs.lazy.compactMap({ url in
            existingFileURL(url).flatMap { try? JSONHelper.loadDictionary(from: $0) }
        }).first
            ?? HorizontalProjectPoolIndex.url(.padstack, padstackID, poolURL: poolURL).flatMap({ try? JSONHelper.loadDictionary(from: $0) })
    }

    private static func builtInPadstack(_ padstackID: String) -> JSONDictionary? {
        HorizontalBuiltInPool.padstackData(normalizedID(padstackID)).flatMap { try? JSONHelper.loadDictionary(from: $0) }
    }

    private static func holeDiameter(for hole: JSONDictionary, parameterSet: JSONDictionary?) -> Double? {
        if let parameterClass = hole.string("parameter_class"),
           let diameter = parameterSet?.double("\(parameterClass)_diameter") {
            return diameter
        }

        return parameterSet?.double("hole_diameter") ?? hole.double("diameter")
    }

    private static func holeLength(for hole: JSONDictionary, parameterSet: JSONDictionary?, diameter: Double) -> Double {
        if let parameterClass = hole.string("parameter_class"),
           let length = parameterSet?.double("\(parameterClass)_length") {
            return max(length, diameter)
        }

        return max(parameterSet?.double("hole_length") ?? hole.double("length") ?? diameter, diameter)
    }

    private static func holeShape(for hole: JSONDictionary, length: Double, diameter: Double) -> HorizontalHoleShape {
        // Trust the JSON's explicit shape. Reference Horizon
        // unconditionally writes `length` for *every* hole — round padstacks routinely
        // have `length` carried as residual data. The previous fallback of
        // `length > diameter ? .slot : .round` therefore promoted plenty of round
        // holes (e.g. round-via padstacks) to slots, producing the "some vias in
        // pads showing up as slots" symptom from Breadcrumbs.md.
        switch hole.string("shape") {
        case HorizontalHoleShape.slot.rawValue:
            return .slot
        case HorizontalHoleShape.round.rawValue:
            return .round
        default:
            return length > diameter ? .slot : .round
        }
    }

    private static func padMetadata(
        padID: String,
        item: JSONDictionary,
        parameterSet: JSONDictionary?,
        parameterCache: inout [String: [String: String]]
    ) -> [String: String] {
        var result = [String: String]()
        result["Pad"] = item.string("name") ?? String(padID.prefix(8))
        if let padstack = item.string("padstack") {
            result["Padstack"] = String(padstack.prefix(8))
        }
        for (key, value) in padParameterMetadata(parameterSet, cache: &parameterCache) {
            result[key] = value
        }
        return result
    }

    private static func padParameterMetadata(
        _ parameterSet: JSONDictionary?,
        cache: inout [String: [String: String]]
    ) -> [String: String] {
        guard let parameterSet,
              !parameterSet.isEmpty else {
            return [:]
        }

        let cacheKey = parameterSetCacheKey(parameterSet)
        if let cached = cache[cacheKey] {
            return cached
        }

        let metadata = parameterSet.reduce(into: [String: String]()) { result, item in
            let (key, value) = item
            guard let value = stringValue(value) else {
                return
            }
            result[parameterIDDisplayName(key)] = value
        }
        cache[cacheKey] = metadata
        return metadata
    }

    private static func parameterPadPolygon(
        padID: String,
        parameterSet: JSONDictionary?,
        padstackType: String?,
        transform: HorizontalPlacementTransform,
        layer: Int?,
        netID: String?,
        metadata: [String: String]
    ) -> HorizontalPolygon? {
        guard let parameterSet else {
            return nil
        }
        if let padstackType,
           ["through", "via", "hole", "mechanical"].contains(padstackType) {
            return nil
        }

        if let width = parameterSet.double("pad_width"),
           let height = parameterSet.double("pad_height") {
            let radius = parameterSet.double("corner_radius") ?? 0
            let vertices = radius > 0
                ? transform.roundedRectangle(width: width, height: height, radius: radius)
                : transform.rectangle(width: width, height: height)
            // Capture the intrinsic pad frame so the label renderer can drive
            // off the placement angle + true inner dimensions instead of
            // re-deriving them from rounded-corner chord segments.
            let labelFrame = PadLabelFrameDescriptor(
                center: transform.shift,
                halfWidth: width / 2,
                halfHeight: height / 2,
                angle: transform.angle,
                mirrored: transform.mirrored
            )
            return HorizontalPolygon(
                id: padID,
                vertices: vertices,
                layer: layer,
                netID: netID,
                metadata: metadata,
                padLabelFrame: labelFrame
            )
        }

        let diameter = parameterSet.double("pad_diameter")
            ?? parameterSet.double("diameter")

        if let diameter {
            // Circles are rotation-invariant; angle = 0 just keeps the label
            // horizontal (the existing normalize-and-fit logic still chooses
            // the better orientation per text).
            let labelFrame = PadLabelFrameDescriptor(
                center: transform.shift,
                halfWidth: diameter / 2,
                halfHeight: diameter / 2,
                angle: 0
            )
            return HorizontalPolygon(
                id: padID,
                vertices: transform.circle(diameter: diameter),
                layer: layer,
                netID: netID,
                metadata: metadata,
                padLabelFrame: labelFrame
            )
        }

        return nil
    }

    private static func padstackShapeGeometry(
        _ padstackJSON: JSONDictionary,
        packageID: String,
        expandedPadstackKey: String?,
        flipped: Bool,
        nInnerLayers: Int,
        parameterSet: JSONDictionary?,
        cache: inout [String: PadstackShapeGeometry]
    ) -> PadstackShapeGeometry {
        let cacheKey = [
            normalizedID(packageID),
            expandedPadstackKey ?? parameterSetCacheKey(parameterSet ?? [:]),
            flipped ? "flipped" : "normal",
            "inner:\(nInnerLayers)"
        ].joined(separator: "|")
        if let cached = cache[cacheKey] {
            return cached
        }

        let shapes = padstackJSON.dictionaryMap("shapes")
        let templates: [PadstackShapeTemplate] = BoardLoadTimer.measure("package pads: shape templates") {
            shapes.inKeyOrder.flatMap { shapeID, shape in
            let rawLayer = shape.int("layer")
            let layers = packageShapeLayers(
                rawLayer,
                flipped: flipped,
                nInnerLayers: nInnerLayers
            )
            guard let shapeTransform = HorizontalPlacementTransform(json: shape.dictionary("placement")) else {
                return [PadstackShapeTemplate]()
            }

            let vertices = vertices(forShape: shape, transform: shapeTransform, parameterSet: parameterSet)
            guard vertices.count >= 2 else {
                return [PadstackShapeTemplate]()
            }

            return layers.compactMap { layer in
                guard isCopperLayer(layer) || isMaskLayer(layer) || isPasteLayer(layer) else {
                    return nil
                }
                return PadstackShapeTemplate(
                    idSuffix: "shape/\(shapeID)/layer/\(layer)",
                    vertices: vertices,
                    layer: layer
                )
            }
        }
        }
        let geometry = PadstackShapeGeometry(
            templates: templates,
            localBounds: BoardLoadTimer.measure("package pads: padstack bbox") {
                padstackLocalBounds(
                    padstackJSON,
                    flipped: flipped,
                    nInnerLayers: nInnerLayers,
                    parameterSet: parameterSet
                )
            }
        )
        cache[cacheKey] = geometry
        return geometry
    }

    /// Padstack-local (i.e. pre-pad-placement) axis-aligned bounding box.
    ///
    /// Requirement: the box covers the padstack's COPPER — its copper shapes and
    /// copper polygons — and falls back to everything it has (shapes, polygons
    /// and holes) only when there is no copper at all, as on an unplated or
    /// mechanical padstack. Without that fallback such a padstack would have an
    /// empty box and could carry no label.
    ///
    /// This box, in this local space, is what the label layout is given. That is
    /// why a pad label's orientation must come from the pad's *placement* and
    /// never from the rendered, tessellated outline: on a roundrect dozens of
    /// corner chords pass any minimum-edge filter, and on a circle every chord
    /// is the same length at a different angle, so fitting a rectangle to the
    /// outline picks an arbitrary angle.
    private static func padstackLocalBounds(
        _ padstackJSON: JSONDictionary,
        flipped: Bool,
        nInnerLayers: Int,
        parameterSet: JSONDictionary?
    ) -> HorizontalRect? {
        var copperPoints = [HorizontalPoint]()
        var allPoints = [HorizontalPoint]()

        func accumulate(_ points: [HorizontalPoint], rawLayer: Int?) {
            guard !points.isEmpty else {
                return
            }
            allPoints.append(contentsOf: points)
            let layers = packageShapeLayers(rawLayer, flipped: flipped, nInnerLayers: nInnerLayers)
            if layers.contains(where: { isCopperLayer($0) }) {
                copperPoints.append(contentsOf: points)
            }
        }

        for (_, shape) in padstackJSON.dictionaryMap("shapes").inKeyOrder {
            guard let shapeTransform = HorizontalPlacementTransform(json: shape.dictionary("placement")) else {
                continue
            }
            accumulate(
                vertices(forShape: shape, transform: shapeTransform, parameterSet: parameterSet),
                rawLayer: shape.int("layer")
            )
        }

        for (_, polygon) in padstackJSON.dictionaryMap("polygons").inKeyOrder {
            accumulate(
                parsePolygonVertices(from: polygon.dictionaryArray("vertices")),
                rawLayer: polygon.int("layer")
            )
        }

        if !copperPoints.isEmpty {
            let bounds = HorizontalRect(points: copperPoints)
            if !bounds.isEmpty {
                return bounds
            }
        }

        for (_, hole) in padstackJSON.dictionaryMap("holes").inKeyOrder {
            guard let holeTransform = HorizontalPlacementTransform(json: hole.dictionary("placement")),
                  let diameter = holeDiameter(for: hole, parameterSet: parameterSet) else {
                continue
            }
            let length = holeLength(for: hole, parameterSet: parameterSet, diameter: diameter)
            let width = holeShape(for: hole, length: length, diameter: diameter) == .slot ? length : diameter
            allPoints.append(contentsOf: holeTransform.rectangle(width: width, height: diameter))
        }

        guard !allPoints.isEmpty else {
            return nil
        }
        let bounds = HorizontalRect(points: allPoints)
        return bounds.isEmpty ? nil : bounds
    }

    /// The label frame Horizon computes for a pad: the padstack's local bbox
    /// centre pushed through the pad's placement, the box's un-rotated extents,
    /// and the pad's own placement angle/mirror. `draw_bitmap_text_box` handles
    /// the mirror (it inverts the angle and drops the flag), so the raw
    /// placement is what gets stored.
    private static func padLabelFrameDescriptor(
        localBounds: HorizontalRect?,
        transform: HorizontalPlacementTransform
    ) -> PadLabelFrameDescriptor? {
        guard let localBounds, !localBounds.isEmpty else {
            return nil
        }
        return PadLabelFrameDescriptor(
            center: transform.applying(to: localBounds.center),
            halfWidth: localBounds.width / 2,
            halfHeight: localBounds.height / 2,
            angle: transform.angle,
            mirrored: transform.mirrored
        )
    }

    private static func padstackShapePolygons(
        _ templates: [PadstackShapeTemplate],
        idPrefix: String,
        padTransform: HorizontalPlacementTransform,
        netID: String?,
        metadata: [String: String],
        labelFrame: PadLabelFrameDescriptor?
    ) -> [HorizontalPolygon] {
        templates.map { template in
            HorizontalPolygon(
                id: "\(idPrefix)/\(template.idSuffix)",
                vertices: template.vertices.map(padTransform.applying),
                layer: template.layer,
                netID: netID,
                metadata: metadata,
                padLabelFrame: labelFrame
            )
        }
    }

    private static func padstackPolygonPolygons(
        _ padstackJSON: JSONDictionary,
        boardPackageID: String,
        padID: String,
        padTransform: HorizontalPlacementTransform,
        flipped: Bool,
        nInnerLayers: Int,
        netID: String?,
        metadata: [String: String],
        labelFrame: PadLabelFrameDescriptor?
    ) -> [HorizontalPolygon] {
        let polygons = padstackJSON.dictionaryMap("polygons")
        return polygons.flatMap { polygonID, polygon in
            let layers = packageShapeLayers(
                polygon.int("layer"),
                flipped: flipped,
                nInnerLayers: nInnerLayers
            )
            let vertices = parsePolygonVertexList(
                from: polygon.dictionaryArray("vertices"),
                transform: padTransform.applying,
                flipsArcReverse: padTransform.mirrored
            )
            guard vertices.count >= 2 else {
                return [HorizontalPolygon]()
            }

            return layers.compactMap { layer in
                guard isCopperLayer(layer) || isMaskLayer(layer) || isPasteLayer(layer) else {
                    return nil
                }
                return HorizontalPolygon(
                    id: "\(boardPackageID)/pad/\(padID)/polygon/\(polygonID)/layer/\(layer)",
                    polygonVertices: vertices,
                    layer: layer,
                    netID: netID,
                    metadata: metadata,
                    padLabelFrame: labelFrame
                )
            }
        }
    }

    private static func padstackMaskShapes(
        _ padstackJSON: JSONDictionary,
        boardPackageID: String,
        padID: String,
        padTransform: HorizontalPlacementTransform,
        flipped: Bool,
        nInnerLayers: Int,
        parameterSet: JSONDictionary?,
        netID: String?,
        metadata: [String: String]
    ) -> [HorizontalPolygon] {
        let shapes = padstackJSON.dictionaryMap("shapes")
        return shapes.flatMap { shapeID, shape in
            let rawLayer = shape.int("layer")
            let layers = packageShapeLayers(
                rawLayer,
                flipped: flipped,
                nInnerLayers: nInnerLayers
            )
            guard let shapeTransform = HorizontalPlacementTransform(json: shape.dictionary("placement")) else {
                return [HorizontalPolygon]()
            }

            let transform = padTransform.accumulated(with: shapeTransform)
            let vertices = vertices(forShape: shape, transform: transform, parameterSet: parameterSet)
            guard vertices.count >= 2 else {
                return [HorizontalPolygon]()
            }

            return layers.compactMap { layer in
                guard isMaskLayer(layer) || isPasteLayer(layer) else {
                    return nil
                }
                return HorizontalPolygon(
                    id: "\(boardPackageID)/pad/\(padID)/shape/\(shapeID)/layer/\(layer)",
                    vertices: vertices,
                    layer: layer,
                    netID: netID,
                    metadata: metadata
                )
            }
        }
    }

    private static func vertices(
        forShape shape: JSONDictionary,
        transform: HorizontalPlacementTransform,
        parameterSet: JSONDictionary?
    ) -> [HorizontalPoint] {
        let params = shapeParameters(for: shape, parameterSet: parameterSet)
        switch shape.string("form") {
        case "rectangle":
            guard params.count >= 2 else { return [] }
            return transform.rectangle(width: params[0], height: params[1])
        case "circle":
            guard let diameter = params.first else { return [] }
            return transform.circle(diameter: diameter)
        case "obround":
            guard params.count >= 2 else { return [] }
            return transform.obround(width: params[0], height: params[1])
        default:
            return []
        }
    }

    private static func shapeParameters(for shape: JSONDictionary, parameterSet: JSONDictionary?) -> [Double] {
        let fallback = shape.doubleArray("params")
        guard let parameterSet,
              let parameterClass = shape.string("parameter_class"),
              let form = shape.string("form") else {
            return fallback
        }

        switch form {
        case "circle":
            let diameter = parameterSet.double("\(parameterClass)_diameter")
                ?? shapeDiameterParameter(for: parameterClass, parameterSet: parameterSet)
            if let diameter {
                return [diameter]
            }
        case "rectangle", "obround":
            let width = parameterSet.double("\(parameterClass)_width")
                ?? shapeWidthParameter(for: parameterClass, parameterSet: parameterSet)
            let height = parameterSet.double("\(parameterClass)_height")
                ?? shapeHeightParameter(for: parameterClass, parameterSet: parameterSet)
            if let width, let height {
                return [width, height]
            }
        default:
            break
        }

        return fallback
    }

    private static func shapeDiameterParameter(for parameterClass: String, parameterSet: JSONDictionary) -> Double? {
        switch parameterClass {
        case "via":
            return parameterSet.double("via_diameter")
        case "pad", "copper":
            return parameterSet.double("pad_diameter") ?? parameterSet.double("diameter")
        default:
            return nil
        }
    }

    private static func shapeWidthParameter(for parameterClass: String, parameterSet: JSONDictionary) -> Double? {
        switch parameterClass {
        case "pad", "copper":
            return parameterSet.double("pad_width")
        default:
            return nil
        }
    }

    private static func shapeHeightParameter(for parameterClass: String, parameterSet: JSONDictionary) -> Double? {
        switch parameterClass {
        case "pad", "copper":
            return parameterSet.double("pad_height")
        default:
            return nil
        }
    }

    private static func packageCopperLayers(_ layer: Int?, flipped: Bool, nInnerLayers: Int) -> [Int] {
        guard let layer else {
            return []
        }

        if layer == HorizontalBoardLayers.in1Copper {
            guard nInnerLayers > 0 else {
                return []
            }
            return (0..<nInnerLayers).map { -1 - $0 }
        }

        guard let transformedLayer = packageLayer(layer, flipped: flipped, nInnerLayers: nInnerLayers) else {
            return []
        }
        return [transformedLayer]
    }

    private static func padLayer(for padstackType: String?) -> Int? {
        switch padstackType {
        case "bottom":
            return HorizontalBoardLayers.bottomCopper
        case "top", "through", "via":
            return HorizontalBoardLayers.topCopper
        default:
            return nil
        }
    }

    private static func packageLayer(_ layer: Int?, flipped: Bool, nInnerLayers: Int) -> Int? {
        guard let layer else {
            return nil
        }

        return HorizontalBoardLayers.packageLayer(layer, flipped: flipped, nInnerLayers: nInnerLayers)
    }

    private static func packageShapeLayers(
        _ layer: Int?,
        flipped: Bool,
        nInnerLayers: Int
    ) -> [Int] {
        guard let layer else { return [] }
        if layer == HorizontalBoardLayers.in1Copper {
            guard nInnerLayers > 0 else { return [] }
            return (0..<nInnerLayers).map { -1 - $0 }
        }
        guard let transformedLayer = packageLayer(layer, flipped: flipped, nInnerLayers: nInnerLayers) else {
            return []
        }
        return [transformedLayer]
    }

    private static func isCopperLayer(_ layer: Int?) -> Bool {
        guard let layer else {
            return false
        }
        return HorizontalBoardLayers.isCopper(layer)
    }

    private static func isMaskLayer(_ layer: Int?) -> Bool {
        guard let layer else {
            return false
        }
        return layer == HorizontalBoardLayers.topMask || layer == HorizontalBoardLayers.bottomMask
    }

    private static func isPasteLayer(_ layer: Int?) -> Bool {
        guard let layer else {
            return false
        }
        return layer == HorizontalBoardLayers.topPaste || layer == HorizontalBoardLayers.bottomPaste
    }

    private static func endpointPoint(
        _ endpoint: JSONDictionary?,
        junctions: [String: HorizontalPoint],
        packagePositions: [String: HorizontalPoint],
        packagePadPositions: [String: HorizontalPoint]
    ) -> HorizontalPoint? {
        guard let endpoint else {
            return nil
        }

        if let junctionID = endpoint.string("junc") {
            return junctions[junctionID]
        }

        if let pad = endpoint.string("pad") {
            // KNOWN GAP vs Horizon: a track endpoint may carry a per-connection
            // `offset` (package-local) so it attaches off the pad center
            // (reference Track::Connection::get_position = tr.transform(pad.shift
            // + offset)). We return the pad center only; honoring `offset` would
            // require threading the package placement transform here. The field
            // is serialized only when non-zero, so most tracks are unaffected.
            if let position = packagePadPositions[normalizedUUIDPath(pad)] {
                return position
            }

            let packageID = pad.split(separator: "/").first.map { normalizedID(String($0)) }
            if let packageID {
                return packagePositions[packageID]
            }
        }

        return nil
    }

    private static func endpointNetID(
        _ endpoint: JSONDictionary?,
        junctionNetIDs: [String: String],
        packagePadNetIDs: [String: String]
    ) -> String? {
        guard let endpoint else {
            return nil
        }

        if let netID = endpoint.string("net").map(normalizedID) {
            return netID
        }

        if let junctionID = endpoint.string("junc") {
            return junctionNetIDs[junctionID]
        }

        if let pad = endpoint.string("pad") {
            return packagePadNetIDs[normalizedUUIDPath(pad)]
        }

        return nil
    }

    /// The net of the pad a track end on `layer` is on, from the netlist as
    /// it is now: the pad it names, or the one stacked under it on the
    /// track's layer when it names the pad on the other side. None where it
    /// names a pad on the other side with none under it: such an end reaches
    /// no copper of that pad.
    private static func padEndpointNetID(
        _ endpoint: JSONDictionary?,
        layer: Int?,
        packagePadNetIDs: [String: String],
        stackedPads: HorizontalStackedPadEnds
    ) -> String? {
        guard let named = endpoint?.string("pad").map(normalizedUUIDPath),
              let pad = stackedPads.padOnLayer(named, layer: layer) else {
            return nil
        }
        return packagePadNetIDs[normalizedUUIDPath(pad)]
    }

    private struct BoardBlockMetadata {
        var components = [String: BoardComponentInfo]()
        var netDetails = [String: HorizontalNetDetails]()
        var netTies = [HorizontalNetTieDetails]()
        var titleValues = [String: String]()
        /// False when there was no block to read, so its nets are unknown
        /// rather than none.
        var isLoaded = false
    }

    private struct BoardComponentInfo {
        var partID: String?
        var refdes: String
        var value: String
        var noPopulate: Bool
        var connections: [String: String]
        var details: HorizontalComponentDetails?

        var displayLabel: String {
            details?.displayLabel ?? HorizontalBoard.nonEmpty(refdes) ?? HorizontalBoard.nonEmpty(value) ?? ""
        }
    }

    private struct BoardAirwireNode {
        var point: HorizontalPoint
        /// Copper layers the node has copper on, for plane connectivity: a
        /// pad's pad-polygon layers, a via's connected layers, the layers of
        /// the tracks ending on a junction. Nil for a junction no track ends
        /// on, which a plane never joins.
        var layers: Set<Int>? = nil
    }

    /// A via whose layers are unknown spans every layer.
    private static let airwireAnyLayer = Int.max

    /// The layers of each junction, by net and point: those of the net's
    /// tracks ending there, as Horizon's junction takes its layer from its
    /// tracks. A track that ends inside a fill of its net, with no pad or
    /// via there, is joined by the fill through that junction: on Board F,
    /// Inner 2 tracks ending in the N14V fill drew three airwires.
    /// A track with no layer spans every layer, as connectivity has it.
    private static func airwireJunctionLayers(tracks: [HorizontalSegment]) -> [String: [String: Set<Int>]] {
        var layers = [String: [String: Set<Int>]]()
        for track in tracks {
            guard let netID = track.netID.map(normalizedID) else {
                continue
            }
            let layer = track.layer ?? airwireAnyLayer
            layers[netID, default: [:]][pointKey(track.from), default: []].insert(layer)
            layers[netID, default: [:]][pointKey(track.to), default: []].insert(layer)
        }
        return layers
    }

    private struct BoardAirwireCandidate {
        var from: Int
        var to: Int
        var targetComponent: Int
        var weightSquared: Double
    }

    private struct PlaneFragmentsDocument: Decodable {
        var planes: [String: PlaneFragmentList]
    }

    private struct PlaneFragmentList: Decodable {
        var fragments: [PlaneFragment]
    }

    private struct PlaneFragment: Decodable {
        var paths: [[HorizontalPoint]]
        var orphan: Bool

        private enum CodingKeys: String, CodingKey {
            case paths
            case orphan
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            paths = try container.decodeIfPresent([[PlaneFragmentPoint]].self, forKey: .paths)?
                .map { $0.map(\.point) } ?? []
            orphan = try container.decodeIfPresent(Bool.self, forKey: .orphan) ?? false
        }
    }

    private struct PlaneFragmentPoint: Decodable {
        var point: HorizontalPoint

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            let x = try container.decode(Double.self)
            let y = try container.decode(Double.self)
            point = HorizontalPoint(x: x, y: y)
        }
    }

    private struct PadstackShapeTemplate {
        var idSuffix: String
        var vertices: [HorizontalPoint]
        var layer: Int
    }

    /// Per-padstack geometry that only depends on the padstack (plus flip and
    /// inner-layer count), so it can be computed once and reused for every pad
    /// that instantiates it.
    private struct PadstackShapeGeometry {
        var templates: [PadstackShapeTemplate]
        /// `Padstack::get_bbox()` in padstack-local coordinates; the
        /// box `draw_bitmap_text_box` lays pad labels out in.
        var localBounds: HorizontalRect?
    }

    private struct BoardAirwireDisjointSet {
        private var parents: [Int]
        private var ranks: [Int]

        init(count: Int) {
            parents = Array(0..<count)
            ranks = Array(repeating: 0, count: count)
        }

        mutating func find(_ value: Int) -> Int {
            if parents[value] != value {
                parents[value] = find(parents[value])
            }
            return parents[value]
        }

        mutating func union(_ lhs: Int, _ rhs: Int) -> Bool {
            let lhsRoot = find(lhs)
            let rhsRoot = find(rhs)
            guard lhsRoot != rhsRoot else {
                return false
            }

            if ranks[lhsRoot] < ranks[rhsRoot] {
                parents[lhsRoot] = rhsRoot
            } else if ranks[lhsRoot] > ranks[rhsRoot] {
                parents[rhsRoot] = lhsRoot
            } else {
                parents[rhsRoot] = lhsRoot
                ranks[lhsRoot] += 1
            }
            return true
        }
    }

    private struct PartDetails {
        var value: String?
        var mpn: String?
        var manufacturer: String?
        var packageName: String?
        var description: String?
        var datasheet: String?
        /// The part through its base, which a part derived from this one
        /// resolves against.
        var part: HorizontalResolvedPart
    }

    private struct BoardTextContext {
        var component: BoardComponentInfo? = nil
        var titleValues = [String: String]()
    }

    private static func boardPlaceableObjects(
        componentInfo: [String: BoardComponentInfo]
    ) -> [HorizontalUnplacedObject] {
        let objects = componentInfo.compactMap { componentID, component -> HorizontalUnplacedObject? in
            let normalizedComponentID = normalizedID(componentID)
            guard component.partID != nil else {
                return nil
            }
            return HorizontalUnplacedObject(
                id: normalizedComponentID,
                label: nonEmpty(component.displayLabel) ?? String(componentID.prefix(8)),
                subtitle: "Package",
                componentID: normalizedComponentID,
                gateID: nil,
                details: component.details
            )
        }

        return objects.sorted { lhs, rhs in
            lhs.label.localizedStandardCompare(rhs.label) == .orderedAscending
        }
    }

    private static func unplacedBoardObjects(
        placeableObjects: [HorizontalUnplacedObject],
        placedPackages: [HorizontalPlacement]
    ) -> [HorizontalUnplacedObject] {
        let placedComponentIDs = Set(placedPackages.compactMap { $0.componentID.map(normalizedID) })
        let objects = placeableObjects.filter { object in
            guard let componentID = object.componentID.map(normalizedID) else {
                return true
            }
            return !placedComponentIDs.contains(componentID)
        }

        return objects.sorted { lhs, rhs in
            lhs.label.localizedStandardCompare(rhs.label) == .orderedAscending
        }
    }

    private static func substituteText(_ text: String, context: BoardTextContext) -> String {
        textVariables(for: context).resolve(text)
    }

    private static func textVariables(for context: BoardTextContext) -> HorizontalTextVariables {
        let project = HorizontalTextVariables.project(context.titleValues)
        guard let component = context.component else {
            return project
        }
        return project.merging(.component(
            refdes: component.refdes,
            value: component.value,
            mpn: component.details?.mpn,
            manufacturer: component.details?.manufacturer
        ))
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }

    private static func stringValue(_ value: Any) -> String? {
        if let value = value as? String {
            return value
        }
        if let value = value as? Int {
            return String(value)
        }
        if let value = value as? Double {
            return String(value)
        }
        if let value = value as? Bool {
            return value ? "true" : "false"
        }
        return nil
    }

    private static func parameterIDDisplayName(_ id: String) -> String {
        id.split(separator: "_")
            .map { part in
                let lower = part.lowercased()
                return lower.prefix(1).uppercased() + lower.dropFirst()
            }
            .joined(separator: " ")
    }

    private static func parsePolygonVertexList(
        from rawVertices: [JSONDictionary],
        transform: (HorizontalPoint) -> HorizontalPoint = { $0 },
        flipsArcReverse: Bool = false
    ) -> [HorizontalPolygonVertex] {
        rawVertices.compactMap(HorizontalPolygonVertex.init).map {
            $0.transformed(transform, flipsArcReverse: flipsArcReverse)
        }
    }

    private static func parsePolygonVertices(
        from rawVertices: [JSONDictionary],
        transform: (HorizontalPoint) -> HorizontalPoint = { $0 }
    ) -> [HorizontalPoint] {
        HorizontalPolygon(
            id: "",
            polygonVertices: parsePolygonVertexList(from: rawVertices, transform: transform),
            layer: nil
        ).renderVertices(arcPrecision: 16)
    }

    private static func normalizedID(_ id: String) -> String {
        id.lowercased()
    }

    private static func pointKey(_ point: HorizontalPoint) -> String {
        "\(Int64(point.x.rounded())):\(Int64(point.y.rounded()))"
    }

    private static func normalizedUUIDPath(_ path: String) -> String {
        path.split(separator: "/").map { normalizedID(String($0)) }.joined(separator: "/")
    }

    private static func packageDirectory(for packageID: String, poolURL: URL) -> URL? {
        let cacheURL = poolURL
            .appendingPathComponent("packages")
            .appendingPathComponent("cache")
        let candidate = cacheURL.appendingPathComponent(normalizedID(packageID))

        var isDirectory = ObjCBool(false)
        if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return candidate
        }

        let children = (try? FileManager.default.contentsOfDirectory(
            at: cacheURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        return children.first {
            $0.lastPathComponent.caseInsensitiveCompare(packageID) == .orderedSame
        }
            ?? HorizontalProjectPoolIndex.url(.package, packageID, poolURL: poolURL)?.deletingLastPathComponent()
    }

    private static func existingFileURL(_ url: URL) -> URL? {
        var isDirectory = ObjCBool(false)
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            return url
        }

        let directory = url.deletingLastPathComponent()
        let filename = url.lastPathComponent
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        return children.first {
            $0.lastPathComponent.caseInsensitiveCompare(filename) == .orderedSame
        }
    }
}

// MARK: - Pool previews

extension HorizontalBoard {
    /// Geometry for one pool package (or a decal, which carries the same
    /// graphics) placed at the origin, for the library browser's preview.
    /// There is no board: the package's own parameter set drives its
    /// parameter program, there are no inner layers, texts keep their
    /// `$REFDES`-style placeholders, and pads resolve their padstacks through
    /// `resolvePadstack` — the browser's cross-pool index — because a base
    /// pool's padstacks live in flat directories no project cache lookup
    /// would find.
    static func packagePreviewGeometry(
        packageJSON: JSONDictionary,
        packageID: String,
        poolURL: URL,
        boardPackageID previewID: String = "preview",
        nInnerLayers: Int = 0,
        runsParameterProgram: Bool = true,
        padstack resolvePadstack: (String) -> JSONDictionary?
    ) -> HorizontalPackageGeometry {
        var expandedPackageJSON = packageJSON
        let packageParameterSet = resolvedPackageParameterSet(
            packageJSON: packageJSON,
            boardParameterSet: [:]
        )
        if runsParameterProgram {
            HorizontalParameterProgramEvaluator.apply(
                program: expandedPackageJSON.string("parameter_program"),
                parameters: packageParameterSet,
                to: &expandedPackageJSON
            )
        }
        let junctions = parseJunctions(from: expandedPackageJSON)
        let padMap = expandedPackageJSON.dictionaryMap("pads")

        // Seed the padstack cache from the resolver so parsePackagePads never
        // has to go looking on disk; anything it can't resolve is recorded as
        // missing up front for the same reason.
        var padstackCache = [String: JSONDictionary]()
        var missingPadstackCache = Set<String>()
        for pad in padMap.values {
            guard let padstackID = pad.string("padstack") else {
                continue
            }
            let key = "\(normalizedID(packageID))/\(normalizedID(padstackID))"
            guard padstackCache[key] == nil, !missingPadstackCache.contains(key) else {
                continue
            }
            if let padstackJSON = resolvePadstack(padstackID) {
                padstackCache[key] = padstackJSON
            } else {
                missingPadstackCache.insert(key)
            }
        }
        var expandedPadstackCache = [String: HorizontalExpandedPadstack]()
        var padstackShapeTemplateCache = [String: PadstackShapeGeometry]()
        let pads = parsePackagePads(
            from: padMap,
            boardPackageID: previewID,
            packageID: packageID,
            packageTransform: .identity,
            padNetIDsByName: [:],
            poolURL: poolURL,
            nInnerLayers: nInnerLayers,
            packageParameterSet: packageParameterSet,
            padstackCache: &padstackCache,
            missingPadstackCache: &missingPadstackCache,
            expandedPadstackCache: &expandedPadstackCache,
            padstackShapeTemplateCache: &padstackShapeTemplateCache
        )

        let polygonMap = expandedPackageJSON.dictionaryMap("polygons")
        let keepouts = parsePackageKeepouts(
            from: expandedPackageJSON.dictionaryMap("keepouts"),
            polygons: polygonMap,
            boardPackageID: previewID,
            packageTransform: .identity,
            nInnerLayers: nInnerLayers
        )
        return HorizontalPackageGeometry(
            pads: pads.pads,
            polygons: parsePackagePolygons(
                from: polygonMap,
                boardPackageID: previewID,
                packageTransform: .identity,
                omitSilkscreen: false,
                omitOutline: false,
                nInnerLayers: nInnerLayers,
                excludingPolygonIDs: Set(keepouts.map { normalizedID($0.sourcePolygonID) })
            ),
            lines: parsePackageLines(
                from: expandedPackageJSON.dictionaryMap("lines"),
                boardPackageID: previewID,
                junctions: junctions,
                flipped: false,
                omitSilkscreen: false,
                nInnerLayers: nInnerLayers
            ),
            arcs: parsePackageArcs(
                from: expandedPackageJSON.dictionaryMap("arcs"),
                boardPackageID: previewID,
                junctions: junctions,
                flipped: false,
                omitSilkscreen: false,
                nInnerLayers: nInnerLayers
            ),
            texts: parsePackageTexts(
                from: expandedPackageJSON.dictionaryMap("texts"),
                boardPackageID: previewID,
                packageTransform: .identity,
                context: BoardTextContext(),
                omitSilkscreen: false,
                nInnerLayers: nInnerLayers
            ),
            holes: pads.holes,
            padPositions: pads.positions,
            padNetIDs: pads.netIDs,
            keepouts: keepouts.map(\.keepout)
        )
    }

    /// A padstack on its own: exactly what a package pad referencing it at the
    /// origin, with the padstack's default parameters, would produce.
    static func padstackPreviewGeometry(padstackJSON: JSONDictionary, poolURL: URL) -> HorizontalPackageGeometry {
        let padstackID = padstackJSON.string("uuid") ?? "padstack"
        let pad: JSONDictionary = [
            "name": "1",
            "padstack": padstackID,
            "parameter_set": JSONDictionary(),
            "placement": ["shift": [0, 0], "angle": 0, "mirror": false] as JSONDictionary
        ]
        let package: JSONDictionary = ["pads": ["preview-pad": pad] as JSONDictionary]
        return packagePreviewGeometry(
            packageJSON: package,
            packageID: "padstack-preview",
            poolURL: poolURL
        ) { _ in padstackJSON }
    }
}

/// A package put on the board for a component: the board with it, and its id.
struct HorizontalBoardPackagePlacementDraft {
    var board: HorizontalBoard
    var placementID: String
}

extension HorizontalBoard {
    /// How many of `packageIDs` own none of `geometryIDs` (the info panel's
    /// unresolved-package count). A geometry id belongs to a package when it is
    /// the package id, or starts with it followed by a slash. So every
    /// slash-terminated prefix of every id is collected once, and each package
    /// costs one lookup instead of a scan of the whole board.
    static func unresolvedPackageCount(packageIDs: [String], geometryIDs: [String]) -> Int {
        guard !packageIDs.isEmpty else {
            return 0
        }
        var owners = Set<String>()
        owners.reserveCapacity(geometryIDs.count * 2)
        for geometryID in geometryIDs {
            let normalized = normalizedID(geometryID)
            owners.insert(normalized)
            var searchStart = normalized.startIndex
            while let slash = normalized[searchStart...].firstIndex(of: "/") {
                owners.insert(String(normalized[..<slash]))
                searchStart = normalized.index(after: slash)
            }
        }
        return packageIDs.count(where: { !owners.contains(normalizedID($0)) })
    }

    /// The board's unplaced-package column, built from the schematic's
    /// components the way the loader builds it from the block: every
    /// component with a part, carrying its connections for the pads.
    static func placeableObjects(fromSchematicComponents components: [String: SchematicComponentInfo]) -> [HorizontalUnplacedObject] {
        components.compactMap { componentID, component -> HorizontalUnplacedObject? in
            let normalizedComponentID = normalizedID(componentID)
            guard component.partID != nil else {
                return nil
            }
            var details = component.details ?? HorizontalComponentDetails(
                componentID: normalizedComponentID,
                refdes: component.refdes,
                value: component.value,
                partID: component.partID,
                noPopulate: component.noPopulate
            )
            details.connections = component.connections.reduce(into: [String: String]()) { result, item in
                if let netID = item.value.netID {
                    result[item.key] = normalizedID(netID)
                }
            }
            let label = nonEmpty(details.displayLabel) ?? nonEmpty(component.refdes) ?? nonEmpty(component.value) ?? String(componentID.prefix(8))
            return HorizontalUnplacedObject(
                id: normalizedComponentID,
                label: label,
                subtitle: "Package",
                componentID: normalizedComponentID,
                gateID: nil,
                details: details
            )
        }
        .sorted { lhs, rhs in
            lhs.label.localizedStandardCompare(rhs.label) == .orderedAscending
        }
    }

    /// Replaces the placeable list (and what is left of it once the placed
    /// packages are taken out).
    mutating func replacePlaceableObjects(_ objects: [HorizontalUnplacedObject]) {
        placeableObjects = objects
        unplacedObjects = Self.unplacedBoardObjects(placeableObjects: objects, placedPackages: packages)
    }

    /// Horizon's map-package tool: the component's package on the board at
    /// `position`, baked from the pool exactly as the loader bakes it, its
    /// pads on the nets the component's connections name. Nil when the part
    /// or its package is not in the pool.
    static func placingPackage(
        for object: HorizontalUnplacedObject,
        in board: HorizontalBoard,
        at position: HorizontalPoint,
        poolURL: URL
    ) -> HorizontalBoardPackagePlacementDraft? {
        guard let componentID = object.componentID.map(normalizedID),
              let details = object.details,
              let partID = details.partID.map(normalizedID) else {
            return nil
        }
        let component = BoardComponentInfo(
            partID: partID,
            refdes: details.refdes,
            value: details.value,
            noPopulate: details.noPopulate,
            connections: details.connections,
            details: details
        )
        var packageCache = [String: JSONDictionary]()
        var partPackageIDCache = [String: String]()
        var missingPartPackageIDs = Set<String>()
        guard let packageSelection = resolvedBoardPackage(
            for: partID,
            boardPackage: [:],
            poolURL: poolURL,
            cache: &packageCache,
            partPackageIDCache: &partPackageIDCache,
            missingPartPackageIDs: &missingPartPackageIDs
        ) else {
            return nil
        }

        let placementID = UUID().uuidString.lowercased()
        let transform = HorizontalPlacementTransform(shift: position, angle: 0, mirrored: false)
        var padstackCache = [String: JSONDictionary]()
        var missingPadstackCache = Set<String>()
        var expandedPadstackCache = [String: HorizontalExpandedPadstack]()
        var padstackShapeTemplateCache = [String: PadstackShapeGeometry]()
        var partPadGatePinPathCache = [String: [String: String]]()
        var missingPartPadGatePinPaths = Set<String>()
        let geometry = parseSinglePackageGeometry(
            boardPackageID: placementID,
            packageID: packageSelection.packageID,
            boardPackage: [:],
            packageJSON: packageSelection.packageJSON,
            packageTransform: transform,
            component: component,
            boardTexts: [:],
            titleValues: [:],
            poolURL: poolURL,
            nInnerLayers: max(board.copperLayerCount - 2, 0),
            boardParameterSet: boardRuleParameterSet(from: ["parameters": board.ruleParameters]),
            padstackCache: &padstackCache,
            missingPadstackCache: &missingPadstackCache,
            expandedPadstackCache: &expandedPadstackCache,
            padstackShapeTemplateCache: &padstackShapeTemplateCache,
            partPadGatePinPathCache: &partPadGatePinPathCache,
            missingPartPadGatePinPaths: &missingPartPadGatePinPaths
        )

        var packageModelMapCache = [String: [String: JSONDictionary]]()
        var partModelIDCache = [String: String]()
        var missingPartModelIDs = Set<String>()
        var package3DModelCache = [String: HorizontalPackage3DModel]()
        var missingPackage3DModels = Set<String>()
        var modelFileURLCache = [String: URL]()
        var missingModelFileURLs = Set<String>()
        let packageModel = resolvedPackage3DModel(
            for: ["component": componentID],
            component: component,
            poolURL: poolURL,
            packageCache: &packageCache,
            partPackageIDCache: &partPackageIDCache,
            missingPartPackageIDs: &missingPartPackageIDs,
            packageModelMapCache: &packageModelMapCache,
            partModelIDCache: &partModelIDCache,
            missingPartModelIDs: &missingPartModelIDs,
            package3DModelCache: &package3DModelCache,
            missingPackage3DModels: &missingPackage3DModels,
            modelFileURLCache: &modelFileURLCache,
            missingModelFileURLs: &missingModelFileURLs
        )

        var draft = board
        draft.packages.append(HorizontalPlacement(
            id: placementID,
            position: position,
            angle: 0,
            mirrored: false,
            label: nonEmpty(component.displayLabel) ?? object.label,
            componentID: componentID,
            componentDetails: details,
            packageID: packageModel?.packageID ?? packageSelection.packageID,
            modelID: packageModel?.modelID,
            model3D: packageModel?.model
        ))
        draft.packagePads.append(contentsOf: geometry.pads)
        draft.packageHoles.append(contentsOf: geometry.holes)
        draft.packagePolygons.append(contentsOf: geometry.polygons)
        draft.packageLines.append(contentsOf: geometry.lines)
        draft.packageArcs.append(contentsOf: geometry.arcs)
        draft.packageTexts.append(contentsOf: geometry.texts)
        draft.keepouts.append(contentsOf: geometry.keepouts)
        draft.packagePadPositions.merge(geometry.padPositions) { _, new in new }
        draft.unplacedObjects = unplacedBoardObjects(placeableObjects: draft.placeableObjects, placedPackages: draft.packages)
        // The rats' nest as the placement's commit will make it, after the
        // editor's connectivity pass. Horizon writes no net on a board
        // junction, so a board as loaded has none, and the airwire pass alone
        // joined no routed copper through a bend: placing a package on Board A
        // drew 327 airwires where the board had 31 (125). Only the airwires
        // come from the pass; the draft keeps its own nets until the commit.
        var resolved = HorizontalBoardConnectivity.recompute(draft)
        resolved.regenerateAirwires()
        draft.airwires = resolved.airwires
        return HorizontalBoardPackagePlacementDraft(board: draft, placementID: placementID)
    }

    /// The rats' nest again from what is on the board now: the loader's
    /// airwire pass, fed the pad nets the pad polygons carry.
    mutating func regenerateAirwires() {
        var padNetIDs = [String: String]()
        for pad in packagePads {
            guard let netID = pad.netID else {
                continue
            }
            guard let padPath = Self.padPath(forPadPolygonID: pad.id) else {
                continue
            }
            padNetIDs[padPath] = Self.normalizedID(netID)
        }
        airwires = Self.generateAirwires(
            junctions: junctions,
            junctionNetIDs: junctionNetIDs,
            packagePadPositions: packagePadPositions,
            packagePadNetIDs: padNetIDs,
            packagePadLayers: Self.padLayers(from: packagePads),
            tracks: tracks,
            netTies: netTies,
            vias: vias,
            planes: planes
        )
    }

    /// Package 3D model paths come out of a load relative to the pool the
    /// board was read from; after a reload from a snapshot they must point
    /// into the project's own pool again.
    mutating func rebasePackageModelURLs(poolURL: URL) {
        for index in packages.indices {
            guard var model = packages[index].model3D,
                  !model.filename.hasPrefix("/") else {
                continue
            }
            let candidate = model.filename
                .split(separator: "/")
                .reduce(poolURL) { url, component in
                    url.appendingPathComponent(String(component))
                }
            if let fileURL = Self.existingFileURL(candidate) {
                model.fileURL = fileURL
                packages[index].model3D = model
            }
        }
    }

    /// The polygons the board keeps in its planes and its own keepouts, as
    /// it loads them: each a polygon to pick, move and reshape as the
    /// board's own are (`liftPlaneOutlines`). A package's keepouts are its
    /// package's, which moves them whole.
    var outlinePolygons: [HorizontalPolygon] {
        planes.compactMap(\.fallbackPolygon) + keepouts.filter { !$0.id.contains("/") }.map(\.polygon)
    }

    /// A plane's outline lives in the plane (`fallbackPolygon`), and a
    /// keepout's in the keepout, not among `polygons`, as the board loads:
    /// Horizon's plane and keepout hold their polygon, and everything that
    /// draws, pours or exports `polygons` takes them for polygons of their own
    /// (an export writes one on copper as copper). An edit that changes
    /// polygons by their parts (a move, a turn, a mirror, a delete, a rounded
    /// corner, the inspector) puts the outlines among them for its length,
    /// and `lowerPlaneOutlines` gives them back after. Returns the ids,
    /// normalized, of the outlines it put there.
    mutating func liftPlaneOutlines() -> Set<String> {
        var present = Set(polygons.map { Self.normalizedID($0.id) })
        var lifted = Set<String>()
        let planeOutlines = planes.filter { !$0.id.contains("/") }.compactMap(\.fallbackPolygon)
        let keepoutOutlines = keepouts.filter { !$0.id.contains("/") }.map(\.polygon)
        for outline in planeOutlines + keepoutOutlines {
            guard present.insert(Self.normalizedID(outline.id)).inserted else {
                continue
            }
            polygons.append(outline)
            lifted.insert(Self.normalizedID(outline.id))
        }
        return lifted
    }

    /// Each plane and keepout takes its outline, and the outline's layer,
    /// back out of `polygons`, as the edit left it, so a plane or keepout goes
    /// wherever its polygon is moved or reshaped. One whose outline the edit
    /// took away (`lifted` names those put there) goes with it, as Horizon's
    /// Board::delete_dependants takes a plane or keepout whose polygon is
    /// gone, and its removal is flagged for the writer. Run on its own it
    /// also takes in an outline left among `polygons`, which a plane defined
    /// on an existing polygon left there before.
    mutating func lowerPlaneOutlines(lifted: Set<String> = []) {
        guard !planes.isEmpty || !keepouts.isEmpty else {
            return
        }
        var polygonsByID = [String: HorizontalPolygon]()
        for polygon in polygons {
            polygonsByID[Self.normalizedID(polygon.id)] = polygonsByID[Self.normalizedID(polygon.id)] ?? polygon
        }
        var taken = Set<String>()
        var removedPlaneIDs = [String]()
        for index in planes.indices where !planes[index].id.contains("/") {
            let id = Self.normalizedID(planes[index].polygonID)
            if let polygon = polygonsByID[id] {
                planes[index].fallbackPolygon = polygon
                planes[index].layer = polygon.layer
                taken.insert(id)
            } else if lifted.contains(id) {
                removedPlaneIDs.append(planes[index].id)
            }
        }
        if !removedPlaneIDs.isEmpty {
            let removed = Set(removedPlaneIDs.map(Self.normalizedID))
            planes.removeAll { removed.contains(Self.normalizedID($0.id)) }
            self.removedPlaneIDs.formUnion(removedPlaneIDs)
        }
        var removedKeepoutIDs = [String]()
        for index in keepouts.indices where !keepouts[index].id.contains("/") {
            let id = Self.normalizedID(keepouts[index].polygonID)
            if let polygon = polygonsByID[id] {
                keepouts[index].polygon = polygon
                taken.insert(id)
            } else if lifted.contains(id) {
                removedKeepoutIDs.append(keepouts[index].id)
            }
        }
        if !removedKeepoutIDs.isEmpty {
            let removed = Set(removedKeepoutIDs.map(Self.normalizedID))
            keepouts.removeAll { removed.contains(Self.normalizedID($0.id)) }
            self.removedKeepoutIDs.formUnion(removedKeepoutIDs)
        }
        if !taken.isEmpty {
            polygons.removeAll { taken.contains(Self.normalizedID($0.id)) }
        }
    }

    /// A plane whose net the schematic no longer has is gone with the net.
    mutating func removePlanesWithDeletedNets() {
        let validNetIDs = Set(netDetails.keys.map(Self.normalizedID))
        planes.removeAll { plane in
            guard let netID = plane.netID.map(Self.normalizedID) else {
                return true
            }
            return !validNetIDs.contains(netID)
        }
    }
}

// MARK: - Airwires that follow a move

extension HorizontalBoard {
    /// The rats' nest of the nets a move drags, worked out for wherever the
    /// move has got to: what Horizon's move tool shows while a part is in
    /// flight.
    ///
    /// Made once when the move starts, it splits each such net into what
    /// stays put (its pieces, joined by tracks, coincident copper and plane
    /// fills, and the tree of airwires between them) and what moves. A step
    /// then only joins the moving copper to whatever it now touches and reruns
    /// the tree over the fixed tree's edges, each moving node's nearest link
    /// to every piece, and the links between moving nodes. Adding nodes to a
    /// graph never brings back an old edge its tree had left out, so that is
    /// the whole rats' nest, for the moving nodes times the net's nodes per
    /// step instead of the net's nodes squared.
    struct MovingAirwires: Sendable {
        fileprivate struct Link: Sendable {
            var lhs: Int
            var rhs: Int
            var weightSquared: Double
            var from: HorizontalPoint
            var to: HorizontalPoint
        }

        /// A track or net tie with an end the move carries.
        fileprivate struct Segment: Sendable {
            var from: HorizontalPoint
            var fromMoves: Bool
            var to: HorizontalPoint
            var toMoves: Bool
        }

        /// One poured fragment of the net, and the fixed piece it already
        /// joins, if any.
        fileprivate struct Fill: Sendable {
            var layer: Int
            var paths: [PlanePath]
            var component: Int?
        }

        fileprivate struct Net: Sendable {
            var netID: String
            var fixedPoints: [HorizontalPoint]
            var fixedComponents: [Int]
            var componentCount: Int
            var componentByPointKey: [String: Int]
            var fixedTree: [Link]
            var movingPoints: [HorizontalPoint]
            var movingLayers: [Set<Int>?]
            var segments: [Segment]
            var fills: [Fill]
            /// The links between moving nodes that a tree could ever use: the
            /// minimum tree over the moving nodes alone, worked out once. A
            /// move carries them rigidly, so their distances never change,
            /// and a link between two moving nodes that isn't in that tree is
            /// the longest on a cycle of shorter ones and never joins
            /// anything. Nil leaves every pair to be linked.
            var movingTree: [(lhs: Int, rhs: Int, weightSquared: Double)]?
            /// For a net the move carries whole (no fixed copper, no fill, no
            /// track with an end left behind), its airwires where the move
            /// started: a rigid move takes the tree with it, every distance
            /// the same, so each step places these rather than working the
            /// tree out again (Select All's hundreds of pads a net).
            var carriedAirwires: [HorizontalSegment]?

            /// Elements are the fixed pieces (`0..<componentCount`) and then the
            /// moving nodes, in order. `placement` takes moving copper from
            /// where it started to where the move has it now: a shift, and the
            /// turns R and T made on the way (122).
            func airwires(placement: HorizontalPlacementTransform) -> [HorizontalSegment] {
                if let carriedAirwires {
                    return carriedAirwires.map { airwire in
                        var airwire = airwire
                        airwire.from = placement.applying(to: airwire.from)
                        airwire.to = placement.applying(to: airwire.to)
                        return airwire
                    }
                }
                return workedOutAirwires(placement: placement)
            }

            /// Whether the move carries the whole net.
            var isCarriedWhole: Bool {
                componentCount == 0 && fixedPoints.isEmpty && fills.isEmpty
                    && segments.allSatisfy { $0.fromMoves && $0.toMoves }
            }

            func workedOutAirwires(placement: HorizontalPlacementTransform) -> [HorizontalSegment] {
                let pieceCount = componentCount
                let moving = movingPoints.map { placement.applying(to: $0) }
                var disjointSet = HorizontalBoard.BoardAirwireDisjointSet(count: pieceCount + moving.count)

                // Moving copper on fixed copper or on itself.
                var movingByPointKey = [String: [Int]]()
                for (index, point) in moving.enumerated() {
                    let key = HorizontalBoard.pointKey(point)
                    movingByPointKey[key, default: []].append(index)
                    if let component = componentByPointKey[key] {
                        _ = disjointSet.union(component, pieceCount + index)
                    }
                }
                for indices in movingByPointKey.values where indices.count > 1 {
                    for index in indices.dropFirst() {
                        _ = disjointSet.union(pieceCount + indices[0], pieceCount + index)
                    }
                }

                // Tracks that follow the move join whatever their ends now touch.
                func elements(at point: HorizontalPoint) -> [Int] {
                    let key = HorizontalBoard.pointKey(point)
                    var result = (movingByPointKey[key] ?? []).map { pieceCount + $0 }
                    if let component = componentByPointKey[key] {
                        result.append(component)
                    }
                    return result
                }
                for segment in segments {
                    let from = elements(at: segment.fromMoves ? placement.applying(to: segment.from) : segment.from)
                    let to = elements(at: segment.toMoves ? placement.applying(to: segment.to) : segment.to)
                    for lhs in from {
                        for rhs in to {
                            _ = disjointSet.union(lhs, rhs)
                        }
                    }
                }

                // Moving copper inside one of the net's fills.
                for fill in fills {
                    var first = fill.component
                    for (index, point) in moving.enumerated() {
                        guard let layers = movingLayers[index],
                              layers.contains(fill.layer) || layers.contains(HorizontalBoard.airwireAnyLayer),
                              fill.paths.filter({ $0.contains(point) }).count % 2 == 1 else {
                            continue
                        }
                        if let first {
                            _ = disjointSet.union(first, pieceCount + index)
                        } else {
                            first = pieceCount + index
                        }
                    }
                }

                // The fixed tree, plus every link a moving node could add.
                var links = fixedTree
                for index in moving.indices {
                    var nearest = [(weightSquared: Double, point: HorizontalPoint)?](repeating: nil, count: pieceCount)
                    for (fixedIndex, point) in fixedPoints.enumerated() {
                        let component = fixedComponents[fixedIndex]
                        let weightSquared = HorizontalBoard.squaredDistance(moving[index], point)
                        if nearest[component].map({ weightSquared < $0.weightSquared }) ?? true {
                            nearest[component] = (weightSquared, point)
                        }
                    }
                    for (component, best) in nearest.enumerated() {
                        guard let best else {
                            continue
                        }
                        links.append(Link(
                            lhs: component,
                            rhs: pieceCount + index,
                            weightSquared: best.weightSquared,
                            from: best.point,
                            to: moving[index]
                        ))
                    }
                    if movingTree == nil {
                        for other in moving.indices where other > index {
                            links.append(Link(
                                lhs: pieceCount + index,
                                rhs: pieceCount + other,
                                weightSquared: HorizontalBoard.squaredDistance(moving[index], moving[other]),
                                from: moving[index],
                                to: moving[other]
                            ))
                        }
                    }
                }
                for edge in movingTree ?? [] {
                    links.append(Link(
                        lhs: pieceCount + edge.lhs,
                        rhs: pieceCount + edge.rhs,
                        weightSquared: edge.weightSquared,
                        from: moving[edge.lhs],
                        to: moving[edge.rhs]
                    ))
                }
                links.sort { $0.weightSquared < $1.weightSquared }

                var airwires = [HorizontalSegment]()
                for link in links where disjointSet.union(link.lhs, link.rhs) && link.weightSquared > 0 {
                    airwires.append(HorizontalSegment(
                        id: "airwire/\(netID)/\(airwires.count + 1)",
                        from: link.from,
                        to: link.to,
                        width: 0,
                        layer: nil,
                        netID: netID
                    ))
                }
                return airwires
            }
        }

        fileprivate var nets: [Net]

        /// Prim's minimum tree over `points`, by squared distance: each edge
        /// as the indices of its ends.
        fileprivate static func minimumTree(over points: [HorizontalPoint]) -> [(lhs: Int, rhs: Int, weightSquared: Double)] {
            guard points.count > 1 else {
                return []
            }
            var inTree = [Bool](repeating: false, count: points.count)
            var best = [Double](repeating: .infinity, count: points.count)
            var from = [Int](repeating: 0, count: points.count)
            var edges = [(lhs: Int, rhs: Int, weightSquared: Double)]()
            edges.reserveCapacity(points.count - 1)
            var current = 0
            inTree[0] = true
            for _ in 1..<points.count {
                var next = -1
                var nextWeight = Double.infinity
                for index in points.indices where !inTree[index] {
                    let weight = HorizontalBoard.squaredDistance(points[current], points[index])
                    if weight < best[index] {
                        best[index] = weight
                        from[index] = current
                    }
                    if best[index] < nextWeight {
                        nextWeight = best[index]
                        next = index
                    }
                }
                guard next >= 0 else {
                    break
                }
                inTree[next] = true
                edges.append((from[next], next, nextWeight))
                current = next
            }
            return edges
        }

        /// The nets whose airwires these replace while the move lasts.
        var netIDs: Set<String> {
            Set(nets.map(\.netID))
        }

        var isEmpty: Bool {
            nets.isEmpty
        }

        /// The airwires of those nets with the moving copper `offset` from
        /// where it started.
        func airwires(offset: HorizontalPoint) -> [HorizontalSegment] {
            airwires(placement: HorizontalPlacementTransform(shift: offset, angle: 0, mirrored: false))
        }

        /// The airwires of those nets with the moving copper placed by
        /// `placement`: shifted, and turned as R and T turned it (122).
        func airwires(placement: HorizontalPlacementTransform) -> [HorizontalSegment] {
            nets.flatMap { $0.airwires(placement: placement) }
        }
    }

    /// The moving-airwire model for a move of these: packages (all their
    /// pads), vias and junctions, by normalized id, and tracks or net ties
    /// whose ends follow. A junction at an end that follows moves with it,
    /// listed or not, as the move's plan never lists one. Empty when the move
    /// drags too much copper for a live rats' nest to be worth it, as when the
    /// whole board moves.
    func movingAirwires(
        packageIDs: Set<String>,
        viaIDs: Set<String>,
        junctionIDs: Set<String>,
        segmentEnds: [String: (from: Bool, to: Bool)],
        planeIDs: Set<String> = []
    ) -> MovingAirwires {
        struct Node {
            var point: HorizontalPoint
            var layers: Set<Int>?
            var moves: Bool
        }

        var padNetIDs = [String: String]()
        for pad in packagePads {
            guard let netID = pad.netID, let padPath = Self.padPath(forPadPolygonID: pad.id) else {
                continue
            }
            padNetIDs[padPath] = Self.normalizedID(netID)
        }
        let padLayers = Self.padLayers(from: packagePads)

        var nodesByNet = [String: [Node]]()
        func add(_ point: HorizontalPoint, netID: String?, layers: Set<Int>?, moves: Bool) {
            guard let netID = netID.map(Self.normalizedID) else {
                return
            }
            nodesByNet[netID, default: []].append(Node(point: point, layers: layers, moves: moves))
        }
        var segmentsByNet = [String: [(segment: HorizontalSegment, ends: (from: Bool, to: Bool))]]()
        var netsWithMovingSegments = Set<String>()
        var movingEndKeysByNet = [String: Set<String>]()
        for segment in tracks + netTies {
            guard let netID = segment.netID.map(Self.normalizedID) else {
                continue
            }
            let ends = segmentEnds[Self.normalizedID(segment.id)] ?? (false, false)
            segmentsByNet[netID, default: []].append((segment, ends))
            if ends.from || ends.to {
                netsWithMovingSegments.insert(netID)
            }
            if ends.from {
                movingEndKeysByNet[netID, default: []].insert(Self.pointKey(segment.from))
            }
            if ends.to {
                movingEndKeysByNet[netID, default: []].insert(Self.pointKey(segment.to))
            }
        }

        let junctionLayers = Self.airwireJunctionLayers(tracks: tracks)
        for (junctionID, point) in junctions {
            let netID = junctionNetIDs[junctionID].map(Self.normalizedID)
            // A junction left behind by the track ends on it would be a piece
            // of the net on its own, and draw an airwire to where it was.
            let carried = netID.flatMap { movingEndKeysByNet[$0]?.contains(Self.pointKey(point)) } ?? false
            add(
                point,
                netID: netID,
                layers: netID.flatMap { junctionLayers[$0]?[Self.pointKey(point)] },
                moves: carried || junctionIDs.contains(Self.normalizedID(junctionID))
            )
        }
        for (padPath, point) in packagePadPositions {
            let packageID = padPath.split(separator: "/", maxSplits: 1).first.map { Self.normalizedID(String($0)) } ?? ""
            add(
                point,
                netID: padNetIDs[padPath],
                layers: padLayers[padPath] ?? [Self.airwireAnyLayer],
                moves: packageIDs.contains(packageID)
            )
        }
        for via in vias {
            let layers: Set<Int>
            if !via.connectedLayers.isEmpty {
                layers = Set(via.connectedLayers)
            } else if let layer = via.layer {
                layers = [layer]
            } else {
                layers = [Self.airwireAnyLayer]
            }
            add(via.position, netID: via.netID, layers: layers, moves: viaIDs.contains(Self.normalizedID(via.id)))
        }

        let movedNetIDs = Set(nodesByNet.filter { $0.value.contains(where: \.moves) }.keys).union(netsWithMovingSegments)
        let movingNodeCount = movedNetIDs.reduce(0) { $0 + (nodesByNet[$1]?.filter(\.moves).count ?? 0) }
        guard movingNodeCount <= 2_000 else {
            return MovingAirwires(nets: [])
        }
        let planesByNet = Dictionary(grouping: planes.filter { $0.netID != nil && $0.layer != nil }) { Self.normalizedID($0.netID!) }

        func onLayer(_ layers: Set<Int>?, _ layer: Int) -> Bool {
            guard let layers else {
                return false
            }
            return layers.contains(layer) || layers.contains(Self.airwireAnyLayer)
        }

        var nets = [MovingAirwires.Net]()
        for netID in movedNetIDs.sorted() {
            let nodes = nodesByNet[netID] ?? []
            guard nodes.count > 1 else {
                continue
            }
            let fixed = nodes.filter { !$0.moves }
            let moving = nodes.filter(\.moves)
            // A net the move carries whole, its planes (`planeIDs`, outlines
            // moved whole) and all: the rats' nest it has where the move
            // starts is the one it has at every step, carried along.
            let netPlanes = planesByNet[netID] ?? []
            if fixed.isEmpty,
               netPlanes.allSatisfy({ planeIDs.contains(Self.normalizedID($0.id)) }),
               (segmentsByNet[netID] ?? []).allSatisfy({ $0.1.from && $0.1.to }) {
                var net = MovingAirwires.Net(
                    netID: netID,
                    fixedPoints: [],
                    fixedComponents: [],
                    componentCount: 0,
                    componentByPointKey: [:],
                    fixedTree: [],
                    movingPoints: [],
                    movingLayers: [],
                    segments: [],
                    fills: []
                )
                net.carriedAirwires = airwires.filter { $0.netID.map(Self.normalizedID) == netID }
                nets.append(net)
                continue
            }

            // The fixed pieces: coincident copper, tracks with neither end
            // moving, and plane fills, as `generateAirwires` joins them.
            var disjointSet = BoardAirwireDisjointSet(count: fixed.count)
            var fixedByPointKey = [String: [Int]]()
            for (index, node) in fixed.enumerated() {
                fixedByPointKey[Self.pointKey(node.point), default: []].append(index)
            }
            for indices in fixedByPointKey.values where indices.count > 1 {
                for index in indices.dropFirst() {
                    _ = disjointSet.union(indices[0], index)
                }
            }
            var segments = [MovingAirwires.Segment]()
            for (segment, ends) in segmentsByNet[netID] ?? [] {
                if ends.from || ends.to {
                    segments.append(MovingAirwires.Segment(from: segment.from, fromMoves: ends.from, to: segment.to, toMoves: ends.to))
                    continue
                }
                guard let fromIndices = fixedByPointKey[Self.pointKey(segment.from)],
                      let toIndices = fixedByPointKey[Self.pointKey(segment.to)] else {
                    continue
                }
                _ = disjointSet.union(fromIndices[0], toIndices[0])
            }
            var fillAnchors = [(layer: Int, paths: [PlanePath], anchor: Int?)]()
            for plane in planesByNet[netID] ?? [] {
                guard let layer = plane.layer else {
                    continue
                }
                for fragment in plane.fragments where !fragment.paths.isEmpty {
                    let paths = fragment.containmentPaths
                    var anchor: Int?
                    for (index, node) in fixed.enumerated() where onLayer(node.layers, layer) {
                        guard paths.filter({ $0.contains(node.point) }).count % 2 == 1 else {
                            continue
                        }
                        if let anchor {
                            _ = disjointSet.union(anchor, index)
                        } else {
                            anchor = index
                        }
                    }
                    fillAnchors.append((layer, paths, anchor))
                }
            }

            var componentByRoot = [Int: Int]()
            var fixedComponents = [Int]()
            fixedComponents.reserveCapacity(fixed.count)
            for index in fixed.indices {
                let root = disjointSet.find(index)
                if let component = componentByRoot[root] {
                    fixedComponents.append(component)
                } else {
                    let component = componentByRoot.count
                    componentByRoot[root] = component
                    fixedComponents.append(component)
                }
            }
            var componentByPointKey = [String: Int]()
            for (key, indices) in fixedByPointKey {
                componentByPointKey[key] = fixedComponents[indices[0]]
            }

            let airwireNodes = fixed.map { BoardAirwireNode(point: $0.point, layers: $0.layers) }
            let fixedTree = Self.minimumAirwireEdges(nodes: airwireNodes, disjointSet: &disjointSet).map { edge in
                MovingAirwires.Link(
                    lhs: fixedComponents[edge.from],
                    rhs: fixedComponents[edge.to],
                    weightSquared: edge.weightSquared,
                    from: fixed[edge.from].point,
                    to: fixed[edge.to].point
                )
            }

            var net = MovingAirwires.Net(
                netID: netID,
                fixedPoints: fixed.map(\.point),
                fixedComponents: fixedComponents,
                componentCount: componentByRoot.count,
                componentByPointKey: componentByPointKey,
                fixedTree: fixedTree,
                movingPoints: moving.map(\.point),
                movingLayers: moving.map(\.layers),
                segments: segments,
                fills: fillAnchors.map { fill in
                    MovingAirwires.Fill(layer: fill.layer, paths: fill.paths, component: fill.anchor.map { fixedComponents[$0] })
                }
            )
            if net.isCarriedWhole {
                net.carriedAirwires = net.workedOutAirwires(placement: .identity)
            } else if net.movingPoints.count > 8 {
                net.movingTree = MovingAirwires.minimumTree(over: net.movingPoints)
            }
            nets.append(net)
        }
        return MovingAirwires(nets: nets)
    }
}
