import Foundation

struct HorizontalSchematicBlockNetResource {
    var name: String
    var isPort: Bool
    var portDirection: String
}

struct HorizontalSchematicBlockResource {
    var symbolURL: URL
    var name: String
    var nets: [String: HorizontalSchematicBlockNetResource]
}

struct HorizontalSchematicNoPopulateMark: Identifiable, Hashable {
    var id: String
    var symbolID: String
    var firstLine: HorizontalSegment
    var secondLine: HorizontalSegment

    var points: [HorizontalPoint] {
        [firstLine.from, firstLine.to, secondLine.from, secondLine.to]
    }
}

extension HorizontalSchematicNoPopulateMark {
    /// Horizon's cross over a do-not-populate symbol: `bounds`, the symbol's
    /// box where `transform` places it, grown by 0.2 mm and crossed corner
    /// to corner with 0.2 mm lines.
    init(symbolID: String, bounds: HorizontalRect, transform: HorizontalPlacementTransform = .identity) {
        let padding = 200_000.0
        let lineWidth = 200_000.0
        let min = HorizontalPoint(x: bounds.minX - padding, y: bounds.minY - padding)
        let max = HorizontalPoint(x: bounds.maxX + padding, y: bounds.maxY + padding)
        let topLeft = HorizontalPoint(x: min.x, y: max.y)
        let bottomRight = HorizontalPoint(x: max.x, y: min.y)
        self.init(
            id: "\(symbolID)/nopopulate",
            symbolID: symbolID,
            firstLine: HorizontalSegment(
                id: "\(symbolID)/nopopulate/0",
                from: transform.applying(to: min),
                to: transform.applying(to: max),
                width: lineWidth,
                layer: nil
            ),
            secondLine: HorizontalSegment(
                id: "\(symbolID)/nopopulate/1",
                from: transform.applying(to: topLeft),
                to: transform.applying(to: bottomRight),
                width: lineWidth,
                layer: nil
            )
        )
    }
}

/// A pool frame a sheet can draw its title block with.
struct HorizontalSheetFrameOption: Identifiable, Hashable {
    /// The frame's uuid, lowercased.
    var id: String
    var name: String
    /// Where a frame the project pool lacks comes from: a sheet taking it
    /// caches it into the project pool first. nil for the project's own.
    var source: HorizontalPoolLibraryItem? = nil
}

struct HorizontalSchematicPartPlacementDraft {
    var sheet: HorizontalSchematicSheet
    var symbolInstanceID: String
    var componentID: String
}

struct SchematicComponentInfo {
    var refdes: String
    var value: String
    var partID: String?
    var noPopulate: Bool
    var gateSuffixes: [String: String]
    var gateSymbolIDs: [String: String]
    var altPins: [String: SchematicAltPinInfo]
    var connections: [String: SchematicConnectionState]
    var details: HorizontalComponentDetails?
}

struct SchematicAltPinInfo {
    var pinNames: [String]
    var usePrimaryName: Bool
    var useCustomName: Bool
    var customName: String
    var customDirection: String
}

enum SchematicConnectionState: Equatable {
    case connected(String)
    case notConnected

    var netID: String? {
        switch self {
        case .connected(let netID):
            return netID
        case .notConnected:
            return nil
        }
    }
}

struct HorizontalSchematicSheet: Identifiable {
    var id: String
    var name: String
    var index: Int
    var grid: HorizontalGridSettings
    var netClasses: [HorizontalNetClass]
    var junctions: [String: HorizontalPoint]
    var junctionNetIDs: [String: String]
    var netDetails: [String: HorizontalNetDetails]
    var netLines: [HorizontalSegment]
    var drawingLines: [HorizontalSegment]
    var drawingArcs: [HorizontalArc]
    var busLabels: [HorizontalBusLabel]
    var busRipperLines: [HorizontalSegment]
    var busRipperTexts: [HorizontalText]
    var blockSymbolLines: [HorizontalSegment]
    var blockSymbolPorts: [HorizontalSegment]
    var blockSymbolTexts: [HorizontalText]
    /// What the block symbol artwork above was baked from, one per symbol.
    var blockSymbols: [HorizontalSchematicBlockSymbol] = []
    var netTies: [HorizontalSchematicNetTie]
    /// The block's buses, which the labels and rippers above draw. A sheet
    /// carries them so a tool can offer the buses that exist rather than
    /// only the ones already drawn on this page.
    var busDetails: [HorizontalBusDetails] = []
    /// The block's net ties, for the same reason: a tie exists whether or
    /// not any sheet draws it.
    var netTieDetails: [HorizontalNetTieDetails] = []
    var symbols: [HorizontalPlacement]
    var symbolLines: [HorizontalSegment]
    var symbolPins: [HorizontalSegment]
    var symbolPinCircles: [HorizontalCircle]
    var symbolPolygons: [HorizontalPolygon]
    var symbolTexts: [HorizontalText]
    var noPopulateMarks: [HorizontalSchematicNoPopulateMark]
    var frameLines: [HorizontalSegment]
    var framePolygons: [HorizontalPolygon]
    var frameTexts: [HorizontalText]
    /// The pool frame the sheet names (`frame`, lowercased), and that
    /// frame's name when the project pool has it. A sheet with no frame has
    /// neither; one naming a frame the pool lacks has only the id.
    var frameID: String? = nil
    var frameName: String? = nil
    /// The frame texts that show a sheet number, by text id, with every
    /// title-block value filled in but `$sheet_idx` and `$sheet_total`, so a
    /// page of a hierarchy can be numbered as Horizon numbers it.
    var frameNumberTemplates: [String: String] = [:]
    var texts: [HorizontalText]
    /// What `$key` in one of the sheet's texts stands for: the title-block
    /// values its frame draws. A text smashed out of a symbol adds its
    /// component's (`textVariables(forTextID:)`).
    var textVariables = HorizontalTextVariables()
    /// Pool editors only: the symbol's or frame's own polygons, editable as
    /// whole objects (`sheet/polygon/<uuid>` ids).
    var drawingPolygons: [HorizontalPolygon] = []
    /// Symbol editor only: the pins as objects; their artwork is baked into
    /// `symbolPins` / `symbolPinCircles` / `symbolTexts` per pin.
    var editablePins: [HorizontalSymbolPin] = []
    var netLabels: [HorizontalSchematicNetLabel]
    /// Nets deleted on this sheet (power nets nothing uses): taken out of
    /// the block on save, since `netDetails` alone cannot say "gone".
    var removedNetIDs: Set<String> = []
    /// Pin connections dropped on this sheet (the last wire to the pin was
    /// deleted), as gate/pin paths by component: taken out of the block on
    /// save unless the pin has been connected again since.
    var removedConnections: [String: Set<String>] = [:]
    var powerSymbols: [HorizontalPowerSymbol]
    var powerSymbolLines: [HorizontalSegment]
    var powerSymbolCircles: [HorizontalCircle]
    var powerSymbolTexts: [HorizontalText]
    var placeableObjects: [HorizontalUnplacedObject] = []
    var unplacedObjects: [HorizontalUnplacedObject] = []
    var addedComponents: [HorizontalSchematicComponentRecord] = []
    var componentInfo: [String: SchematicComponentInfo] = [:]
    var warningContext = HorizontalSchematicWarningContext()
    var bounds: HorizontalRect

    var junctionCount: Int { junctions.count }
    var netLineCount: Int { netLines.count }
    var drawingLineCount: Int { drawingLines.count + drawingArcs.count }
    var busLabelCount: Int { busLabels.count }
    var busRipperCount: Int { busRipperLines.count }
    var blockSymbolCount: Int {
        Set(
            (blockSymbolLines.map(\.id) + blockSymbolPorts.map(\.id) + blockSymbolTexts.map(\.id)).map {
                $0.split(separator: "/").first.map(String.init) ?? $0
            }
        ).count
    }
    var symbolCount: Int { symbols.count }
    var symbolPinCount: Int { symbolPins.count }
    var netTieCount: Int { netTies.count }
    var netLabelCount: Int { netLabels.count }
    var powerSymbolCount: Int {
        if !powerSymbols.isEmpty {
            return powerSymbols.count
        }
        return Set(powerSymbolLines.map { $0.id.split(separator: "/").first.map(String.init) ?? $0.id }).count
    }
    var textCount: Int { texts.count }
    var totalNetLength: Double { netLines.reduce(0) { $0 + $1.length } }
    var totalBusRipperLength: Double { busRipperLines.reduce(0) { $0 + $1.length } }
}

struct HorizontalSchematic {
    var url: URL
    var uuid: String
    var name: String
    var sheetName: String
    var grid: HorizontalGridSettings
    var netClasses: [HorizontalNetClass]
    var sheets: [HorizontalSchematicSheet]
    var junctions: [String: HorizontalPoint]
    var junctionNetIDs: [String: String]
    var netDetails: [String: HorizontalNetDetails]
    var netLines: [HorizontalSegment]
    var drawingLines: [HorizontalSegment]
    var drawingArcs: [HorizontalArc]
    var busLabels: [HorizontalBusLabel]
    var busRipperLines: [HorizontalSegment]
    var busRipperTexts: [HorizontalText]
    var blockSymbolLines: [HorizontalSegment]
    var blockSymbolPorts: [HorizontalSegment]
    var blockSymbolTexts: [HorizontalText]
    var netTies: [HorizontalSchematicNetTie]
    var symbols: [HorizontalPlacement]
    var symbolLines: [HorizontalSegment]
    var symbolPins: [HorizontalSegment]
    var symbolPinCircles: [HorizontalCircle]
    var symbolPolygons: [HorizontalPolygon]
    var symbolTexts: [HorizontalText]
    var noPopulateMarks: [HorizontalSchematicNoPopulateMark]
    var frameLines: [HorizontalSegment]
    var framePolygons: [HorizontalPolygon]
    var frameTexts: [HorizontalText]
    var texts: [HorizontalText]
    var netLabels: [HorizontalSchematicNetLabel]
    var powerSymbols: [HorizontalPowerSymbol]
    var powerSymbolLines: [HorizontalSegment]
    var powerSymbolCircles: [HorizontalCircle]
    var powerSymbolTexts: [HorizontalText]
    var placeableObjects: [HorizontalUnplacedObject]
    var unplacedObjects: [HorizontalUnplacedObject]
    var bounds: HorizontalRect
    /// The frames a sheet can be given: the project pool's
    /// (`frames/`, where a sheet's frame is drawn from), by name.
    var availableFrames: [HorizontalSheetFrameOption] = []

    private struct SchematicBlockInfo {
        var connectivityJSON: JSONDictionary = [:]
        var components: [String: SchematicComponentInfo] = [:]
        var nets: [String: SchematicNetInfo] = [:]
        var buses: [String: SchematicBusInfo] = [:]
        var blockInstances: [String: SchematicBlockInstanceInfo] = [:]
        var netTies: [String: SchematicNetTieInfo] = [:]
        var netClasses: [HorizontalNetClass] = []
        var netDetails: [String: HorizontalNetDetails] = [:]
        var projectMeta: [String: String] = [:]

        /// The buses as a sheet publishes them, named and ordered so a picker
        /// can show them without knowing how the file spells them.
        var busDetails: [HorizontalBusDetails] {
            buses
                .map { id, bus in
                    HorizontalBusDetails(
                        id: id,
                        name: bus.name,
                        members: bus.members
                            .map { HorizontalBusDetails.Member(id: $0.key, name: $0.value.name, netID: $0.value.netID) }
                            .sorted { HorizontalNetNameOrder.precedes($0.name, $1.name) }
                    )
                }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }

        /// The net ties as a sheet publishes them, with both nets named.
        var netTieDetails: [HorizontalNetTieDetails] {
            netTies
                .map { id, tie in
                    HorizontalNetTieDetails(
                        id: id,
                        primaryID: tie.primaryID,
                        secondaryID: tie.secondaryID,
                        primaryName: tie.primaryName,
                        secondaryName: tie.secondaryName
                    )
                }
                .sorted { HorizontalNetNameOrder.precedes($0.primaryName, $1.primaryName) }
        }
    }

    private struct SchematicNetInfo {
        var name: String
        var netClassName: String?
        var isPower: Bool
        var isPort: Bool
        var portDirection: String
        var powerSymbolStyle: String
        var powerSymbolNameVisible: Bool
    }

    private struct SchematicBusInfo {
        var name: String
        var members: [String: SchematicBusMemberInfo]
    }

    private struct SchematicBusMemberInfo {
        var name: String
        var netID: String?
    }

    private struct SchematicBlockInstanceInfo {
        var blockID: String
        var refdes: String
        var connections: [String: SchematicConnectionState]
    }

    private struct SchematicNetTieInfo {
        var primaryID: String?
        var secondaryID: String?
        var primaryName: String
        var secondaryName: String
    }

    private struct SchematicPartInfo {
        var padNamesByGatePin: [String: [String]]
        var details: PartDetails?
    }

    private struct PartDetails {
        var value: String?
        var mpn: String?
        var manufacturer: String?
        var packageName: String?
        var description: String?
        var datasheet: String?
        var parametricValues: [String: String]
        /// The part through its base, which a part derived from this one
        /// resolves against.
        var part: HorizontalResolvedPart
    }

    private struct SchematicFrameArtwork {
        var lines: [HorizontalSegment] = []
        var polygons: [HorizontalPolygon] = []
        var texts: [HorizontalText] = []
        var numberTemplates: [String: String] = [:]

        var points: [HorizontalPoint] {
            var result = [HorizontalPoint]()
            appendPoints(to: &result)
            return result
        }

        func appendPoints(to result: inout [HorizontalPoint]) {
            for line in lines {
                result.append(line.from)
                result.append(line.to)
            }
            for polygon in polygons {
                result.append(contentsOf: polygon.vertices)
            }
            for text in texts {
                result.append(contentsOf: text.renderBoundsPoints)
            }
        }

        static let empty = SchematicFrameArtwork()
    }

    private struct SchematicSymbolResource {
        var unitID: String?
        var version: Int
        var junctions: [String: HorizontalPoint]
        var pins: [String: JSONDictionary]
        var lines: [String: JSONDictionary]
        var arcs: [String: JSONDictionary]
        var polygons: [String: JSONDictionary]
        var texts: [String: JSONDictionary]
        var textPlacements: [String: JSONDictionary]
    }

    private struct SchematicUnitPinInfo {
        var primaryName: String
        var primaryDirection: String
        var alternateNames: [String: String]
        var alternateNameOptions: [HorizontalSymbolPinNameOption]
    }

    private struct SchematicSymbolArtwork {
        var lines: [HorizontalSegment] = []
        var pins: [HorizontalSegment] = []
        var pinCircles: [HorizontalCircle] = []
        var polygons: [HorizontalPolygon] = []
        var texts: [HorizontalText] = []
        var noPopulateMarks: [HorizontalSchematicNoPopulateMark] = []
        var pinPositions: [String: HorizontalPoint] = [:]
        /// By symbol instance, the texts that draw its `$VALUE`.
        var valueTextIDs: [String: [String]] = [:]
        /// By symbol instance, where each of its own texts is drawn.
        var textLayouts: [String: [String: HorizontalSymbolTextLayout]] = [:]
        /// The sheet texts smashed symbols own (`from_smash`): drawn, moved
        /// and edited as the sheet's own texts, and carried with their symbol.
        var smashedTexts: [HorizontalText] = []
        /// By symbol instance, the ids of the sheet texts a smashed one owns.
        var smashedTextIDs: [String: [String]] = [:]

        static let empty = SchematicSymbolArtwork()

        var points: [HorizontalPoint] {
            var result = [HorizontalPoint]()
            appendPoints(to: &result)
            return result
        }

        func appendPoints(to result: inout [HorizontalPoint]) {
            for line in lines {
                result.append(line.from)
                result.append(line.to)
            }
            for pin in pins {
                result.append(pin.from)
                result.append(pin.to)
            }
            for circle in pinCircles {
                result.append(contentsOf: circleBounds(circle))
            }
            for polygon in polygons {
                result.append(contentsOf: polygon.vertices)
            }
            for text in texts {
                result.append(contentsOf: text.renderBoundsPoints)
            }
            for mark in noPopulateMarks {
                result.append(contentsOf: mark.points)
            }
            result.append(contentsOf: pinPositions.values)
        }

        mutating func append(_ other: SchematicSymbolArtwork) {
            lines.append(contentsOf: other.lines)
            pins.append(contentsOf: other.pins)
            pinCircles.append(contentsOf: other.pinCircles)
            polygons.append(contentsOf: other.polygons)
            texts.append(contentsOf: other.texts)
            noPopulateMarks.append(contentsOf: other.noPopulateMarks)
            pinPositions.merge(other.pinPositions) { current, _ in current }
            valueTextIDs.merge(other.valueTextIDs) { current, _ in current }
            textLayouts.merge(other.textLayouts) { current, _ in current }
            // Two symbols naming one text (a smashed symbol copied with its
            // list) draw it once.
            let known = Set(smashedTexts.map { $0.id.lowercased() })
            smashedTexts.append(contentsOf: other.smashedTexts.filter { !known.contains($0.id.lowercased()) })
            smashedTextIDs.merge(other.smashedTextIDs) { current, _ in current }
        }

        /// Tells each placement which of its texts draw `$VALUE`, and which
        /// sheet texts a smashed one owns.
        func attachValueTextIDs(to placements: inout [HorizontalPlacement]) {
            for index in placements.indices {
                placements[index].valueTextIDs = valueTextIDs[placements[index].id] ?? []
                placements[index].symbolTextLayouts = textLayouts[placements[index].id] ?? [:]
                placements[index].smashedTextIDs = smashedTextIDs[placements[index].id] ?? []
            }
        }
    }

    private struct SchematicBusArtwork {
        var labels: [HorizontalBusLabel] = []
        var ripperLines: [HorizontalSegment] = []
        var ripperTexts: [HorizontalText] = []
        var ripperConnectorPositions: [String: HorizontalPoint] = [:]
    }

    private struct SchematicBlockSymbolArtwork {
        var symbols: [HorizontalSchematicBlockSymbol] = []
        var lines: [HorizontalSegment] = []
        var ports: [HorizontalSegment] = []
        var texts: [HorizontalText] = []
        var portPositions: [String: HorizontalPoint] = [:]
        var missingPorts: [String: [String]] = [:]

        var points: [HorizontalPoint] {
            lines.flatMap { [$0.from, $0.to] }
                + ports.flatMap { [$0.from, $0.to] }
                + texts.flatMap(\.renderBoundsPoints)
                + Array(portPositions.values)
        }
    }

    static func load(
        from url: URL,
        blockURL: URL? = nil,
        poolURL: URL? = nil,
        blockSymbols: [String: HorizontalSchematicBlockResource] = [:],
        diagnostics: inout [HorizontalDiagnostic]
    ) throws -> HorizontalSchematic {
        let json = try BoardLoadTimer.measure("schematic: load JSON") {
            try JSONHelper.loadDictionary(from: url)
        }
        let grid = HorizontalGridSettings.load(from: json, fileURL: url, defaultGrid: .schematicDefault)
        let sheetsMap = json.dictionaryMap("sheets")
        var blockInfo = BoardLoadTimer.measure("schematic: parse block info") {
            blockURL.flatMap { try? parseBlockInfo(from: $0, poolURL: poolURL) } ?? SchematicBlockInfo()
        }
        blockInfo.projectMeta.merge(parseTitleBlockValues(from: json.dictionary("title_block_values"))) { _, schematicValue in
            schematicValue
        }
        var sheets = BoardLoadTimer.measure("schematic: parse sheets") {
            parseSheets(
                from: sheetsMap,
                poolURL: poolURL,
                grid: grid,
                blockInfo: blockInfo,
                blockSymbols: blockSymbols,
                diagnostics: &diagnostics
            )
        }
        let placeableObjects = BoardLoadTimer.measure("schematic: placeable objects") {
            schematicPlaceableObjects(componentInfo: blockInfo.components)
        }
        let unplacedObjects = BoardLoadTimer.measure("schematic: unplaced objects") {
            unplacedSchematicObjects(
                placeableObjects: placeableObjects,
                sheets: sheets
            )
        }
        sheets = sheets.map { sheet in
            var sheet = sheet
            sheet.placeableObjects = placeableObjects
            sheet.unplacedObjects = unplacedObjects
            return sheet
        }
        let topSheet = sheets.first

        return HorizontalSchematic(
            url: url,
            uuid: json.string("uuid") ?? "unknown-schematic",
            name: json.string("name") ?? url.deletingPathExtension().lastPathComponent,
            sheetName: topSheet?.name ?? "Sheet",
            grid: grid,
            netClasses: topSheet?.netClasses ?? [],
            sheets: sheets,
            junctions: topSheet?.junctions ?? [:],
            junctionNetIDs: topSheet?.junctionNetIDs ?? [:],
            netDetails: topSheet?.netDetails ?? [:],
            netLines: topSheet?.netLines ?? [],
            drawingLines: topSheet?.drawingLines ?? [],
            drawingArcs: topSheet?.drawingArcs ?? [],
            busLabels: topSheet?.busLabels ?? [],
            busRipperLines: topSheet?.busRipperLines ?? [],
            busRipperTexts: topSheet?.busRipperTexts ?? [],
            blockSymbolLines: topSheet?.blockSymbolLines ?? [],
            blockSymbolPorts: topSheet?.blockSymbolPorts ?? [],
            blockSymbolTexts: topSheet?.blockSymbolTexts ?? [],
            netTies: topSheet?.netTies ?? [],
            symbols: topSheet?.symbols ?? [],
            symbolLines: topSheet?.symbolLines ?? [],
            symbolPins: topSheet?.symbolPins ?? [],
            symbolPinCircles: topSheet?.symbolPinCircles ?? [],
            symbolPolygons: topSheet?.symbolPolygons ?? [],
            symbolTexts: topSheet?.symbolTexts ?? [],
            noPopulateMarks: topSheet?.noPopulateMarks ?? [],
            frameLines: topSheet?.frameLines ?? [],
            framePolygons: topSheet?.framePolygons ?? [],
            frameTexts: topSheet?.frameTexts ?? [],
            texts: topSheet?.texts ?? [],
            netLabels: topSheet?.netLabels ?? [],
            powerSymbols: topSheet?.powerSymbols ?? [],
            powerSymbolLines: topSheet?.powerSymbolLines ?? [],
            powerSymbolCircles: topSheet?.powerSymbolCircles ?? [],
            powerSymbolTexts: topSheet?.powerSymbolTexts ?? [],
            placeableObjects: placeableObjects,
            unplacedObjects: unplacedObjects,
            bounds: topSheet?.bounds ?? .empty,
            availableFrames: poolURL.map(projectPoolFrames(poolURL:)) ?? []
        )
    }

    /// Where a sheet's frame is drawn from first: the project pool's cached
    /// copy, `frames/cache/<uuid>.json`. A frame the project pool keeps
    /// elsewhere is found by `HorizontalProjectPoolIndex`.
    static func frameURL(_ frameID: String, poolURL: URL) -> URL {
        poolURL
            .appendingPathComponent("frames")
            .appendingPathComponent("cache")
            .appendingPathComponent("\(normalizedID(frameID)).json")
    }

    /// The collections every Horizon sheet carries, each empty on a new
    /// page: a save-side patcher given a page without one has nowhere to
    /// write its first edit of that kind.
    static let sheetCollectionKeys = ["junctions", "net_lines", "net_labels", "net_ties", "bus_labels",
                                      "bus_rippers", "power_symbols", "block_symbols", "symbols", "lines",
                                      "arcs", "texts", "pictures", "title_block_values"]

    /// The frames the pools a project draws from hold, for Horizon's frame
    /// chooser, which browses the whole pool rather than its cache: the
    /// pools the project pool includes, then the registered and discovered
    /// base pools. A sheet taking one caches it into the project pool. A
    /// frame several pools hold is listed from the first. This scans pools,
    /// so call it off the main thread.
    static func basePoolFrames(poolURL: URL) -> [HorizontalSheetFrameOption] {
        let projectPool = HorizontalPoolLibrary.canonicalURL(poolURL).path
        var seen = Set<String>()
        var frames = [HorizontalSheetFrameOption]()
        for url in HorizontalPoolLibrary.editorPoolURLs(forPoolRoot: poolURL) where url.path != projectPool {
            let poolName = HorizontalPoolRegistryStore.poolInfo(at: url).name
            for item in HorizontalPoolLibrary.items(inPool: url, poolName: poolName)
            where item.category == .frame && seen.insert(item.uuid).inserted {
                frames.append(HorizontalSheetFrameOption(id: item.uuid, name: item.name, source: item))
            }
        }
        return frames
    }

    /// The frames a sheet of this project can draw: those in the project
    /// pool's `frames/cache/`, under a file the loader finds by their uuid,
    /// and the project's own anywhere else under `frames/`.
    static func projectPoolFrames(poolURL: URL) -> [HorizontalSheetFrameOption] {
        let directory = poolURL.appendingPathComponent("frames").appendingPathComponent("cache")
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []
        var frames = urls.compactMap { url -> HorizontalSheetFrameOption? in
            guard url.pathExtension.lowercased() == "json",
                  let json = try? JSONHelper.loadDictionary(from: url),
                  json.string("type") == "frame",
                  let uuid = json.string("uuid"),
                  url.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(uuid) == .orderedSame else {
                return nil
            }
            return HorizontalSheetFrameOption(id: normalizedID(uuid), name: json.string("name") ?? "")
        }
        let cachedIDs = Set(frames.map(\.id))
        for (uuid, url) in HorizontalProjectPoolIndex.items(.frame, poolURL: poolURL) where !cachedIDs.contains(uuid) {
            guard let json = try? JSONHelper.loadDictionary(from: url), json.string("type") == "frame" else {
                continue
            }
            frames.append(HorizontalSheetFrameOption(id: uuid, name: json.string("name") ?? ""))
        }
        return frames.sorted { ($0.name.localizedLowercase, $0.id) < ($1.name.localizedLowercase, $1.id) }
    }

    static func load(from url: URL) throws -> HorizontalSchematic {
        var diagnostics = [HorizontalDiagnostic]()
        return try load(from: url, diagnostics: &diagnostics)
    }

    static func placingPart(
        _ part: HorizontalPoolPart,
        in sheet: HorizontalSchematicSheet,
        at position: HorizontalPoint,
        poolURL: URL
    ) -> HorizontalSchematicPartPlacementDraft? {
        guard let entityID = part.entityID.map(normalizedID),
              let gate = part.gates.first,
              let symbolID = gate.symbolID.map(normalizedID) else {
            return nil
        }

        var symbolCache = [String: JSONDictionary]()
        var unitCache = [String: JSONDictionary]()
        var unitPinInfoCache = [String: [String: SchematicUnitPinInfo]]()
        var partCache = [String: SchematicPartInfo]()
        var packageCache = [String: JSONDictionary]()
        guard let symbolJSON = loadSymbol(symbolID, poolURL: poolURL, cache: &symbolCache) else {
            return nil
        }

        let componentID = UUID().uuidString.lowercased()
        let tagID = UUID().uuidString.lowercased()
        let symbolInstanceID = UUID().uuidString.lowercased()
        let refdes = "\(part.refdesPrefix)?"
        let details = HorizontalComponentDetails(
            componentID: componentID,
            refdes: refdes,
            value: part.displayValue,
            partID: part.id,
            mpn: part.mpn,
            manufacturer: part.manufacturer,
            packageName: part.packageName,
            description: part.partDescription,
            excludeFromBOM: part.excludeFromBOM,
            excludeFromPnP: part.excludeFromPnP
        )
        let component = SchematicComponentInfo(
            refdes: refdes,
            value: part.displayValue,
            partID: part.id,
            noPopulate: false,
            gateSuffixes: Dictionary(uniqueKeysWithValues: part.gates.map { ($0.id, $0.suffix) }),
            gateSymbolIDs: Dictionary(uniqueKeysWithValues: part.gates.compactMap { gate in
                gate.symbolID.map { (normalizedID(gate.id), normalizedID($0)) }
            }),
            altPins: [:],
            connections: [:],
            details: details
        )
        let transform = HorizontalPlacementTransform(shift: position, angle: 0, mirrored: false)
        let symbolItem: JSONDictionary = [
            "component": componentID,
            "gate": gate.id,
            "symbol": symbolID,
            "placement": [
                "shift": [position.x, position.y],
                "angle": 0,
                "mirror": false
            ],
            "pin_display_mode": HorizontalSymbolPinDisplayMode.selectedOnly.rawValue
        ]
        let artwork = parseSingleSymbolArtwork(
            symbolInstanceID: symbolInstanceID,
            symbolItem: symbolItem,
            symbolResource: schematicSymbolResource(from: symbolJSON),
            symbolTransform: transform,
            sheetTextsByID: [:],
            component: component,
            poolURL: poolURL,
            unitCache: &unitCache,
            unitPinInfoCache: &unitPinInfoCache,
            partCache: &partCache,
            packageCache: &packageCache
        )

        var placements = parsePlacements(
            from: [symbolInstanceID: symbolItem],
            componentInfo: [componentID: component]
        )
        attachSymbolPinNames(
            to: &placements,
            from: [symbolInstanceID: symbolItem],
            poolURL: poolURL,
            componentInfo: [componentID: component],
            symbolCache: &symbolCache,
            unitCache: &unitCache,
            unitPinInfoCache: &unitPinInfoCache
        )
        artwork.attachValueTextIDs(to: &placements)
        guard let placement = placements.first else {
            return nil
        }

        var draft = sheet
        draft.symbols.append(placement)
        draft.symbolLines.append(contentsOf: artwork.lines)
        draft.symbolPins.append(contentsOf: artwork.pins)
        draft.symbolPinCircles.append(contentsOf: artwork.pinCircles)
        draft.symbolPolygons.append(contentsOf: artwork.polygons)
        draft.symbolTexts.append(contentsOf: artwork.texts)
        draft.noPopulateMarks.append(contentsOf: artwork.noPopulateMarks)
        draft.addedComponents.removeAll { normalizedID($0.id) == componentID }
        draft.addedComponents.append(
            HorizontalSchematicComponentRecord(
                id: componentID,
                entityID: entityID,
                partID: part.id,
                refdes: refdes,
                tagID: tagID
            )
        )
        draft.componentInfo[componentID] = component
        // The part's other gates are there to place from the unplaced
        // column at once, as a reload would list them.
        let known = Set(draft.placeableObjects.map { normalizedID($0.id) })
        draft.placeableObjects.append(contentsOf: schematicPlaceableObjects(componentInfo: [componentID: component])
            .filter { !known.contains(normalizedID($0.id)) })
        draft.placeableObjects.sort { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        draft.bounds = HorizontalRect(points: draftBoundsPoints(draft)).padded()
        return HorizontalSchematicPartPlacementDraft(
            sheet: draft,
            symbolInstanceID: symbolInstanceID,
            componentID: componentID
        )
    }

    static func placingUnplacedSymbol(
        _ object: HorizontalUnplacedObject,
        in sheet: HorizontalSchematicSheet,
        at position: HorizontalPoint,
        poolURL: URL
    ) -> HorizontalSchematicPartPlacementDraft? {
        guard let componentID = object.componentID.map(normalizedID),
              let gateID = object.gateID.map(normalizedID),
              let symbolID = object.symbolID.map(normalizedID),
              let component = sheet.componentInfo[componentID] else {
            return nil
        }

        var symbolCache = [String: JSONDictionary]()
        var unitCache = [String: JSONDictionary]()
        var unitPinInfoCache = [String: [String: SchematicUnitPinInfo]]()
        var partCache = [String: SchematicPartInfo]()
        var packageCache = [String: JSONDictionary]()
        guard let symbolJSON = loadSymbol(symbolID, poolURL: poolURL, cache: &symbolCache) else {
            return nil
        }

        let symbolInstanceID = UUID().uuidString.lowercased()
        let transform = HorizontalPlacementTransform(shift: position, angle: 0, mirrored: false)
        let symbolItem: JSONDictionary = [
            "component": componentID,
            "gate": gateID,
            "symbol": symbolID,
            "placement": [
                "shift": [position.x, position.y],
                "angle": 0,
                "mirror": false
            ],
            "pin_display_mode": HorizontalSymbolPinDisplayMode.selectedOnly.rawValue
        ]
        let componentInfo = [componentID: component]
        let artwork = parseSingleSymbolArtwork(
            symbolInstanceID: symbolInstanceID,
            symbolItem: symbolItem,
            symbolResource: schematicSymbolResource(from: symbolJSON),
            symbolTransform: transform,
            sheetTextsByID: [:],
            component: component,
            poolURL: poolURL,
            unitCache: &unitCache,
            unitPinInfoCache: &unitPinInfoCache,
            partCache: &partCache,
            packageCache: &packageCache
        )

        var placements = parsePlacements(
            from: [symbolInstanceID: symbolItem],
            componentInfo: componentInfo
        )
        attachSymbolPinNames(
            to: &placements,
            from: [symbolInstanceID: symbolItem],
            poolURL: poolURL,
            componentInfo: componentInfo,
            symbolCache: &symbolCache,
            unitCache: &unitCache,
            unitPinInfoCache: &unitPinInfoCache
        )
        artwork.attachValueTextIDs(to: &placements)
        guard let placement = placements.first else {
            return nil
        }

        var draft = sheet
        draft.symbols.append(placement)
        draft.symbolLines.append(contentsOf: artwork.lines)
        draft.symbolPins.append(contentsOf: artwork.pins)
        draft.symbolPinCircles.append(contentsOf: artwork.pinCircles)
        draft.symbolPolygons.append(contentsOf: artwork.polygons)
        draft.symbolTexts.append(contentsOf: artwork.texts)
        draft.noPopulateMarks.append(contentsOf: artwork.noPopulateMarks)
        draft.bounds = HorizontalRect(points: draftBoundsPoints(draft)).padded()
        return HorizontalSchematicPartPlacementDraft(
            sheet: draft,
            symbolInstanceID: symbolInstanceID,
            componentID: componentID
        )
    }

    private static func draftBoundsPoints(_ sheet: HorizontalSchematicSheet) -> [HorizontalPoint] {
        [
            HorizontalPoint(x: sheet.bounds.minX, y: sheet.bounds.minY),
            HorizontalPoint(x: sheet.bounds.maxX, y: sheet.bounds.maxY)
        ]
            + Array(sheet.junctions.values)
            + sheet.netLines.flatMap { [$0.from, $0.to] }
            + sheet.drawingLines.flatMap { [$0.from, $0.to] }
            + sheet.drawingArcs.flatMap { [$0.from, $0.to, $0.center] }
            + sheet.symbols.map(\.position)
            + sheet.symbolLines.flatMap { [$0.from, $0.to] }
            + sheet.symbolPins.flatMap { [$0.from, $0.to] }
            + sheet.symbolPinCircles.map(\.center)
            + sheet.symbolPolygons.flatMap(\.vertices)
            + sheet.symbolTexts.flatMap(\.renderBoundsPoints)
            + sheet.frameLines.flatMap { [$0.from, $0.to] }
            + sheet.framePolygons.flatMap(\.vertices)
            + sheet.frameTexts.flatMap(\.renderBoundsPoints)
            + sheet.texts.flatMap(\.renderBoundsPoints)
            + sheet.netLabels.map(\.position)
            + sheet.powerSymbolLines.flatMap { [$0.from, $0.to] }
            + sheet.powerSymbolCircles.map(\.center)
            + sheet.powerSymbolTexts.flatMap(\.renderBoundsPoints)
    }

    private static func parseSheets(
        from sheets: [String: JSONDictionary],
        poolURL: URL?,
        grid: HorizontalGridSettings,
        blockInfo: SchematicBlockInfo,
        blockSymbols: [String: HorizontalSchematicBlockResource],
        diagnostics: inout [HorizontalDiagnostic]
    ) -> [HorizontalSchematicSheet] {
        var symbolCache = [String: JSONDictionary]()
        var unitCache = [String: JSONDictionary]()
        var unitPinInfoCache = [String: [String: SchematicUnitPinInfo]]()
        var partCache = [String: SchematicPartInfo]()
        var packageCache = [String: JSONDictionary]()
        var frameCache = [String: JSONDictionary]()
        var symbolResourceCache = [String: SchematicSymbolResource]()
        var missingSymbolIDs = Set<String>()
        let sheetTotal = sheets.count
        let netLabelSheetRefs = netLabelSheetReferences(from: sheets)

        let parsedSheets = sheets.inKeyOrder.compactMap { id, sheet in
            let junctions = BoardLoadTimer.measure("schematic sheets: junctions") {
                parseJunctions(from: sheet)
            }
            let connectivity = BoardLoadTimer.measure("schematic sheets: connectivity") {
                HorizontalSchematicNetConnectivity(sheet: sheet, block: blockInfo.connectivityJSON, requiresKnownNet: false)
            }
            let junctionNetIDs = BoardLoadTimer.measure("schematic sheets: junction nets") {
                parseJunctionNetIDs(from: sheet, connectivity: connectivity)
            }
            let symbolMap = sheet.dictionaryMap("symbols")
            let sheetTexts = sheet.dictionaryMap("texts")
            let sheetVariables = textVariables(sheet: sheet, projectMeta: blockInfo.projectMeta)
            var symbols = BoardLoadTimer.measure("schematic sheets: placements") {
                parsePlacements(from: symbolMap, componentInfo: blockInfo.components)
            }
            let artwork = BoardLoadTimer.measure("schematic sheets: symbol artwork") {
                parseSymbolArtwork(
                    from: symbolMap,
                    sheetTexts: sheetTexts,
                    sheetVariables: sheetVariables,
                    poolURL: poolURL,
                    componentInfo: blockInfo.components,
                    symbolCache: &symbolCache,
                    unitCache: &unitCache,
                    unitPinInfoCache: &unitPinInfoCache,
                    partCache: &partCache,
                    packageCache: &packageCache,
                    symbolResourceCache: &symbolResourceCache,
                    missingSymbolIDs: &missingSymbolIDs
                )
            }
            BoardLoadTimer.measure("schematic sheets: pin names") {
                attachSymbolPinNames(
                    to: &symbols,
                    from: symbolMap,
                    poolURL: poolURL,
                    componentInfo: blockInfo.components,
                    symbolCache: &symbolCache,
                    unitCache: &unitCache,
                    unitPinInfoCache: &unitPinInfoCache
                )
            }
            artwork.attachValueTextIDs(to: &symbols)
            let sheetIndex = sheet.int("index") ?? Int.max
            let sheetFrameID = sheet.string("frame").map(normalizedID)
            let frameArtwork = BoardLoadTimer.measure("schematic sheets: frame artwork") {
                parseFrameArtwork(
                    from: sheet.string("frame"),
                    sheet: sheet,
                    sheetName: sheet.string("name") ?? "Sheet",
                    sheetIndex: sheetIndex,
                    sheetTotal: sheetTotal,
                    poolURL: poolURL,
                    blockInfo: blockInfo,
                    frameCache: &frameCache
                )
            }
            let symbolsByID = Dictionary(uniqueKeysWithValues: symbols.map { ($0.id, $0.position) })
            let drawingLines = BoardLoadTimer.measure("schematic sheets: drawing lines") {
                parseSymbolLines(
                    from: sheet.dictionaryMap("lines"),
                    symbolInstanceID: "sheet",
                    junctions: junctions
                )
            }
            let drawingArcs = BoardLoadTimer.measure("schematic sheets: drawing arcs") {
                parseDrawingArcs(
                    from: sheet.dictionaryMap("arcs"),
                    junctions: junctions
                )
            }
            let busArtwork = BoardLoadTimer.measure("schematic sheets: bus artwork") {
                parseBusArtwork(
                    from: sheet,
                    junctions: junctions,
                    buses: blockInfo.buses
                )
            }
            let blockSymbolArtwork = BoardLoadTimer.measure("schematic sheets: block symbols") {
                parseBlockSymbolArtwork(
                    from: sheet.dictionaryMap("block_symbols"),
                    blockInfo: blockInfo,
                    blockSymbols: blockSymbols
                )
            }
            let texts = BoardLoadTimer.measure("schematic sheets: texts") {
                parseTexts(from: sheetTexts, excluding: symbolTextIDs(from: symbolMap), variables: sheetVariables)
                    + artwork.smashedTexts
            }
            let netLabels = BoardLoadTimer.measure("schematic sheets: net labels") {
                parseNetLabels(
                    from: sheet.dictionaryMap("net_labels"),
                    sheetID: id,
                    junctions: junctions,
                    nets: blockInfo.nets,
                    sheetRefs: netLabelSheetRefs
                )
            }
            let powerSymbols = BoardLoadTimer.measure("schematic sheets: power symbols") {
                parsePowerSymbols(
                    from: sheet.dictionaryMap("power_symbols"),
                    junctions: junctions,
                    nets: blockInfo.nets
                )
            }
            let netLines = BoardLoadTimer.measure("schematic sheets: net lines") {
                parseNetLines(
                    from: sheet.dictionaryMap("net_lines"),
                    junctions: junctions,
                    symbolPositions: symbolsByID,
                    symbolPinPositions: artwork.pinPositions,
                    busRipperPositions: busArtwork.ripperConnectorPositions,
                    blockPortPositions: blockSymbolArtwork.portPositions,
                    connectivity: connectivity
                )
            }
            let netTies = BoardLoadTimer.measure("schematic sheets: net ties") {
                parseNetTies(
                    from: sheet.dictionaryMap("net_ties"),
                    junctions: junctions,
                    netTies: blockInfo.netTies
                )
            }
            let points = BoardLoadTimer.measure("schematic sheets: bounds points") {
                var points = [HorizontalPoint]()
                points.reserveCapacity(
                    junctions.count + symbols.count
                    + drawingLines.count * 2
                    + drawingArcs.count * 18
                    + texts.count * 4
                    + netLabels.count * 4
                    + busArtwork.labels.count * 4
                    + busArtwork.ripperLines.count * 2
                    + busArtwork.ripperTexts.count * 4
                    + netTies.count * 2
                    + powerSymbols.lines.count * 2
                    + powerSymbols.texts.count * 4
                    + powerSymbols.circles.count * 4
                    + artwork.lines.count * 2
                    + artwork.pins.count * 2
                    + artwork.texts.count * 4
                )
                points.append(contentsOf: junctions.values)
                points.append(contentsOf: symbols.map(\.position))
                for line in drawingLines {
                    points.append(line.from)
                    points.append(line.to)
                }
                for arc in drawingArcs {
                    points.append(contentsOf: arc.polyline(precision: 16))
                }
                for text in texts {
                    points.append(contentsOf: text.renderBoundsPoints)
                }
                for label in netLabels {
                    points.append(contentsOf: netLabelBoundsPoints(for: label))
                }
                for label in busArtwork.labels {
                    points.append(contentsOf: busLabelBoundsPoints(for: label))
                }
                for line in busArtwork.ripperLines {
                    points.append(line.from)
                    points.append(line.to)
                }
                for text in busArtwork.ripperTexts {
                    points.append(contentsOf: text.renderBoundsPoints)
                }
                points.append(contentsOf: blockSymbolArtwork.points)
                for netTie in netTies {
                    points.append(contentsOf: netTie.points)
                }
                for line in powerSymbols.lines {
                    points.append(line.from)
                    points.append(line.to)
                }
                for text in powerSymbols.texts {
                    points.append(contentsOf: text.renderBoundsPoints)
                }
                for circle in powerSymbols.circles {
                    points.append(contentsOf: circleBounds(circle))
                }
                frameArtwork.appendPoints(to: &points)
                artwork.appendPoints(to: &points)
                return points
            }

            return HorizontalSchematicSheet(
                id: id,
                name: sheet.string("name") ?? "Sheet",
                index: sheetIndex,
                grid: grid,
                netClasses: blockInfo.netClasses,
                junctions: junctions,
                junctionNetIDs: junctionNetIDs,
                netDetails: blockInfo.netDetails,
                netLines: netLines,
                drawingLines: drawingLines,
                drawingArcs: drawingArcs,
                busLabels: busArtwork.labels,
                busRipperLines: busArtwork.ripperLines,
                busRipperTexts: busArtwork.ripperTexts,
                blockSymbolLines: blockSymbolArtwork.lines,
                blockSymbolPorts: blockSymbolArtwork.ports,
                blockSymbolTexts: blockSymbolArtwork.texts,
                blockSymbols: blockSymbolArtwork.symbols,
                netTies: netTies,
                busDetails: blockInfo.busDetails,
                netTieDetails: blockInfo.netTieDetails,
                symbols: symbols,
                symbolLines: artwork.lines,
                symbolPins: artwork.pins,
                symbolPinCircles: artwork.pinCircles,
                symbolPolygons: artwork.polygons,
                symbolTexts: artwork.texts,
                noPopulateMarks: artwork.noPopulateMarks,
                frameLines: frameArtwork.lines,
                framePolygons: frameArtwork.polygons,
                frameTexts: frameArtwork.texts,
                frameID: sheetFrameID,
                frameName: sheetFrameID.flatMap { frameCache[$0]?.string("name") },
                frameNumberTemplates: frameArtwork.numberTemplates,
                texts: texts,
                textVariables: sheetVariables,
                netLabels: netLabels,
                powerSymbols: powerSymbols.symbols,
                powerSymbolLines: powerSymbols.lines,
                powerSymbolCircles: powerSymbols.circles,
                powerSymbolTexts: powerSymbols.texts,
                placeableObjects: [],
                unplacedObjects: [],
                addedComponents: [],
                componentInfo: blockInfo.components,
                warningContext: HorizontalSchematicWarningContext(
                    junctionBusIDs: sheet.dictionaryMap("junctions").compactMapValues { $0.string("bus").map(normalizedID) },
                    busRippers: sheet.dictionaryMap("bus_rippers").compactMapValues { item in
                        guard let junctionID = item.string("junction"), let busID = item.string("bus") else { return nil }
                        return .init(junctionID: normalizedID(junctionID), busID: normalizedID(busID))
                    },
                    missingPorts: blockSymbolArtwork.missingPorts
                ),
                bounds: HorizontalRect(points: points).padded().orEmptyContentCanvasRegion()
            )
        }
        .sorted { lhs, rhs in
            if lhs.index != rhs.index {
                return lhs.index < rhs.index
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        if !missingSymbolIDs.isEmpty {
            diagnostics.append(
                HorizontalDiagnostic(message: "Could not resolve \(missingSymbolIDs.count) schematic symbol files from the project pool.")
            )
        }

        return parsedSheets
    }

    private static func parseJunctions(from json: JSONDictionary) -> [String: HorizontalPoint] {
        json.dictionaryMap("junctions").reduce(into: [String: HorizontalPoint]()) { result, item in
            if let point = item.value.point("position") {
                result[item.key] = point
            }
        }
    }

    /// Horizon writes only a junction's position, so its net comes from the
    /// wiring, as a wire's does, and one the file caches on it, as Horizontal
    /// once wrote, is no more than a stale guess.
    private static func parseJunctionNetIDs(
        from json: JSONDictionary,
        connectivity: HorizontalSchematicNetConnectivity
    ) -> [String: String] {
        json.dictionaryMap("junctions").reduce(into: [String: String]()) { result, item in
            if let netID = connectivity.net(at: ["junc": item.key]).map(normalizedID) {
                result[item.key] = netID
            }
        }
    }

    private static func parsePlacements(
        from map: [String: JSONDictionary],
        componentInfo: [String: SchematicComponentInfo]
    ) -> [HorizontalPlacement] {
        map.inKeyOrder.compactMap { id, item in
            guard let placement = item.dictionary("placement"),
                  let position = placement.point("shift") else {
                return nil
            }

            let componentID = item.string("component").map(normalizedID)
            let details = componentID.flatMap { componentInfo[$0]?.details }
            return HorizontalPlacement(
                id: id,
                position: position,
                angle: placement.int("angle") ?? 0,
                mirrored: placement.bool("mirror") ?? false,
                label: details?.displayLabel ?? item.string("component") ?? String(id.prefix(8)),
                componentID: componentID,
                componentDetails: details,
                customValue: item.string("custom_value"),
                gateID: item.string("gate").map(normalizedID),
                symbolID: item.string("symbol").map(normalizedID),
                pinDisplayMode: item.string("pin_display_mode") ?? HorizontalSymbolPinDisplayMode.selectedOnly.rawValue,
                smashed: item.bool("smashed") ?? false
            )
        }
    }

    private static func attachSymbolPinNames(
        to placements: inout [HorizontalPlacement],
        from map: [String: JSONDictionary],
        poolURL: URL?,
        componentInfo: [String: SchematicComponentInfo],
        symbolCache: inout [String: JSONDictionary],
        unitCache: inout [String: JSONDictionary],
        unitPinInfoCache: inout [String: [String: SchematicUnitPinInfo]]
    ) {
        guard let poolURL else {
            return
        }

        let symbolItemsByID = map.reduce(into: [String: JSONDictionary]()) { result, item in
            result[normalizedID(item.key)] = item.value
        }

        for index in placements.indices {
            guard let symbolItem = symbolItemsByID[normalizedID(placements[index].id)],
                  let symbolID = symbolItem.string("symbol").map(normalizedID),
                  let gateID = symbolItem.string("gate").map(normalizedID),
                  let symbolJSON = loadSymbol(symbolID, poolURL: poolURL, cache: &symbolCache),
                  let unitID = symbolJSON.string("unit") else {
                continue
            }
            let unitPins = loadUnitPinInfos(
                unitID,
                poolURL: poolURL,
                unitCache: &unitCache,
                unitPinInfoCache: &unitPinInfoCache
            )

            let component = placements[index].componentID
                .map(normalizedID)
                .flatMap { componentInfo[$0] }
            let symbolPins = symbolJSON.dictionaryMap("pins")
            let editorPins = symbolPins.compactMap { id, _ -> HorizontalSymbolPinName? in
                let pinID = normalizedID(id)
                guard let unitPin = unitPins[pinID] else {
                    return nil
                }
                let gatePinPath = normalizedUUIDPath("\(gateID)/\(pinID)")
                let altInfo = component?.altPins[gatePinPath]
                let state = altInfo.map {
                    HorizontalSymbolPinNameState(
                        pinNames: $0.pinNames,
                        usePrimaryName: $0.usePrimaryName,
                        useCustomName: $0.useCustomName,
                        customName: $0.customName,
                        customDirection: $0.customDirection
                    )
                } ?? HorizontalSymbolPinNameState()
                return HorizontalSymbolPinName(
                    id: pinID,
                    gateID: gateID,
                    gatePinPath: gatePinPath,
                    primaryName: unitPin.primaryName,
                    primaryDirection: unitPin.primaryDirection,
                    alternateNames: unitPin.alternateNameOptions,
                    state: state
                )
            }
            .sorted {
                $0.primaryName.localizedStandardCompare($1.primaryName) == .orderedAscending
            }
            placements[index].gateID = gateID
            placements[index].pinDisplayMode = symbolItem.string("pin_display_mode") ?? HorizontalSymbolPinDisplayMode.selectedOnly.rawValue
            placements[index].displayAllPads = symbolItem.bool("display_all_pads") ?? true
            placements[index].symbolPinNames = editorPins
        }
    }

    private static func parseSymbolArtwork(
        from map: [String: JSONDictionary],
        sheetTexts: [String: JSONDictionary],
        sheetVariables: HorizontalTextVariables,
        poolURL: URL?,
        componentInfo: [String: SchematicComponentInfo],
        symbolCache: inout [String: JSONDictionary],
        unitCache: inout [String: JSONDictionary],
        unitPinInfoCache: inout [String: [String: SchematicUnitPinInfo]],
        partCache: inout [String: SchematicPartInfo],
        packageCache: inout [String: JSONDictionary],
        symbolResourceCache: inout [String: SchematicSymbolResource],
        missingSymbolIDs: inout Set<String>
    ) -> SchematicSymbolArtwork {
        guard let poolURL else {
            return .empty
        }

        var result = SchematicSymbolArtwork.empty
        let sheetTextsByID = sheetTexts.reduce(into: [String: JSONDictionary]()) { result, item in
            result[normalizedID(item.key)] = item.value
        }

        for (symbolInstanceID, item) in map.inKeyOrder {
            guard let symbolID = item.string("symbol").map(normalizedID),
                  let symbolTransform = HorizontalPlacementTransform(json: item.dictionary("placement")) else {
                continue
            }

            guard let symbolJSON = loadSymbol(symbolID, poolURL: poolURL, cache: &symbolCache) else {
                missingSymbolIDs.insert(symbolID)
                continue
            }
            let symbolResource = cachedSymbolResource(
                symbolID,
                symbolJSON: symbolJSON,
                cache: &symbolResourceCache
            )

            let component = item.string("component").map(normalizedID).flatMap { componentInfo[$0] }
            result.append(
                parseSingleSymbolArtwork(
                    symbolInstanceID: symbolInstanceID,
                    symbolItem: item,
                    symbolResource: symbolResource,
                    symbolTransform: symbolTransform,
                    sheetTextsByID: sheetTextsByID,
                    sheetVariables: sheetVariables,
                    component: component,
                    poolURL: poolURL,
                    unitCache: &unitCache,
                    unitPinInfoCache: &unitPinInfoCache,
                    partCache: &partCache,
                    packageCache: &packageCache
                )
            )
        }

        return result
    }

    private static func parseSingleSymbolArtwork(
        symbolInstanceID: String,
        symbolItem: JSONDictionary,
        symbolResource: SchematicSymbolResource,
        symbolTransform: HorizontalPlacementTransform,
        sheetTextsByID: [String: JSONDictionary],
        sheetVariables: HorizontalTextVariables = HorizontalTextVariables(),
        component: SchematicComponentInfo?,
        poolURL: URL,
        unitCache: inout [String: JSONDictionary],
        unitPinInfoCache: inout [String: [String: SchematicUnitPinInfo]],
        partCache: inout [String: SchematicPartInfo],
        packageCache: inout [String: JSONDictionary]
    ) -> SchematicSymbolArtwork {
        let junctions = symbolResource.junctions
        let transformedJunctions = junctions.mapValues(symbolTransform.schematicGeometry.applying)
        let pinArtwork = parseSymbolPins(
            from: symbolResource.pins,
            symbolInstanceID: symbolInstanceID,
            symbolItem: symbolItem,
            unitID: symbolResource.unitID,
            symbolTransform: symbolTransform,
            component: component,
            poolURL: poolURL,
            unitCache: &unitCache,
            unitPinInfoCache: &unitPinInfoCache,
            partCache: &partCache,
            packageCache: &packageCache
        )

        // The texts that draw $VALUE, which a custom value redraws: the
        // symbol's own, or the sheet texts a smashed symbol owns.
        let valueTextIDs = symbolItem.bool("smashed") == true
            ? symbolTextIDs(from: symbolItem).filter { sheetTextsByID[normalizedID($0)]?.string("text") == "$VALUE" }
            : symbolResource.texts.filter { $0.value.string("text") == "$VALUE" }.keys.sorted().map { "\(symbolInstanceID)/text/\($0)" }
        // A smashed symbol draws none of its own texts: the sheet texts it
        // owns draw them, as the sheet's.
        let smashedTexts = symbolItem.bool("smashed") == true
            ? parseSmashedSymbolTexts(
                from: symbolItem,
                sheetTextsByID: sheetTextsByID,
                variables: sheetVariables.merging(symbolTextVariables(
                    component: component,
                    customValue: symbolItem.string("custom_value")
                ))
            )
            : []
        let textLayouts = symbolTextLayouts(
            from: symbolResource.texts,
            textPlacements: symbolResource.textPlacements,
            symbolVersion: symbolResource.version,
            symbolInstanceID: symbolInstanceID
        )
        let symbolTexts = symbolItem.bool("smashed") == true
            ? []
            : parseSymbolTexts(
                from: symbolResource.texts,
                layouts: textLayouts,
                symbolInstanceID: symbolInstanceID,
                symbolTransform: symbolTransform,
                customValue: symbolItem.string("custom_value"),
                component: component
            )

        return SchematicSymbolArtwork(
            lines: parseSymbolLines(
                from: symbolResource.lines,
                symbolInstanceID: symbolInstanceID,
                junctions: transformedJunctions
            ) + parseSymbolArcs(
                from: symbolResource.arcs,
                symbolInstanceID: symbolInstanceID,
                junctions: junctions,
                symbolTransform: symbolTransform
            ),
            pins: pinArtwork.pins,
            pinCircles: pinArtwork.circles,
            polygons: parseSymbolPolygons(
                from: symbolResource.polygons,
                symbolInstanceID: symbolInstanceID,
                symbolTransform: symbolTransform
            ),
            texts: pinArtwork.texts + symbolTexts,
            noPopulateMarks: component?.noPopulate == true
                ? noPopulateMarks(
                    symbolInstanceID: symbolInstanceID,
                    symbolResource: symbolResource,
                    symbolTransform: symbolTransform
                )
                : [],
            pinPositions: pinArtwork.pinPositions,
            valueTextIDs: [symbolInstanceID: valueTextIDs],
            textLayouts: [symbolInstanceID: textLayouts],
            smashedTexts: smashedTexts,
            // Every one the sheet has, drawn or not, so a save keeps it.
            smashedTextIDs: symbolItem.bool("smashed") == true
                ? [symbolInstanceID: symbolTextIDs(from: symbolItem).filter { sheetTextsByID[normalizedID($0)] != nil }]
                : [:]
        )
    }

    private static func cachedSymbolResource(
        _ symbolID: String,
        symbolJSON: JSONDictionary,
        cache: inout [String: SchematicSymbolResource]
    ) -> SchematicSymbolResource {
        let symbolID = normalizedID(symbolID)
        if let cached = cache[symbolID] {
            return cached
        }

        let resource = schematicSymbolResource(from: symbolJSON)
        cache[symbolID] = resource
        return resource
    }

    private static func schematicSymbolResource(from symbolJSON: JSONDictionary) -> SchematicSymbolResource {
        SchematicSymbolResource(
            unitID: symbolJSON.string("unit"),
            version: symbolJSON.int("version") ?? 0,
            junctions: parseJunctions(from: symbolJSON),
            pins: symbolJSON.dictionaryMap("pins"),
            lines: symbolJSON.dictionaryMap("lines"),
            arcs: symbolJSON.dictionaryMap("arcs"),
            polygons: symbolJSON.dictionaryMap("polygons"),
            texts: symbolJSON.dictionaryMap("texts"),
            textPlacements: symbolJSON.dictionaryMap("text_placements")
        )
    }

    private static func noPopulateMarks(
        symbolInstanceID: String,
        symbolResource: SchematicSymbolResource,
        symbolTransform: HorizontalPlacementTransform
    ) -> [HorizontalSchematicNoPopulateMark] {
        guard let bounds = symbolNoPopulateBounds(from: symbolResource), !bounds.isEmpty else {
            return []
        }
        return [HorizontalSchematicNoPopulateMark(symbolID: symbolInstanceID, bounds: bounds, transform: symbolTransform.schematicGeometry)]
    }

    private static func symbolNoPopulateBounds(from symbolResource: SchematicSymbolResource) -> HorizontalRect? {
        let junctions = symbolResource.junctions
        var points = Array(junctions.values)

        for item in symbolResource.arcs.values {
            guard let fromID = item.string("from"),
                  let toID = item.string("to"),
                  let centerID = item.string("center"),
                  let from = junctions[fromID],
                  let to = junctions[toID],
                  let center = junctions[centerID] else {
                continue
            }
            points.append(contentsOf: arcPolyline(from: from, to: to, centerHint: center))
        }

        for item in symbolResource.pins.values {
            if let position = item.point("position") {
                points.append(position)
            }
        }

        if points.isEmpty {
            for item in symbolResource.polygons.values {
                points.append(contentsOf: parsePolygonVertices(from: item.dictionaryArray("vertices")))
            }
            for item in symbolResource.texts.values {
                if let placement = HorizontalPlacementTransform(json: item.dictionary("placement")) {
                    points.append(placement.shift)
                }
            }
        }

        guard !points.isEmpty else {
            return nil
        }
        return HorizontalRect(points: points)
    }

    private static func parseFrameArtwork(
        from frameID: String?,
        sheet: JSONDictionary,
        sheetName: String,
        sheetIndex: Int,
        sheetTotal: Int,
        poolURL: URL?,
        blockInfo: SchematicBlockInfo,
        frameCache: inout [String: JSONDictionary]
    ) -> SchematicFrameArtwork {
        guard let poolURL,
              let frameID = frameID.map(normalizedID),
              let frameJSON = loadFrame(frameID, poolURL: poolURL, cache: &frameCache) else {
            return .empty
        }

        let substitutions = frameSubstitutions(
            sheet: sheet,
            sheetName: sheetName,
            sheetIndex: sheetIndex,
            sheetTotal: sheetTotal,
            projectMeta: blockInfo.projectMeta
        )
        return frameArtwork(from: frameJSON, substitutions: substitutions)
    }

    /// A frame's drawing from its pool JSON: its lines, arcs and polygons plus
    /// the page border its width/height imply, and its texts with the given
    /// title-block substitutions applied.
    private static func frameArtwork(
        from frameJSON: JSONDictionary,
        substitutions: [String: String]
    ) -> SchematicFrameArtwork {
        let junctions = parseJunctions(from: frameJSON)
        var lines = parseSymbolLines(from: frameJSON.dictionaryMap("lines"), symbolInstanceID: "frame", junctions: junctions)
        lines.append(contentsOf: parseSymbolArcs(
            from: frameJSON.dictionaryMap("arcs"),
            symbolInstanceID: "frame",
            junctions: junctions,
            symbolTransform: .identity
        ))

        if let width = frameJSON.double("width"),
           let height = frameJSON.double("height") {
            lines.append(contentsOf: [
                HorizontalSegment(id: "frame/border/bottom", from: .zero, to: HorizontalPoint(x: width, y: 0), width: 0, layer: 0),
                HorizontalSegment(id: "frame/border/right", from: HorizontalPoint(x: width, y: 0), to: HorizontalPoint(x: width, y: height), width: 0, layer: 0),
                HorizontalSegment(id: "frame/border/top", from: HorizontalPoint(x: width, y: height), to: HorizontalPoint(x: 0, y: height), width: 0, layer: 0),
                HorizontalSegment(id: "frame/border/left", from: HorizontalPoint(x: 0, y: height), to: .zero, width: 0, layer: 0),
            ])
        }

        return SchematicFrameArtwork(
            lines: lines,
            polygons: parseSymbolPolygons(
                from: frameJSON.dictionaryMap("polygons"),
                symbolInstanceID: "frame",
                symbolTransform: .identity
            ),
            texts: parseFrameTexts(
                from: frameJSON.dictionaryMap("texts"),
                substitutions: substitutions
            ),
            numberTemplates: frameNumberTemplates(from: frameJSON.dictionaryMap("texts"), substitutions: substitutions)
        )
    }

    static let sheetNumberKeys = ["sheet_idx", "sheet_total"]

    private static func frameNumberTemplates(from map: [String: JSONDictionary], substitutions: [String: String]) -> [String: String] {
        var others = substitutions
        for key in sheetNumberKeys { others.removeValue(forKey: key) }
        return map.reduce(into: [String: String]()) { result, item in
            guard let raw = item.value.string("text"), sheetNumberKeys.contains(where: { raw.contains($0) }) else { return }
            result["frame/text/\(item.key)"] = substituteFrameText(raw, substitutions: others)
        }
    }

    /// A frame text template with its sheet number filled in.
    static func numberedFrameText(_ template: String, index: Int, total: Int) -> String {
        substituteFrameText(template, substitutions: ["sheet_idx": "\(index)", "sheet_total": "\(total)"])
    }

    private static func parseSymbolLines(
        from map: [String: JSONDictionary],
        symbolInstanceID: String,
        junctions: [String: HorizontalPoint]
    ) -> [HorizontalSegment] {
        map.inKeyOrder.compactMap { id, item in
            guard let fromID = item.string("from"),
                  let toID = item.string("to"),
                  let from = junctions[fromID],
                  let to = junctions[toID] else {
                return nil
            }

            return HorizontalSegment(
                id: "\(symbolInstanceID)/line/\(id)",
                from: from,
                to: to,
                width: item.double("width") ?? 0,
                layer: item.int("layer")
            )
        }
    }

    private static func parseSymbolArcs(
        from map: [String: JSONDictionary],
        symbolInstanceID: String,
        junctions: [String: HorizontalPoint],
        symbolTransform: HorizontalPlacementTransform
    ) -> [HorizontalSegment] {
        map.inKeyOrder.flatMap { id, item -> [HorizontalSegment] in
            guard let fromID = item.string("from"),
                  let toID = item.string("to"),
                  let centerID = item.string("center"),
                  let from = junctions[fromID],
                  let to = junctions[toID],
                  let center = junctions[centerID] else {
                return []
            }

            let points = arcPolyline(from: from, to: to, centerHint: center)
                .map(symbolTransform.schematicGeometry.applying)
            return zip(points, points.dropFirst()).enumerated().map { index, pair in
                HorizontalSegment(
                    id: "\(symbolInstanceID)/arc/\(id)/\(index)",
                    from: pair.0,
                    to: pair.1,
                    width: item.double("width") ?? 0,
                    layer: item.int("layer")
                )
            }
        }
    }

    private static func parseDrawingArcs(
        from map: [String: JSONDictionary],
        junctions: [String: HorizontalPoint]
    ) -> [HorizontalArc] {
        map.inKeyOrder.compactMap { id, item in
            guard let fromID = item.string("from"),
                  let toID = item.string("to"),
                  let centerID = item.string("center"),
                  let from = junctions[fromID],
                  let to = junctions[toID],
                  let center = junctions[centerID] else {
                return nil
            }

            return HorizontalArc(
                id: "sheet/arc/\(id)",
                from: from,
                to: to,
                center: center,
                width: item.double("width") ?? 0,
                layer: item.int("layer")
            )
        }
    }

    private static func parseSymbolPins(
        from map: [String: JSONDictionary],
        symbolInstanceID: String,
        symbolItem: JSONDictionary,
        unitID: String?,
        symbolTransform: HorizontalPlacementTransform,
        component: SchematicComponentInfo?,
        poolURL: URL,
        unitCache: inout [String: JSONDictionary],
        unitPinInfoCache: inout [String: [String: SchematicUnitPinInfo]],
        partCache: inout [String: SchematicPartInfo],
        packageCache: inout [String: JSONDictionary],
        padPlaceholder: String? = nil
    ) -> (pins: [HorizontalSegment], circles: [HorizontalCircle], texts: [HorizontalText], pinPositions: [String: HorizontalPoint]) {
        var pinPositions = [String: HorizontalPoint]()
        var circles = [HorizontalCircle]()
        var texts = [HorizontalText]()
        let unitPins = unitID.map {
            loadUnitPinInfos(
                $0,
                poolURL: poolURL,
                unitCache: &unitCache,
                unitPinInfoCache: &unitPinInfoCache
            )
        } ?? [:]
        let gateID = symbolItem.string("gate").map(normalizedID)
        let pinDisplayMode = symbolItem.string("pin_display_mode") ?? "selected_only"
        let displayAllPads = symbolItem.bool("display_all_pads") ?? true
        let partInfo = component?.partID.flatMap {
            loadPartInfo($0, poolURL: poolURL, partCache: &partCache, packageCache: &packageCache)
        }

        var pins = [HorizontalSegment]()
        for (id, item) in map.inKeyOrder {
            guard let position = item.point("position") else {
                continue
            }

            let transformedPosition = symbolTransform.schematicGeometry.applying(to: position)
            let pinID = normalizedID(id)
            let pinPath = normalizedUUIDPath("\(symbolInstanceID)/\(pinID)")
            pinPositions[pinPath] = transformedPosition

            let length = item.double("length") ?? 0
            let pinOrientation = pinOrientationForPlacement(item.string("orientation"), transform: symbolTransform)
            let decoration = item.dictionary("decoration")
            let lineLength = adjustedPinLineLength(length, decoration: decoration)
            let inner = pinInnerPoint(
                from: position,
                orientation: item.string("orientation"),
                length: lineLength
            )
            let gatePinPath = gateID.map { normalizedUUIDPath("\($0)/\(pinID)") }
            let pinNetID = gatePinPath.flatMap { component?.connections[$0]?.netID }
            let unitPin = unitPins[pinID]
            let pinName = expandedPinName(
                pinID: pinID,
                gatePinPath: gatePinPath,
                unitPins: unitPins,
                component: component,
                pinDisplayMode: pinDisplayMode
            )
            // The symbol editor has no part: upstream's expand shows "$PAD".
            let padName = gatePinPath.flatMap {
                expandedPadName(for: $0, partInfo: partInfo, displayAllPads: displayAllPads)
            } ?? padPlaceholder
            texts.append(
                contentsOf: pinTexts(
                    for: item,
                    id: id,
                    symbolInstanceID: symbolInstanceID,
                    transformedPosition: transformedPosition,
                    symbolTransform: symbolTransform,
                    pinName: pinName,
                    padName: padName,
                    netID: pinNetID
                )
            )

            pins.append(
                HorizontalSegment(
                    id: "\(symbolInstanceID)/pin/\(id)",
                    from: transformedPosition,
                    to: symbolTransform.schematicGeometry.applying(to: inner),
                    width: 0,
                    layer: nil,
                    netID: pinNetID
                )
            )
            pins.append(
                contentsOf: pinDirectionSegments(
                    id: "\(symbolInstanceID)/pin-direction/\(id)",
                    position: transformedPosition,
                    orientation: pinOrientation,
                    direction: unitPin?.primaryDirection
                ).map { segment in
                    var segment = segment
                    segment.netID = pinNetID
                    return segment
                }
            )

            let connectorStyle = symbolPinConnectorStyle(for: gatePinPath, component: component)
            pins.append(
                contentsOf: pinConnectorSegments(
                    id: "\(symbolInstanceID)/pin-connector/\(id)",
                    position: transformedPosition,
                    orientation: pinOrientation,
                    connectorStyle: connectorStyle
                ).map { segment in
                    var segment = segment
                    segment.netID = pinNetID
                    return segment
                }
            )
            if let text = pinConnectorText(
                id: "\(symbolInstanceID)/pin-connector-text/\(id)",
                position: transformedPosition,
                orientation: pinOrientation,
                connectorStyle: connectorStyle
            ) {
                texts.append(text)
            }
            let decorations = pinDecorationArtwork(
                id: "\(symbolInstanceID)/pin-decoration/\(id)",
                item: item,
                position: transformedPosition,
                orientation: pinOrientation,
                length: length
            )
            pins.append(contentsOf: decorations.segments.map { segment in
                var segment = segment
                segment.netID = pinNetID
                return segment
            })
            circles.append(contentsOf: decorations.circles.map { circle in
                var circle = circle
                circle.netID = pinNetID
                return circle
            })
        }

        return (pins, circles, texts, pinPositions)
    }

    private static func pinDecorationArtwork(
        id: String,
        item: JSONDictionary,
        position: HorizontalPoint,
        orientation: String,
        length: Double
    ) -> (segments: [HorizontalSegment], circles: [HorizontalCircle]) {
        guard let decoration = item.dictionary("decoration") else {
            return ([], [])
        }

        var segments = [HorizontalSegment]()
        var circles = [HorizontalCircle]()

        if decoration.bool("dot") == true {
            circles.append(
                HorizontalCircle(
                    id: "\(id)/dot",
                    center: pinLocalPoint(HorizontalPoint(x: -length + 375_000, y: 0), position: position, orientation: orientation),
                    radius: 375_000,
                    layer: nil
                )
            )
        }

        if decoration.bool("clock") == true {
            let pairs = [
                (HorizontalPoint(x: -length, y: 375_000), HorizontalPoint(x: -length - 750_000, y: 0)),
                (HorizontalPoint(x: -length, y: -375_000), HorizontalPoint(x: -length - 750_000, y: 0)),
            ]
            segments.append(
                contentsOf: pairs.enumerated().map { index, pair in
                    HorizontalSegment(
                        id: "\(id)/clock/\(index)",
                        from: pinLocalPoint(pair.0, position: position, orientation: orientation),
                        to: pinLocalPoint(pair.1, position: position, orientation: orientation),
                        width: 0,
                        layer: nil
                    )
                }
            )
        }

        if decoration.bool("schmitt") == true {
            let shift = (decoration.bool("clock") == true ? 1_875_000.0 : 1_125_000.0)
            let base = pinDecorationBase(position: position, orientation: orientation, distance: length + shift)
            segments.append(
                contentsOf: decorationSegments(
                    id: "\(id)/schmitt",
                    base: base,
                    scale: 25_000,
                    pairs: [
                        (-34, -20, -2, -20),
                        (34, 20, 2, 20),
                        (-20, -20, 2, 20),
                        (-2, -20, 20, 20),
                    ]
                )
            )
        }

        let driver = decoration.string("driver") ?? "default"
        if driver != "default" {
            var shift = 750_000.0
            if decoration.bool("clock") == true {
                shift += 750_000
            }
            if decoration.bool("schmitt") == true {
                shift += 2_000_000
            }
            let base = pinDecorationBase(position: position, orientation: orientation, distance: length + shift)
            segments.append(contentsOf: driverDecorationSegments(id: "\(id)/driver", base: base, driver: driver))
        }

        return (segments, circles)
    }

    private static func adjustedPinLineLength(_ length: Double, decoration: JSONDictionary?) -> Double {
        guard decoration?.bool("dot") == true else {
            return length
        }
        return max(0, length - 750_000)
    }

    private static func pinDecorationBase(
        position: HorizontalPoint,
        orientation: String,
        distance: Double
    ) -> HorizontalPoint {
        position + pinInnerDirection(for: orientation) * distance
    }

    private static func pinInnerDirection(for orientation: String) -> HorizontalPoint {
        switch orientation {
        case "left":
            return HorizontalPoint(x: 1, y: 0)
        case "up":
            return HorizontalPoint(x: 0, y: -1)
        case "down":
            return HorizontalPoint(x: 0, y: 1)
        default:
            return HorizontalPoint(x: -1, y: 0)
        }
    }

    private static func driverDecorationSegments(
        id: String,
        base: HorizontalPoint,
        driver: String
    ) -> [HorizontalSegment] {
        let driver = driver.lowercased()
        var pairs = [(Double, Double, Double, Double)]()

        if driver != "tristate" {
            pairs.append(contentsOf: [
                (0, -1, 1, 0),
                (1, 0, 0, 1),
                (-1, 0, 0, 1),
                (-1, 0, 0, -1),
            ])
        }

        switch driver {
        case "open_collector_pullup", "open_collector_pull_up", "open_emitter_pulldown", "open_emitter_pull_down":
            pairs.append((-1, 0, 1, 0))
        default:
            break
        }

        switch driver {
        case "open_collector", "open_collector_pullup", "open_collector_pull_up":
            pairs.append((-1, -1, 1, -1))
        case "open_emitter", "open_emitter_pulldown", "open_emitter_pull_down":
            pairs.append((-1, 1, 1, 1))
        case "tristate":
            pairs.append(contentsOf: [
                (1, 1, -1, 1),
                (1, 1, 0, -1),
                (-1, 1, 0, -1),
            ])
        default:
            break
        }

        return decorationSegments(id: id, base: base, scale: 500_000, pairs: pairs)
    }

    private static func decorationSegments(
        id: String,
        base: HorizontalPoint,
        scale: Double,
        pairs: [(Double, Double, Double, Double)]
    ) -> [HorizontalSegment] {
        pairs.enumerated().map { index, pair in
            HorizontalSegment(
                id: "\(id)/\(index)",
                from: base + HorizontalPoint(x: pair.0 * scale, y: pair.1 * scale),
                to: base + HorizontalPoint(x: pair.2 * scale, y: pair.3 * scale),
                width: 0,
                layer: nil
            )
        }
    }

    fileprivate static func symbolPinConnectorStyle(
        for gatePinPath: String?,
        component: SchematicComponentInfo?
    ) -> String {
        guard let gatePinPath, let connection = component?.connections[gatePinPath] else {
            return "box"
        }

        switch connection {
        case .connected(_):
            return "none"
        case .notConnected:
            return "nc"
        }
    }

    private static func pinTexts(
        for item: JSONDictionary,
        id: String,
        symbolInstanceID: String,
        transformedPosition: HorizontalPoint,
        symbolTransform: HorizontalPlacementTransform,
        pinName: String,
        padName: String?,
        netID: String?
    ) -> [HorizontalText] {
        let length = item.double("length") ?? 0
        let decoration = item.dictionary("decoration")
        var textShiftName = 500_000.0
        if decoration?.bool("clock") == true {
            textShiftName += 750_000
        }
        if decoration?.bool("schmitt") == true {
            textShiftName += 2_000_000
        }
        if decoration?.string("driver") != nil, decoration?.string("driver") != "default" {
            textShiftName += 1_000_000
        }

        let pinOrientation = pinOrientationForPlacement(item.string("orientation"), transform: symbolTransform)
        var namePosition = transformedPosition
        var padPosition = transformedPosition
        var nameOrientation = "left"
        var padOrientation = "left"

        switch pinOrientation {
        case "left":
            namePosition.x += length + textShiftName
            padPosition.x += length - 500_000
            padPosition.y += 500_000
            nameOrientation = "right"
            padOrientation = "left"
        case "right":
            namePosition.x -= length + textShiftName
            padPosition.x -= length - 500_000
            padPosition.y += 500_000
            nameOrientation = "left"
            padOrientation = "right"
        case "up":
            namePosition.y -= length + textShiftName
            padPosition.y -= length - 500_000
            padPosition.x -= 500_000
            nameOrientation = "down"
            padOrientation = "up"
        case "down":
            namePosition.y += length + textShiftName
            padPosition.y += length - 500_000
            padPosition.x -= 500_000
            nameOrientation = "up"
            padOrientation = "down"
        default:
            break
        }

        var texts = [HorizontalText]()
        if item.bool("name_visible") ?? true, !pinName.isEmpty {
            let nameMode = pinNameOrientationMode(from: item)
            let drawInLine = nameMode == "in_line" || (nameMode == "horizontal" && (pinOrientation == "left" || pinOrientation == "right"))
            let position = drawInLine
                ? namePosition
                : namePosition + perpendicularPinNameShift(for: pinOrientation)
            texts.append(
                HorizontalText(
                    id: "\(symbolInstanceID)/pin-name/\(id)",
                    text: pinName,
                    position: position,
                    size: 1_500_000,
                    layer: nil,
                    netID: netID,
                    angle: angle(forOrientation: nameOrientation) + (drawInLine ? 0 : 16_384),
                    origin: .center,
                    centered: !drawInLine
                )
            )
        }

        if item.bool("pad_visible") ?? true, let padName, !padName.isEmpty {
            texts.append(
                HorizontalText(
                    id: "\(symbolInstanceID)/pin-pad/\(id)",
                    text: padName,
                    position: padPosition,
                    size: 750_000,
                    layer: nil,
                    netID: netID,
                    angle: angle(forOrientation: padOrientation),
                    origin: .baseline
                )
            )
        }

        return texts
    }

    private static func pinNameOrientationMode(from item: JSONDictionary) -> String {
        if item.bool("keep_horizontal") == true {
            return "horizontal"
        }
        return item.string("name_orientation") ?? "in_line"
    }

    private static func expandedPinName(
        pinID: String,
        gatePinPath: String?,
        unitPins: [String: SchematicUnitPinInfo],
        component: SchematicComponentInfo?,
        pinDisplayMode: String
    ) -> String {
        guard let unitPin = unitPins[pinID] else {
            return ""
        }

        let primaryName = appendTilde(unitPin.primaryName)
        let alternateNames = unitPin.alternateNames
        let altInfo = gatePinPath.flatMap { component?.altPins[$0] }

        if pinDisplayMode == "all" {
            let names = alternateNames.keys.sorted().compactMap { alternateNames[$0].map(appendTilde) }
            return (names + ["(\(primaryName))"]).joined(separator: " · ")
        }

        // `Symbol::PinDisplayMode::ALT`: the alternate names on their own.
        if pinDisplayMode == "alt_only" {
            return alternateNames.keys.sorted().compactMap { alternateNames[$0].map(appendTilde) }.joined(separator: " · ")
        }

        if pinDisplayMode == "custom_only" {
            if let customName = altInfo?.customName, !customName.isEmpty {
                return appendTilde(customName)
            }
            return primaryName
        }

        if let altInfo,
           !altInfo.pinNames.isEmpty || altInfo.useCustomName || altInfo.usePrimaryName {
            var names = [String]()
            if altInfo.usePrimaryName || pinDisplayMode == "both" {
                names.append(primaryName)
            }
            for pinNameID in altInfo.pinNames {
                if let name = alternateNames[normalizedID(pinNameID)] {
                    names.append(appendTilde(name))
                }
            }
            if altInfo.useCustomName, !altInfo.customName.isEmpty {
                names.append(appendTilde(altInfo.customName))
            }
            return names.joined(separator: " · ")
        }

        return primaryName
    }

    private static func expandedPadName(
        for gatePinPath: String,
        partInfo: SchematicPartInfo?,
        displayAllPads: Bool
    ) -> String? {
        guard let padNames = partInfo?.padNamesByGatePin[gatePinPath], !padNames.isEmpty else {
            return nil
        }

        let sortedNames = padNames.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if sortedNames.count <= 3 || displayAllPads {
            return sortedNames.joined(separator: " ")
        }

        return "\(sortedNames.first ?? "") ... \(sortedNames.last ?? "")"
    }

    /// A unit pin's alternate names by id. Units written before `alt_names`
    /// keep them as a bare `names` array, whose ids Horizon derives from
    /// each name's place in it (`HorizontalUnitPin.derivedAlternateNames`);
    /// a component's `alt_pins` names its choice by those ids.
    private static func alternatePinNameOptions(from unitPin: JSONDictionary) -> [HorizontalSymbolPinNameOption] {
        let pinDirection = unitPin.string("direction") ?? "bidirectional"
        let modern = unitPin.dictionaryMap("alt_names")
        let options: [HorizontalSymbolPinNameOption]
        if !modern.isEmpty {
            options = modern.compactMap { id, item in
                item.string("name").map {
                    HorizontalSymbolPinNameOption(id: normalizedID(id), name: $0, direction: item.string("direction") ?? pinDirection)
                }
            }
        } else if let legacy = unitPin["names"] as? [String] {
            options = legacy.enumerated().map { index, name in
                HorizontalSymbolPinNameOption(
                    id: normalizedID(UUID.horizonAlternatePinNameID(index: index)),
                    name: name,
                    direction: pinDirection
                )
            }
        } else {
            // A `names` map, as an early build of this app read it.
            options = unitPin.dictionaryMap("names").inKeyOrder.compactMap { id, item in
                item.string("name").map {
                    HorizontalSymbolPinNameOption(id: normalizedID(id), name: $0, direction: item.string("direction") ?? pinDirection)
                }
            }
        }
        return options.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private static func alternatePinNames(from unitPin: JSONDictionary) -> [String: String] {
        alternatePinNameOptions(from: unitPin).reduce(into: [String: String]()) { $0[$1.id] = $1.name }
    }

    private static func appendTilde(_ text: String) -> String {
        text.first == "~" ? "\(text)~" : text
    }

    private static func perpendicularPinNameShift(for orientation: String) -> HorizontalPoint {
        switch orientation {
        case "left":
            return HorizontalPoint(x: 1_000_000, y: 0)
        case "up":
            return HorizontalPoint(x: 0, y: -1_000_000)
        case "down":
            return HorizontalPoint(x: 0, y: 1_000_000)
        default:
            return HorizontalPoint(x: -1_000_000, y: 0)
        }
    }

    private static func pinOrientationForPlacement(
        _ orientation: String?,
        transform: HorizontalPlacementTransform
    ) -> String {
        var orientation = orientation ?? "right"
        switch transform.angle {
        case 16_384:
            orientation = [
                "left": "down",
                "up": "left",
                "right": "up",
                "down": "right",
            ][orientation] ?? orientation
        case 32_768:
            orientation = [
                "left": "right",
                "up": "down",
                "right": "left",
                "down": "up",
            ][orientation] ?? orientation
        case 49_152:
            orientation = [
                "left": "up",
                "up": "right",
                "right": "down",
                "down": "left",
            ][orientation] ?? orientation
        default:
            break
        }

        if transform.mirrored {
            orientation = [
                "left": "right",
                "up": "up",
                "right": "left",
                "down": "down",
            ][orientation] ?? orientation
        }

        return orientation
    }

    private static func parseSymbolPolygons(
        from map: [String: JSONDictionary],
        symbolInstanceID: String,
        symbolTransform: HorizontalPlacementTransform
    ) -> [HorizontalPolygon] {
        map.inKeyOrder.compactMap { id, item in
            let vertices = parsePolygonVertices(
                from: item.dictionaryArray("vertices"),
                transform: symbolTransform.schematicGeometry.applying
            )
            guard vertices.count >= 2 else {
                return nil
            }

            return HorizontalPolygon(id: "\(symbolInstanceID)/polygon/\(id)", vertices: vertices, layer: item.int("layer"))
        }
    }

    /// Each own text's layout, by the id the sheet gives it.
    private static func symbolTextLayouts(
        from map: [String: JSONDictionary],
        textPlacements: [String: JSONDictionary],
        symbolVersion: Int,
        symbolInstanceID: String
    ) -> [String: HorizontalSymbolTextLayout] {
        map.reduce(into: [String: HorizontalSymbolTextLayout]()) { result, entry in
            guard let placement = HorizontalPlacementTransform(json: entry.value.dictionary("placement")) else { return }
            var layout = HorizontalSymbolTextLayout(placement: placement)
            for view in textPlacements.keys {
                if let transform = symbolTextPlacement(textID: entry.key, viewPlacements: textPlacements[view], symbolVersion: symbolVersion) {
                    layout.viewPlacements[view] = transform
                }
            }
            result["\(symbolInstanceID)/text/\(entry.key)"] = layout
        }
    }

    private static func parseSymbolTexts(
        from map: [String: JSONDictionary],
        layouts: [String: HorizontalSymbolTextLayout],
        symbolInstanceID: String,
        symbolTransform: HorizontalPlacementTransform,
        customValue: String?,
        component: SchematicComponentInfo?
    ) -> [HorizontalText] {
        map.inKeyOrder.compactMap { id, item in
            guard let text = item.string("text"), let layout = layouts["\(symbolInstanceID)/text/\(id)"] else {
                return nil
            }
            let transformed = layout.drawn(by: symbolTransform)
            return HorizontalText(
                id: "\(symbolInstanceID)/text/\(id)",
                text: symbolTextVariables(component: component, customValue: customValue).resolve(text),
                position: transformed.shift,
                size: item.double("size") ?? 1_000_000,
                layer: item.int("layer"),
                angle: transformed.angle,
                mirrored: transformed.mirrored,
                width: item.double("width") ?? 0,
                origin: item.horizonTextOrigin(),
                font: item.horizonTextFont(),
                allowUpsideDown: item.bool("allow_upside_down") ?? false
            )
        }
    }

    private static func symbolTextPlacement(
        textID: String,
        textPlacements: [String: JSONDictionary],
        symbolTransform: HorizontalPlacementTransform,
        symbolVersion: Int
    ) -> HorizontalPlacementTransform? {
        symbolTextPlacement(
            textID: textID,
            viewPlacements: textPlacements[HorizontalSymbolTextLayout.viewKey(for: symbolTransform)],
            symbolVersion: symbolVersion
        )
    }

    private static func symbolTextPlacement(
        textID: String,
        viewPlacements: JSONDictionary?,
        symbolVersion: Int
    ) -> HorizontalPlacementTransform? {
        guard let viewPlacements else {
            return nil
        }

        let placement = viewPlacements[textID] as? JSONDictionary
            ?? viewPlacements[normalizedID(textID)] as? JSONDictionary
        guard let transform = HorizontalPlacementTransform(json: placement) else {
            return nil
        }
        return legacyCorrectedSymbolTextPlacement(transform, symbolVersion: symbolVersion)
    }

    private static func legacyCorrectedSymbolTextPlacement(
        _ transform: HorizontalPlacementTransform,
        symbolVersion: Int
    ) -> HorizontalPlacementTransform {
        // Horizon GTK compensates old symbol files whose mirrored text-placement angles were saved inverted.
        guard symbolVersion == 0, transform.mirrored else {
            return transform
        }
        return HorizontalPlacementTransform(
            shift: transform.shift,
            angle: -transform.angle,
            mirrored: transform.mirrored
        )
    }

    private static func parseSmashedSymbolTexts(
        from symbolItem: JSONDictionary,
        sheetTextsByID: [String: JSONDictionary],
        variables: HorizontalTextVariables
    ) -> [HorizontalText] {
        symbolTextIDs(from: symbolItem).compactMap { textID in
            // One the sheet no longer has draws nothing; Horizon drops it
            // from the symbol's list as it loads.
            guard let item = sheetTextsByID[normalizedID(textID)],
                  var text = parseAbsoluteText(
                    id: textID,
                    item: item,
                    variables: variables,
                    keepingEmpty: true
                  ) else {
                return nil
            }
            text.fromSmash = true
            // It stores "$REFDES" and draws the refdes; a save keeps "$REFDES".
            if let stored = item.string("text"), stored != text.text {
                text.placeholder = HorizontalTextPlaceholder(stored: stored, drawn: text.text)
            }
            return text
        }
    }

    /// Horizon's `Schematic::smash_symbol` for a symbol as a sheet stores it:
    /// each of the pool symbol's texts, in the pool's order, as a sheet text
    /// where the symbol draws it — at the placement the symbol gives it for
    /// its orientation, when it has one.
    static func smashedTexts(poolSymbol: JSONDictionary, placement: JSONDictionary?) -> [JSONDictionary] {
        guard let symbolTransform = HorizontalPlacementTransform(json: placement) else {
            return []
        }
        let resource = schematicSymbolResource(from: poolSymbol)
        return resource.texts.sorted { $0.key.lowercased() < $1.key.lowercased() }.compactMap { id, item in
            guard let defaultTransform = HorizontalPlacementTransform(json: item.dictionary("placement")) else {
                return nil
            }
            let textTransform = symbolTextPlacement(
                textID: id,
                textPlacements: resource.textPlacements,
                symbolTransform: symbolTransform,
                symbolVersion: resource.version
            ) ?? defaultTransform
            let drawn = symbolTransform.accumulatedText(with: textTransform)
            return HorizontalSmash.text(from: item, placement: HorizontalSmash.storedPlacement(drawing: drawn), layer: item.int("layer") ?? 0)
        }
    }

    private static func symbolTextIDs(from symbolMap: [String: JSONDictionary]) -> Set<String> {
        symbolMap.reduce(into: Set<String>()) { result, item in
            for textID in symbolTextIDs(from: item.value) {
                result.insert(normalizedID(textID))
            }
        }
    }

    private static func symbolTextIDs(from symbolItem: JSONDictionary) -> [String] {
        symbolItem["texts"] as? [String] ?? []
    }

    private static func parseNetLines(
        from map: [String: JSONDictionary],
        junctions: [String: HorizontalPoint],
        symbolPositions: [String: HorizontalPoint],
        symbolPinPositions: [String: HorizontalPoint],
        busRipperPositions: [String: HorizontalPoint],
        blockPortPositions: [String: HorizontalPoint],
        connectivity: HorizontalSchematicNetConnectivity
    ) -> [HorizontalSegment] {
        map.inKeyOrder.compactMap { id, item in
            guard let from = schematicEndpointPoint(
                item.dictionary("from"),
                junctions: junctions,
                symbolPositions: symbolPositions,
                symbolPinPositions: symbolPinPositions,
                busRipperPositions: busRipperPositions,
                blockPortPositions: blockPortPositions
            ),
                  let to = schematicEndpointPoint(
                    item.dictionary("to"),
                    junctions: junctions,
                    symbolPositions: symbolPositions,
                    symbolPinPositions: symbolPinPositions,
                    busRipperPositions: busRipperPositions,
                    blockPortPositions: blockPortPositions
                  ) else {
                return nil
            }

            return HorizontalSegment(id: id, from: from, to: to, width: 0, layer: nil,
                                     schematicFrom: HorizontalSchematicEndpoint(json: item.dictionary("from") ?? [:]),
                                     schematicTo: HorizontalSchematicEndpoint(json: item.dictionary("to") ?? [:]))
                .withNetID(
                    item.dictionary("from").flatMap { connectivity.net(at: $0) }
                        ?? item.dictionary("to").flatMap { connectivity.net(at: $0) }
                )
        }
    }

    private static func parseTexts(
        from map: [String: JSONDictionary],
        excluding excludedIDs: Set<String> = [],
        variables: HorizontalTextVariables
    ) -> [HorizontalText] {
        map.inKeyOrder.compactMap { id, item in
            guard !excludedIDs.contains(normalizedID(id)),
                  item.bool("from_smash") != true else {
                return nil
            }

            return parseAbsoluteText(id: id, item: item, variables: variables)
        }
    }

    private static func parseFrameTexts(
        from map: [String: JSONDictionary],
        substitutions: [String: String]
    ) -> [HorizontalText] {
        map.inKeyOrder.compactMap { id, item in
            guard var text = parseAbsoluteText(id: "frame/text/\(id)", item: item, variables: HorizontalTextVariables()) else {
                return nil
            }

            text.text = substituteFrameText(text.text, substitutions: substitutions)
            return text
        }
    }

    private static func frameSubstitutions(
        sheet: JSONDictionary,
        sheetName: String,
        sheetIndex: Int,
        sheetTotal: Int,
        projectMeta: [String: String]
    ) -> [String: String] {
        var substitutions = titleBlockValues(sheet: sheet, projectMeta: projectMeta)
        substitutions["sheet_idx"] = "\(sheetIndex)"
        substitutions["sheet_total"] = "\(sheetTotal)"
        substitutions["sheet_title"] = sheetName
        return substitutions
    }

    /// The title-block values a sheet's frame draws: the block's, with the
    /// sheet's own on top.
    private static func titleBlockValues(sheet: JSONDictionary, projectMeta: [String: String]) -> [String: String] {
        var values = projectMeta
        for (key, value) in sheet.dictionary("title_block_values") ?? [:] {
            if let value = value as? String {
                values[key] = value
            }
        }
        return values
    }

    /// What `$key` in one of a sheet's own texts stands for: the title-block
    /// values its frame draws. Horizon leaves a sheet text as typed and fills
    /// them in only in a frame's.
    private static func textVariables(sheet: JSONDictionary, projectMeta: [String: String]) -> HorizontalTextVariables {
        .project(titleBlockValues(sheet: sheet, projectMeta: projectMeta))
    }

    /// What `$key` stands for in a text a symbol draws, its own or one smashed
    /// out of it: its component's refdes, value and MPN, and a `$VALUE` alone
    /// the symbol's custom value, where it has one.
    static func symbolTextVariables(
        refdes: String,
        value: String,
        details: HorizontalComponentDetails?,
        customValue: String?
    ) -> HorizontalTextVariables {
        var variables = HorizontalTextVariables.component(refdes: refdes, value: value, mpn: details?.mpn)
        if nonEmpty(customValue) != nil {
            variables.customValue = HorizontalSymbolCustomValue.drawnValue(
                customValue: customValue,
                details: details ?? HorizontalComponentDetails(componentID: nil, refdes: refdes, value: value, partID: nil)
            )
        }
        return variables
    }

    private static func symbolTextVariables(component: SchematicComponentInfo?, customValue: String?) -> HorizontalTextVariables {
        guard let component else {
            return HorizontalTextVariables()
        }
        return symbolTextVariables(
            refdes: component.refdes,
            value: component.value,
            details: component.details ?? HorizontalComponentDetails(
                componentID: nil, refdes: component.refdes, value: component.value, partID: component.partID
            ),
            customValue: customValue
        )
    }

    private static func substituteFrameText(_ text: String, substitutions: [String: String]) -> String {
        substitutions.keys.sorted { $0.count > $1.count }.reduce(text) { result, key in
            guard let value = substitutions[key] else {
                return result
            }

            return result
                .replacingOccurrences(of: "${\(key)}", with: value)
                .replacingOccurrences(of: "$\(key)", with: value)
        }
    }

    private static func parseTitleBlockValues(from json: JSONDictionary?) -> [String: String] {
        (json ?? [:]).reduce(into: [String: String]()) { result, item in
            if let value = stringValue(item.value) {
                result[item.key] = value
            }
        }
    }

    private static func parseNetClasses(from map: [String: JSONDictionary]) -> [HorizontalNetClass] {
        map.inKeyOrder.compactMap { item in
            guard let name = nonEmpty(item.value.string("name")) else {
                return nil
            }
            return HorizontalNetClass(id: normalizedID(item.key), name: name)
        }
        .sorted { lhs, rhs in
            lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func parseParametricValues(from json: JSONDictionary?) -> [String: String] {
        (json ?? [:]).reduce(into: [String: String]()) { result, item in
            if let value = stringValue(item.value) {
                result[item.key.lowercased()] = value
            }
        }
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

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }

    private static func parseAbsoluteText(
        id: String,
        item: JSONDictionary,
        variables: HorizontalTextVariables,
        keepingEmpty: Bool = false
    ) -> HorizontalText? {
        guard let placement = HorizontalPlacementTransform(json: item.dictionary("placement")),
              let text = item.string("text") else {
            return nil
        }

        let substitutedText = variables.resolve(text)
        guard keepingEmpty || !substitutedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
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
            // A save writes "$rev" back, not the revision it drew.
            placeholder: substitutedText == text ? nil : HorizontalTextPlaceholder(stored: text, drawn: substitutedText)
        )
    }

    private static func parsePowerSymbols(
        from map: [String: JSONDictionary],
        junctions: [String: HorizontalPoint],
        nets: [String: SchematicNetInfo]
    ) -> (symbols: [HorizontalPowerSymbol], lines: [HorizontalSegment], circles: [HorizontalCircle], texts: [HorizontalText]) {
        var symbols = [HorizontalPowerSymbol]()
        var lines = [HorizontalSegment]()
        var circles = [HorizontalCircle]()
        var texts = [HorizontalText]()

        for (id, item) in map.inKeyOrder {
            guard let junctionID = item.string("junction"),
                  let position = junctions[junctionID] else {
                continue
            }

            let netID = item.string("net").map(normalizedID)
            let net = netID.flatMap { nets[$0] }
            let style = net?.powerSymbolStyle ?? "gnd"
            let orientation = item.string("orientation")
            let mirror = item.bool("mirror") ?? false
            symbols.append(
                HorizontalPowerSymbol(
                    id: id,
                    junctionID: junctionID,
                    netID: netID,
                    orientation: orientation ?? "down",
                    mirrored: mirror
                )
            )
            let artwork = powerSymbolArtwork(
                id: id,
                position: position,
                style: style,
                orientation: orientation,
                mirror: mirror,
                nameVisible: net?.powerSymbolNameVisible ?? true,
                name: net?.name ?? netID?.prefix(8).description ?? "power",
                netID: netID
            )
            lines.append(contentsOf: artwork.lines)
            circles.append(contentsOf: artwork.circles)
            texts.append(contentsOf: artwork.texts)
        }

        return (symbols, lines, circles, texts)
    }

    /// The lines, circle and name text of one power symbol drawn at
    /// `position` in the net's style (`gnd`, `earth`, `dot`, `antenna`),
    /// with ids under `id/`.
    static func powerSymbolArtwork(
        id: String,
        position: HorizontalPoint,
        style: String,
        orientation: String?,
        mirror: Bool,
        nameVisible: Bool,
        name: String,
        netID: String?
    ) -> (lines: [HorizontalSegment], circles: [HorizontalCircle], texts: [HorizontalText]) {
        var lines = [HorizontalSegment]()
        var circles = [HorizontalCircle]()
        var texts = [HorizontalText]()
            let shapeTransform = HorizontalPlacementTransform(
                shift: position,
                angle: angle(forOrientation: orientation) - (style == "dot" || style == "antenna" ? 16_384 : 49_152),
                mirrored: false
            )

            switch style {
            case "dot":
                lines.append(powerSymbolLine(id: "\(id)/dot/stem", from: .zero, to: HorizontalPoint(x: 0, y: 1_000_000), transform: shapeTransform, netID: netID))
                circles.append(
                    HorizontalCircle(
                        id: "\(id)/dot/circle",
                        center: shapeTransform.applying(to: HorizontalPoint(x: 0, y: 1_750_000)),
                        radius: 750_000,
                        layer: nil,
                        netID: netID
                    )
                )
            case "antenna":
                lines.append(powerSymbolLine(id: "\(id)/antenna/stem", from: .zero, to: HorizontalPoint(x: 0, y: 2_500_000), transform: shapeTransform, netID: netID))
                lines.append(powerSymbolLine(id: "\(id)/antenna/left", from: HorizontalPoint(x: -1_000_000, y: 1_000_000), to: HorizontalPoint(x: 0, y: 2_500_000), transform: shapeTransform, netID: netID))
                lines.append(powerSymbolLine(id: "\(id)/antenna/right", from: HorizontalPoint(x: 1_000_000, y: 1_000_000), to: HorizontalPoint(x: 0, y: 2_500_000), transform: shapeTransform, netID: netID))
            case "earth":
                lines.append(powerSymbolLine(id: "\(id)/earth/stem", from: .zero, to: HorizontalPoint(x: 0, y: -1_250_000), transform: shapeTransform, netID: netID))
                for (index, offset) in [0.0, 500_000.0, 1_000_000.0].enumerated() {
                    lines.append(
                        powerSymbolLine(
                            id: "\(id)/earth/\(index)",
                            from: HorizontalPoint(x: -1_250_000 + offset, y: -1_250_000 - offset),
                            to: HorizontalPoint(x: 1_250_000 - offset, y: -1_250_000 - offset),
                            transform: shapeTransform,
                            netID: netID
                        )
                    )
                }
            default:
                lines.append(powerSymbolLine(id: "\(id)/gnd/stem", from: .zero, to: HorizontalPoint(x: 0, y: -1_250_000), transform: shapeTransform, netID: netID))
                lines.append(powerSymbolLine(id: "\(id)/gnd/top", from: HorizontalPoint(x: -1_250_000, y: -1_250_000), to: HorizontalPoint(x: 1_250_000, y: -1_250_000), transform: shapeTransform, netID: netID))
                lines.append(powerSymbolLine(id: "\(id)/gnd/left", from: HorizontalPoint(x: -1_250_000, y: -1_250_000), to: HorizontalPoint(x: 0, y: -2_500_000), transform: shapeTransform, netID: netID))
                lines.append(powerSymbolLine(id: "\(id)/gnd/right", from: HorizontalPoint(x: 1_250_000, y: -1_250_000), to: HorizontalPoint(x: 0, y: -2_500_000), transform: shapeTransform, netID: netID))
            }

            if nameVisible {
                texts.append(
                    powerSymbolText(
                        id: id,
                        position: position,
                        style: style,
                        orientation: orientation,
                        mirror: mirror,
                        text: name,
                        netID: netID
                    )
                )
            }
        return (lines, circles, texts)
    }

    private static func powerSymbolLine(
        id: String,
        from: HorizontalPoint,
        to: HorizontalPoint,
        transform: HorizontalPlacementTransform,
        netID: String?
    ) -> HorizontalSegment {
        HorizontalSegment(
            id: id,
            from: transform.applying(to: from),
            to: transform.applying(to: to),
            width: 0,
            layer: nil,
            netID: netID
        )
    }

    private static func powerSymbolText(
        id: String,
        position: HorizontalPoint,
        style: String,
        orientation: String?,
        mirror: Bool,
        text: String,
        netID: String?
    ) -> HorizontalText {
        var offset = HorizontalPoint(x: 1_250_000, y: -1_875_000)
        var mirrored = mirror
        if style == "dot" || style == "antenna" {
            mirrored = false
            switch orientation {
            case "up":
                offset = HorizontalPoint(x: 1_250_000, y: 1_875_000)
                mirrored = !mirror
            case "right":
                offset = HorizontalPoint(x: 3_125_000, y: 0)
            case "left":
                offset = HorizontalPoint(x: 3_125_000, y: 0)
                mirrored = true
            default:
                offset = HorizontalPoint(x: 1_250_000, y: -1_875_000)
                mirrored = mirror
            }
        }

        var angle = 0
        if mirrored {
            offset.x *= -1
            angle = 32_768
        }

        return HorizontalText(
            id: "\(id)/power-name",
            text: text,
            position: position + offset,
            size: 1_500_000,
            layer: nil,
            netID: netID,
            angle: angle,
            origin: .center
        )
    }

    private static func parseBusArtwork(
        from sheet: JSONDictionary,
        junctions: [String: HorizontalPoint],
        buses: [String: SchematicBusInfo]
    ) -> SchematicBusArtwork {
        var artwork = SchematicBusArtwork()

        artwork.labels = sheet.dictionaryMap("bus_labels").inKeyOrder.compactMap { id, item in
            guard let junctionID = item.string("junction"),
                  let position = junctions[junctionID] else {
                return nil
            }

            let busID = item.string("bus").map(normalizedID)
            let busName = busID.flatMap { buses[$0]?.name }
                ?? item.string("bus").map { String($0.prefix(8)) }
                ?? "bus"

            return HorizontalBusLabel(
                id: id,
                text: "B:\(busName)",
                position: position,
                size: item.double("size") ?? 2_500_000,
                orientation: item.string("orientation") ?? "right",
                busID: busID
            )
        }

        for (id, item) in sheet.dictionaryMap("bus_rippers").inKeyOrder {
            guard let junctionID = item.string("junction"),
                  let junction = junctions[junctionID] else {
                continue
            }

            let orientation = item.string("orientation") ?? (item.bool("mirror") == true ? "left" : "up")
            let busID = item.string("bus").map(normalizedID)
            let memberID = item.string("bus_member").map(normalizedID)
            let memberNetID = busID.flatMap { busID in
                memberID.flatMap { buses[busID]?.members[$0]?.netID }
            }
            let memberName = busID.flatMap { busID in
                memberID.flatMap { buses[busID]?.members[$0]?.name }
            } ?? item.string("bus_member").map { String($0.prefix(8)) } ?? ""
            let drawn = busRipperArtwork(
                id: id,
                junction: junction,
                orientation: orientation,
                memberName: memberName,
                memberNetID: memberNetID,
                textPosition: item.string("text_position") ?? "top"
            )
            artwork.ripperConnectorPositions[normalizedID(id)] = drawn.line.to
            artwork.ripperLines.append(drawn.line)
            if let text = drawn.text {
                artwork.ripperTexts.append(text)
            }
        }

        return artwork
    }

    /// A bus ripper as the sheet draws it: a stroke from its junction on the
    /// bus out to the connector a wire takes the member's net from, and the
    /// member's name over the connector (none without a name).
    static func busRipperArtwork(
        id: String,
        junction: HorizontalPoint,
        orientation: String,
        memberName: String,
        memberNetID: String? = nil,
        textPosition: String = "top"
    ) -> (line: HorizontalSegment, text: HorizontalText?) {
        let connector = junction + busRipperConnectorOffset(for: orientation)
        let line = HorizontalSegment(
            id: "\(id)/bus-ripper",
            from: junction,
            to: connector,
            width: 0,
            layer: nil,
            netID: memberNetID
        )
        guard !memberName.isEmpty else {
            return (line, nil)
        }
        let textShift = textPosition == "bottom" ? -500_000.0 : 500_000.0
        let textOrigin: HorizontalTextOrigin = textPosition == "bottom" ? .bottom : .baseline
        let textAngle = orientation == "left" || orientation == "down" ? 32_768 : 0
        let text = HorizontalText(
            id: "\(id)/bus-ripper-text",
            text: memberName,
            position: connector + HorizontalPoint(x: 0, y: textShift),
            size: 1_500_000,
            layer: nil,
            netID: memberNetID,
            angle: textAngle,
            origin: textOrigin
        )
        return (line, text)
    }

    private static func parseBlockSymbolArtwork(
        from map: [String: JSONDictionary],
        blockInfo: SchematicBlockInfo,
        blockSymbols: [String: HorizontalSchematicBlockResource]
    ) -> SchematicBlockSymbolArtwork {
        var result = SchematicBlockSymbolArtwork()
        var symbolCache = [String: JSONDictionary]()

        for (blockSymbolID, item) in map.sorted(by: { $0.key < $1.key }) {
            guard let blockInstanceID = item.string("block_instance").map(normalizedID),
                  let instance = blockInfo.blockInstances[blockInstanceID],
                  let resource = blockSymbols[instance.blockID],
                  let symbolTransform = HorizontalPlacementTransform(json: item.dictionary("placement")) else {
                continue
            }

            let cacheKey = resource.symbolURL.path
            let symbolJSON: JSONDictionary
            if let cached = symbolCache[cacheKey] {
                symbolJSON = cached
            } else if let loaded = try? JSONHelper.loadDictionary(from: resource.symbolURL) {
                symbolCache[cacheKey] = loaded
                symbolJSON = loaded
            } else {
                continue
            }

            let blockSymbol = HorizontalSchematicBlockSymbol(
                id: normalizedID(blockSymbolID),
                instanceID: blockInstanceID,
                blockID: instance.blockID,
                refdes: instance.refdes,
                placement: symbolTransform,
                connections: instance.connections,
                resource: resource,
                symbolJSON: symbolJSON
            )
            let artwork = blockSymbolArtwork(for: blockSymbol)
            result.symbols.append(blockSymbol)
            result.lines.append(contentsOf: artwork.lines)
            result.ports.append(contentsOf: artwork.ports)
            result.texts.append(contentsOf: artwork.texts)
            result.portPositions.merge(artwork.portPositions) { current, _ in current }
            if !artwork.missingPorts.isEmpty { result.missingPorts[blockSymbol.id] = artwork.missingPorts }
        }

        return result
    }

    /// One block symbol's artwork, as the sheet loader bakes it: the used
    /// block's symbol moved to where the entry places it, its texts filled
    /// in for the instance, and its ports drawn on the nets the instance
    /// wires them to. `missingPorts` names the used block's ports the symbol
    /// doesn't draw.
    static func blockSymbolArtwork(for blockSymbol: HorizontalSchematicBlockSymbol) -> HorizontalBlockSymbolArtwork {
        let symbolJSON = blockSymbol.symbolJSON
        let blockSymbolID = blockSymbol.id
        let symbolTransform = blockSymbol.placement
        let resource = blockSymbol.resource
        var result = HorizontalBlockSymbolArtwork()

        let localJunctions = parseJunctions(from: symbolJSON)
        let transformedJunctions = localJunctions.mapValues(symbolTransform.schematicGeometry.applying)
        result.lines.append(contentsOf: parseSymbolLines(
            from: symbolJSON.dictionaryMap("lines"),
            symbolInstanceID: blockSymbolID,
            junctions: transformedJunctions
        ))
        result.lines.append(contentsOf: parseSymbolArcs(
            from: symbolJSON.dictionaryMap("arcs"),
            symbolInstanceID: blockSymbolID,
            junctions: localJunctions,
            symbolTransform: symbolTransform
        ))
        result.texts.append(contentsOf: parseBlockSymbolTexts(
            from: symbolJSON.dictionaryMap("texts"),
            blockSymbolID: blockSymbolID,
            symbolTransform: symbolTransform,
            blockSymbol: blockSymbol
        ))

        let ports = parseBlockSymbolPorts(
            from: symbolJSON.dictionaryMap("ports"),
            blockSymbolID: blockSymbolID,
            symbolTransform: symbolTransform,
            blockSymbol: blockSymbol
        )
        result.ports = ports.lines
        result.texts.append(contentsOf: ports.texts)
        result.portPositions = ports.positions
        let displayedNets = Set(symbolJSON.dictionaryMap("ports").values.compactMap { $0.string("net").map(normalizedID) })
        result.missingPorts = resource.nets.filter { $0.value.isPort && !displayedNets.contains($0.key) }.values.map(\.name).sorted()
        return result
    }

    private static func parseBlockSymbolTexts(
        from map: [String: JSONDictionary],
        blockSymbolID: String,
        symbolTransform: HorizontalPlacementTransform,
        blockSymbol: HorizontalSchematicBlockSymbol
    ) -> [HorizontalText] {
        map.inKeyOrder.compactMap { id, item in
            guard let text = item.string("text"),
                  let textTransform = HorizontalPlacementTransform(json: item.dictionary("placement")) else {
                return nil
            }

            let substituted = substituteBlockSymbolText(text, refdes: blockSymbol.refdes, name: blockSymbol.resource.name)
            guard !substituted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }

            let transformed = symbolTransform.accumulatedText(with: textTransform)
            return HorizontalText(
                id: "\(blockSymbolID)/block-text/\(id)",
                text: substituted,
                position: transformed.shift,
                size: item.double("size") ?? 1_000_000,
                layer: item.int("layer"),
                angle: transformed.angle,
                mirrored: transformed.mirrored,
                width: item.double("width") ?? 0,
                origin: item.horizonTextOrigin(),
                font: item.horizonTextFont(),
                allowUpsideDown: item.bool("allow_upside_down") ?? false
            )
        }
    }

    private static func parseBlockSymbolPorts(
        from map: [String: JSONDictionary],
        blockSymbolID: String,
        symbolTransform: HorizontalPlacementTransform,
        blockSymbol: HorizontalSchematicBlockSymbol
    ) -> (lines: [HorizontalSegment], texts: [HorizontalText], positions: [String: HorizontalPoint]) {
        var lines = [HorizontalSegment]()
        var texts = [HorizontalText]()
        var positions = [String: HorizontalPoint]()

        for (id, item) in map.inKeyOrder {
            guard let localPosition = item.point("position") else {
                continue
            }

            let portID = normalizedID(id)
            let position = symbolTransform.schematicGeometry.applying(to: localPosition)
            let orientation = pinOrientationForPlacement(item.string("orientation"), transform: symbolTransform)
            let length = item.double("length") ?? 0
            let netID = item.string("net").map(normalizedID)
            let portNetID = netID.flatMap { blockSymbol.connections[$0]?.netID }
            let netResource = netID.flatMap { blockSymbol.resource.nets[$0] }
            let connectorStyle = blockPortConnectorStyle(for: netID, connections: blockSymbol.connections)
            positions[normalizedUUIDPath("\(blockSymbolID)/\(portID)")] = position

            var end = position
            var namePosition = position
            var nameOrientation = "left"
            switch orientation {
            case "left":
                end.x += length
                namePosition.x += length + 500_000
                nameOrientation = "right"
            case "right":
                end.x -= length
                namePosition.x -= length + 500_000
                nameOrientation = "left"
            case "up":
                end.y -= length
                namePosition.y -= length + 500_000
                nameOrientation = "down"
            case "down":
                end.y += length
                namePosition.y += length + 500_000
                nameOrientation = "up"
            default:
                break
            }

            lines.append(
                HorizontalSegment(
                    id: "\(blockSymbolID)/block-port/\(id)",
                    from: position,
                    to: end,
                    width: 0,
                    layer: nil,
                    netID: portNetID
                )
            )
            lines.append(
                contentsOf: pinDirectionSegments(
                    id: "\(blockSymbolID)/block-port-direction/\(id)",
                    position: position,
                    orientation: orientation,
                    direction: netResource?.portDirection
                ).map { segment in
                    var segment = segment
                    segment.netID = portNetID
                    return segment
                }
            )
            lines.append(
                contentsOf: pinConnectorSegments(
                    id: "\(blockSymbolID)/block-port-connector/\(id)",
                    position: position,
                    orientation: orientation,
                    connectorStyle: connectorStyle
                ).map { segment in
                    var segment = segment
                    segment.netID = portNetID
                    return segment
                }
            )
            if let text = pinConnectorText(
                id: "\(blockSymbolID)/block-port-connector-text/\(id)",
                position: position,
                orientation: orientation,
                connectorStyle: connectorStyle
            ) {
                var text = text
                text.netID = portNetID
                texts.append(text)
            }

            let portName = netResource?.name ?? ""
            guard !portName.isEmpty else {
                continue
            }

            let nameMode = item.string("name_orientation") ?? "in_line"
            let drawInLine = nameMode == "in_line" || (nameMode == "horizontal" && (orientation == "left" || orientation == "right"))
            let textPosition = drawInLine
                ? namePosition
                : namePosition + rotate(HorizontalPoint(x: -1_000_000, y: 0), angle: angle(forOrientation: orientation))
            texts.append(
                HorizontalText(
                    id: "\(blockSymbolID)/block-port-name/\(id)",
                    text: portName,
                    position: textPosition,
                    size: 1_500_000,
                    layer: nil,
                    angle: angle(forOrientation: nameOrientation) + (drawInLine ? 0 : 16_384),
                    origin: .center,
                    centered: !drawInLine
                )
            )
        }

        return (lines, texts, positions)
    }

    private static func blockPortConnectorStyle(for netID: String?, connections: [String: SchematicConnectionState]) -> String {
        guard let netID, let connection = connections[netID] else {
            return "box"
        }

        switch connection {
        case .connected(_):
            return "none"
        case .notConnected:
            return "nc"
        }
    }

    private static func pinDirectionSegments(
        id: String,
        position: HorizontalPoint,
        orientation: String,
        direction: String?
    ) -> [HorizontalSegment] {
        let pairs: [(HorizontalPoint, HorizontalPoint)]
        switch direction?.lowercased() {
        case "output":
            pairs = [
                (millimeters(0, -0.6), millimeters(-1, -0.2)),
                (millimeters(0, -0.6), millimeters(-1, -1)),
            ]
        case "input":
            pairs = [
                (millimeters(-1, -0.6), millimeters(0, -0.2)),
                (millimeters(-1, -0.6), millimeters(0, -1)),
            ]
        case "power_input", "power-in", "power_in":
            pairs = [
                (millimeters(-1, -0.6), millimeters(0, -0.2)),
                (millimeters(-1, -0.6), millimeters(0, -1)),
                (millimeters(-1.4, -0.6), millimeters(-0.4, -0.2)),
                (millimeters(-1.4, -0.6), millimeters(-0.4, -1)),
            ]
        case "power_output", "power-out", "power_out":
            pairs = [
                (millimeters(0, -0.6), millimeters(-1, -0.2)),
                (millimeters(0, -0.6), millimeters(-1, -1)),
                (millimeters(-0.4, -0.6), millimeters(-1.4, -0.2)),
                (millimeters(-0.4, -0.6), millimeters(-1.4, -1)),
            ]
        case "bidirectional", nil:
            pairs = [
                (millimeters(0, -0.6), millimeters(-1, -0.2)),
                (millimeters(0, -0.6), millimeters(-1, -1)),
                (millimeters(-2, -0.6), millimeters(-1, -0.2)),
                (millimeters(-2, -0.6), millimeters(-1, -1)),
            ]
        case "not_connected", "not-connected", "notconnected":
            pairs = [
                (millimeters(-0.4, -1), millimeters(-1, -0.2)),
                (millimeters(-0.4, -0.2), millimeters(-1, -1)),
            ]
        default:
            return []
        }

        return pairs.enumerated().map { index, pair in
            HorizontalSegment(
                id: "\(id)/\(index)",
                from: pinLocalPoint(pair.0, position: position, orientation: orientation),
                to: pinLocalPoint(pair.1, position: position, orientation: orientation),
                width: 0,
                layer: nil
            )
        }
    }

    fileprivate static func pinConnectorSegments(
        id: String,
        position: HorizontalPoint,
        orientation: String,
        connectorStyle: String?
    ) -> [HorizontalSegment] {
        switch connectorStyle?.lowercased() {
        case "box":
            let half = millimeters(0.25, 0.25)
            let corners = [
                HorizontalPoint(x: -half.x, y: -half.y),
                HorizontalPoint(x: half.x, y: -half.y),
                HorizontalPoint(x: half.x, y: half.y),
                HorizontalPoint(x: -half.x, y: half.y),
            ].map { pinLocalPoint($0, position: position, orientation: orientation) }
            return zip(corners.indices, corners).map { index, from in
                HorizontalSegment(
                    id: "\(id)/box/\(index)",
                    from: from,
                    to: corners[(index + 1) % corners.count],
                    width: 0,
                    layer: nil
                )
            }
        case "nc", "not_connected", "not-connected", "notconnected":
            let a = millimeters(0.25, 0.25)
            let b = millimeters(-0.25, 0.25)
            return [
                HorizontalSegment(
                    id: "\(id)/nc/0",
                    from: pinLocalPoint(HorizontalPoint(x: -a.x, y: -a.y), position: position, orientation: orientation),
                    to: pinLocalPoint(a, position: position, orientation: orientation),
                    width: 0,
                    layer: nil
                ),
                HorizontalSegment(
                    id: "\(id)/nc/1",
                    from: pinLocalPoint(HorizontalPoint(x: -b.x, y: -b.y), position: position, orientation: orientation),
                    to: pinLocalPoint(b, position: position, orientation: orientation),
                    width: 0,
                    layer: nil
                ),
            ]
        default:
            return []
        }
    }

    fileprivate static func pinConnectorText(
        id: String,
        position: HorizontalPoint,
        orientation: String,
        connectorStyle: String?
    ) -> HorizontalText? {
        switch connectorStyle?.lowercased() {
        case "nc", "not_connected", "not-connected", "notconnected":
            return HorizontalText(
                id: id,
                text: "NC",
                position: pinLocalPoint(millimeters(0.25, 0), position: position, orientation: orientation),
                size: 1_500_000,
                layer: nil,
                angle: angle(forOrientation: orientation),
                origin: .center
            )
        default:
            return nil
        }
    }

    private static func pinLocalPoint(
        _ local: HorizontalPoint,
        position: HorizontalPoint,
        orientation: String
    ) -> HorizontalPoint {
        let transformed: HorizontalPoint
        switch orientation {
        case "left":
            transformed = HorizontalPoint(x: -local.x, y: local.y)
        case "up":
            transformed = HorizontalPoint(x: -local.y, y: local.x)
        case "down":
            transformed = HorizontalPoint(x: -local.y, y: -local.x)
        default:
            transformed = local
        }
        return position + transformed
    }

    private static func millimeters(_ x: Double, _ y: Double) -> HorizontalPoint {
        HorizontalPoint(x: x * 1_000_000, y: y * 1_000_000)
    }

    private static func parseNetLabels(
        from map: [String: JSONDictionary],
        sheetID: String,
        junctions: [String: HorizontalPoint],
        nets: [String: SchematicNetInfo],
        sheetRefs: [String: [String: [Int]]]
    ) -> [HorizontalSchematicNetLabel] {
        map.inKeyOrder.compactMap { id, item in
            guard let junctionID = item.string("junction"),
                  let position = junctions[junctionID] else {
                return nil
            }

            let netID = item.string("last_net").map(normalizedID)
            let net = netID.flatMap { nets[$0] }
            let netName = net?.name ?? item.string("last_net")?.prefix(8).description ?? ""
            var labelText = netName
            if labelText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                labelText = "? plz fix"
            }
            if item.bool("show_port") == true, let net, net.isPort {
                labelText = "\(portPrefix(for: net.portDirection)): \(labelText)"
            }

            let references = sheetRefs[sheetID]?[id] ?? []
            if item.bool("offsheet_refs") ?? true, !references.isEmpty {
                labelText += " [\(references.map(String.init).joined(separator: ","))]"
            }

            return HorizontalSchematicNetLabel(
                id: id,
                text: labelText,
                position: position,
                size: item.double("size") ?? 1_000_000,
                orientation: item.string("orientation") ?? "right",
                netID: netID,
                junctionID: junctionID,
                showsPort: item.bool("show_port") ?? false,
                showsOffsheetRefs: item.bool("offsheet_refs") ?? true
            )
        }
    }

    private static func netLabelSheetReferences(from sheets: [String: JSONDictionary]) -> [String: [String: [Int]]] {
        var labelsByNet = [String: [(sheetID: String, labelID: String, sheetIndex: Int)]]()

        for (sheetID, sheet) in sheets.inKeyOrder {
            let sheetIndex = sheet.int("index") ?? 0
            for (labelID, label) in sheet.dictionaryMap("net_labels").inKeyOrder {
                guard let netID = label.string("last_net").map(normalizedID) else {
                    continue
                }
                labelsByNet[netID, default: []].append((sheetID: sheetID, labelID: labelID, sheetIndex: sheetIndex))
            }
        }

        var references = [String: [String: [Int]]]()
        for labels in labelsByNet.values where labels.count > 1 {
            for label in labels {
                let otherSheets = Set(labels.compactMap { other -> Int? in
                    guard other.sheetID != label.sheetID else {
                        return nil
                    }
                    return other.sheetIndex
                })
                guard !otherSheets.isEmpty else {
                    continue
                }
                references[label.sheetID, default: [:]][label.labelID] = otherSheets.sorted()
            }
        }
        return references
    }

    private static func portPrefix(for direction: String) -> String {
        switch direction {
        case "input":
            return "IN"
        case "output":
            return "OUT"
        case "open_collector":
            return "OC"
        case "power_input":
            return "PIN"
        case "power_output":
            return "POUT"
        case "passive":
            return "PASV"
        case "not_connected":
            return "NC"
        default:
            return "BIDI"
        }
    }

    private static func parseNetTies(
        from map: [String: JSONDictionary],
        junctions: [String: HorizontalPoint],
        netTies: [String: SchematicNetTieInfo]
    ) -> [HorizontalSchematicNetTie] {
        map.inKeyOrder.compactMap { id, item in
            guard let fromID = item.string("from"),
                  let toID = item.string("to"),
                  let from = junctions[fromID],
                  let to = junctions[toID] else {
                return nil
            }

            let netTieID = item.string("net_tie").map(normalizedID)
            let info = netTieID.flatMap { netTies[$0] }
            let primaryName = displayNetTieName(info?.primaryName)
            let secondaryName = displayNetTieName(info?.secondaryName)

            return HorizontalSchematicNetTie(
                id: id,
                from: from,
                to: to,
                label: "\(primaryName)\n\(secondaryName)",
                netIDs: Set([info?.primaryID, info?.secondaryID].compactMap(\.self))
            )
        }
    }

    private static func schematicEndpointPoint(
        _ endpoint: JSONDictionary?,
        junctions: [String: HorizontalPoint],
        symbolPositions: [String: HorizontalPoint],
        symbolPinPositions: [String: HorizontalPoint],
        busRipperPositions: [String: HorizontalPoint],
        blockPortPositions: [String: HorizontalPoint]
    ) -> HorizontalPoint? {
        guard let endpoint else {
            return nil
        }

        if let junctionID = endpoint.string("junc") {
            return junctions[junctionID]
        }

        if let pin = endpoint.string("pin") {
            if let position = symbolPinPositions[normalizedUUIDPath(pin)] {
                return position
            }

            let symbolID = pin.split(separator: "/").first.map(String.init)
            if let symbolID {
                return symbolPositions[symbolID]
            }
        }

        if let busRipperID = endpoint.string("bus_ripper") {
            return busRipperPositions[normalizedID(busRipperID)]
        }

        if let portPath = endpoint.string("port") {
            return blockPortPositions[normalizedUUIDPath(portPath)]
        }

        return nil
    }

    /// The parametric tables a project's parts are formatted through: the
    /// project pool's own `tables.json`, then those of the pools it draws
    /// from, the project's winning (`PoolParametric`).
    static func parametricTables(projectPoolURL: URL) -> [HorizontalParametricTable] {
        HorizontalPoolParametricTables.load(poolURLs: HorizontalPoolLibrary.editorPoolURLs(forPoolRoot: projectPoolURL).reversed())
    }

    private static func parseBlockInfo(from blockURL: URL, poolURL: URL?) throws -> SchematicBlockInfo {
        let json = try JSONHelper.loadDictionary(from: blockURL)
        var packageCache = [String: JSONDictionary]()
        var partDetailsCache = [String: PartDetails]()
        var missingPartDetails = Set<String>()
        var entityGateCache = [String: [String: (suffix: String, symbolID: String?)]]()
        var symbolsByUnitIDCache = [String: [String]]()
        var didLoadSymbolsByUnitID = false
        // The parametric tables a custom value's ${p:…} formats through, read
        // only once a part names a table.
        var parametricTables: [HorizontalParametricTable]?
        let components = json.dictionaryMap("components").reduce(into: [String: SchematicComponentInfo]()) { result, item in
            let componentID = normalizedID(item.key)
            let entityID = item.value.string("entity").map(normalizedID)
            let partID = item.value.string("part").map(normalizedID)
            let gateInfo = entityID.flatMap {
                loadEntityGateInfo(
                    $0,
                    poolURL: poolURL,
                    symbolsByUnitIDCache: &symbolsByUnitIDCache,
                    didLoadSymbolsByUnitID: &didLoadSymbolsByUnitID,
                    entityGateCache: &entityGateCache
                )
            } ?? [:]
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
            let componentValue = partDetails?.value ?? item.value.string("value") ?? ""
            if partDetails?.parametricValues["table"] != nil, parametricTables == nil {
                parametricTables = poolURL.map(Self.parametricTables(projectPoolURL:)) ?? []
            }
            let altPins = item.value.dictionaryMap("alt_pins").reduce(into: [String: SchematicAltPinInfo]()) { result, item in
                result[normalizedUUIDPath(item.key)] = SchematicAltPinInfo(
                    pinNames: (item.value["pin_names"] as? [String] ?? []).map(normalizedID),
                    usePrimaryName: item.value.bool("use_primary_name") ?? false,
                    useCustomName: item.value.bool("use_custom_name") ?? false,
                    customName: item.value.string("custom_name") ?? "",
                    customDirection: item.value.string("custom_direction") ?? "bidirectional"
                )
            }
            let connections = parseConnectionStates(from: item.value.dictionaryMap("connections"))
            result[normalizedID(item.key)] = SchematicComponentInfo(
                refdes: item.value.string("refdes") ?? "",
                value: componentValue,
                partID: partID,
                noPopulate: item.value.bool("nopopulate") ?? false,
                gateSuffixes: Dictionary(uniqueKeysWithValues: gateInfo.map { gateID, info in
                    (gateID, info.suffix)
                }),
                gateSymbolIDs: Dictionary(uniqueKeysWithValues: gateInfo.compactMap { gateID, info in
                    info.symbolID.map { (gateID, $0) }
                }),
                altPins: altPins,
                connections: connections,
                details: HorizontalComponentDetails(
                    componentID: componentID,
                    refdes: item.value.string("refdes") ?? "",
                    value: componentValue,
                    partID: partID,
                    noPopulate: item.value.bool("nopopulate") ?? false,
                    mpn: partDetails?.mpn,
                    manufacturer: partDetails?.manufacturer,
                    packageName: partDetails?.packageName,
                    description: partDetails?.description,
                    datasheet: partDetails?.datasheet,
                    parametricValues: partDetails?.parametricValues ?? [:],
                    parametricFields: HorizontalSymbolCustomValue.parametricFields(
                        partDetails?.parametricValues ?? [:], tables: parametricTables ?? []
                    ),
                    partMissing: partID != nil && partDetails == nil,
                    excludeFromBOM: partDetails?.part.excludeFromBOM ?? false,
                    excludeFromPnP: partDetails?.part.excludeFromPnP ?? false
                )
            )
        }
        let netClasses = parseNetClasses(from: json.dictionaryMap("net_classes"))
        let netClassNames = Dictionary(uniqueKeysWithValues: netClasses.map { (normalizedID($0.id), $0.name) })
        let nets = json.dictionaryMap("nets").reduce(into: [String: SchematicNetInfo]()) { result, item in
            let name = item.value.string("name") ?? String(item.key.prefix(8))
            let netClassID = item.value.string("net_class").map(normalizedID)
            result[normalizedID(item.key)] = SchematicNetInfo(
                name: name,
                netClassName: netClassID.flatMap { netClassNames[$0] },
                isPower: item.value.bool("is_power") ?? false,
                isPort: item.value.bool("is_port") ?? false,
                portDirection: item.value.string("port_direction") ?? "bidirectional",
                powerSymbolStyle: item.value.string("power_symbol_style") ?? "gnd",
                powerSymbolNameVisible: item.value.bool("power_symbol_name_visible") ?? true
            )
        }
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
                powerSymbolStyle: item.value.string("power_symbol_style"),
                powerSymbolNameVisible: item.value.bool("power_symbol_name_visible") ?? true
            )
        }
        // A pair's nets are drawn in the Diff Pair colour, as Horizon draws them.
        HorizontalDiffpairs.annotate(&netDetails, nets: json.dictionaryMap("nets"))
        let buses = json.dictionaryMap("buses").reduce(into: [String: SchematicBusInfo]()) { result, item in
            let members = item.value.dictionaryMap("members").reduce(into: [String: SchematicBusMemberInfo]()) { result, item in
                result[normalizedID(item.key)] = SchematicBusMemberInfo(
                    name: item.value.string("name") ?? String(item.key.prefix(8)),
                    netID: item.value.string("net").map(normalizedID)
                )
            }
            result[normalizedID(item.key)] = SchematicBusInfo(
                name: item.value.string("name") ?? String(item.key.prefix(8)),
                members: members
            )
        }
        let blockInstances = json.dictionaryMap("block_instances").reduce(into: [String: SchematicBlockInstanceInfo]()) { result, item in
            guard let blockID = item.value.string("block") else {
                return
            }
            let connections = parseConnectionStates(from: item.value.dictionaryMap("connections"))
            result[normalizedID(item.key)] = SchematicBlockInstanceInfo(
                blockID: normalizedID(blockID),
                refdes: item.value.string("refdes") ?? String(item.key.prefix(8)),
                connections: connections
            )
        }
        let netTies = json.dictionaryMap("net_ties").reduce(into: [String: SchematicNetTieInfo]()) { result, item in
            let primaryID = item.value.string("net_primary").map(normalizedID)
            let secondaryID = item.value.string("net_secondary").map(normalizedID)
            result[normalizedID(item.key)] = SchematicNetTieInfo(
                primaryID: primaryID,
                secondaryID: secondaryID,
                primaryName: primaryID.flatMap { nets[$0]?.name } ?? primaryID.map { String($0.prefix(8)) } ?? "",
                secondaryName: secondaryID.flatMap { nets[$0]?.name } ?? secondaryID.map { String($0.prefix(8)) } ?? ""
            )
        }
        let projectMeta = (json.dictionary("project_meta") ?? [:]).reduce(into: [String: String]()) { result, item in
            if let value = item.value as? String {
                result[item.key] = value
            }
        }
        return SchematicBlockInfo(
            connectivityJSON: json,
            components: components,
            nets: nets,
            buses: buses,
            blockInstances: blockInstances,
            netTies: netTies,
            netClasses: netClasses,
            netDetails: netDetails,
            projectMeta: projectMeta
        )
    }

    private static func schematicPlaceableObjects(
        componentInfo: [String: SchematicComponentInfo]
    ) -> [HorizontalUnplacedObject] {
        let objects = componentInfo.flatMap { componentID, component -> [HorizontalUnplacedObject] in
            let normalizedComponentID = normalizedID(componentID)
            let baseRefdes = nonEmpty(component.refdes)
                ?? component.details?.displayLabel
                ?? String(componentID.prefix(8))

            if component.gateSuffixes.isEmpty {
                return [
                    HorizontalUnplacedObject(
                        id: normalizedComponentID,
                    label: baseRefdes,
                    subtitle: "Symbol",
                    componentID: normalizedComponentID,
                    gateID: nil,
                    symbolID: component.gateSymbolIDs.values.sorted {
                        $0.localizedStandardCompare($1) == .orderedAscending
                    }.first,
                    details: component.details
                )
            ]
            }

            return component.gateSuffixes.map { gateID, suffix in
                let normalizedGateID = normalizedID(gateID)
                return HorizontalUnplacedObject(
                    id: "\(normalizedComponentID)/\(normalizedGateID)",
                    label: "\(baseRefdes)\(suffix)",
                    subtitle: "Symbol",
                    componentID: normalizedComponentID,
                    gateID: normalizedGateID,
                    symbolID: component.gateSymbolIDs[normalizedGateID],
                    details: component.details
                )
            }
        }

        return objects.sorted { lhs, rhs in
            lhs.label.localizedStandardCompare(rhs.label) == .orderedAscending
        }
    }

    private static func unplacedSchematicObjects(
        placeableObjects: [HorizontalUnplacedObject],
        sheets: [HorizontalSchematicSheet]
    ) -> [HorizontalUnplacedObject] {
        var placedGates = Set<String>()
        var placedComponents = Set<String>()
        for sheet in sheets {
            for symbol in sheet.symbols {
                guard let componentID = symbol.componentID.map(normalizedID) else {
                    continue
                }
                placedComponents.insert(componentID)
                if let gateID = symbol.gateID.map(normalizedID) {
                    placedGates.insert("\(componentID)/\(gateID)")
                }
            }
        }

        let objects = placeableObjects.filter { object in
            guard let componentID = object.componentID.map(normalizedID) else {
                return true
            }
            if let gateID = object.gateID.map(normalizedID) {
                return !placedGates.contains("\(componentID)/\(gateID)")
            }
            return !placedComponents.contains(componentID)
        }

        return objects.sorted { lhs, rhs in
            lhs.label.localizedStandardCompare(rhs.label) == .orderedAscending
        }
    }

    private static func loadEntityGateInfo(
        _ entityID: String,
        poolURL: URL?,
        symbolsByUnitIDCache: inout [String: [String]],
        didLoadSymbolsByUnitID: inout Bool,
        entityGateCache: inout [String: [String: (suffix: String, symbolID: String?)]]
    ) -> [String: (suffix: String, symbolID: String?)] {
        guard let poolURL else {
            return [:]
        }

        let entityID = normalizedID(entityID)
        if let cached = entityGateCache[entityID] {
            return cached
        }

        let entityURL = poolURL
            .appendingPathComponent("entities")
            .appendingPathComponent("cache")
            .appendingPathComponent("\(entityID).json")
        guard let resolvedURL = existingFileURL(entityURL) ?? HorizontalProjectPoolIndex.url(.entity, entityID, poolURL: poolURL),
              let entityJSON = try? JSONHelper.loadDictionary(from: resolvedURL) else {
            entityGateCache[entityID] = [:]
            return [:]
        }

        if !didLoadSymbolsByUnitID {
            symbolsByUnitIDCache = BoardLoadTimer.measure("schematic block: load symbol unit index") {
                loadSymbolIDsByUnitID(poolURL: poolURL)
            }
            didLoadSymbolsByUnitID = true
        }
        let gateInfo = entityJSON.dictionaryMap("gates").reduce(into: [String: (suffix: String, symbolID: String?)]()) { result, item in
            let unitID = item.value.string("unit").map(normalizedID)
            result[normalizedID(item.key)] = (
                suffix: item.value.string("suffix") ?? "",
                symbolID: unitID.flatMap { symbolsByUnitIDCache[$0]?.first }
            )
        }
        entityGateCache[entityID] = gateInfo
        return gateInfo
    }

    private static func loadSymbolIDsByUnitID(poolURL: URL) -> [String: [String]] {
        let symbolsURL = poolURL
            .appendingPathComponent("symbols")
            .appendingPathComponent("cache")
        let cachedURLs = (try? FileManager.default.contentsOfDirectory(
            at: symbolsURL,
            includingPropertiesForKeys: nil
        )) ?? []
        // The project's own symbols after the cache's, so a uuid in both is
        // the cache's.
        let localURLs = HorizontalProjectPoolIndex.items(.symbol, poolURL: poolURL).values.sorted { $0.path < $1.path }

        var result = [String: [String]]()
        var seen = Set<String>()
        for url in cachedURLs + localURLs where url.pathExtension.lowercased() == "json" {
            guard let symbolJSON = try? JSONHelper.loadDictionary(from: url),
                  let unitID = symbolJSON.string("unit").map(normalizedID) else {
                continue
            }
            let symbolID = normalizedID(symbolJSON.string("uuid") ?? url.deletingPathExtension().lastPathComponent)
            guard seen.insert(symbolID).inserted else {
                continue
            }
            result[unitID, default: []].append(symbolID)
        }

        for unitID in result.keys {
            result[unitID]?.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        return result
    }

    private static func parseConnectionStates(from map: [String: JSONDictionary]) -> [String: SchematicConnectionState] {
        map.reduce(into: [String: SchematicConnectionState]()) { result, connection in
            if let netID = connection.value.string("net").map(normalizedID) {
                result[normalizedUUIDPath(connection.key)] = .connected(netID)
            } else {
                result[normalizedUUIDPath(connection.key)] = .notConnected
            }
        }
    }

    private static func loadSymbol(
        _ symbolID: String,
        poolURL: URL,
        cache: inout [String: JSONDictionary]
    ) -> JSONDictionary? {
        let symbolID = normalizedID(symbolID)
        if let cached = cache[symbolID] {
            return cached
        }

        let symbolURL = poolURL
            .appendingPathComponent("symbols")
            .appendingPathComponent("cache")
            .appendingPathComponent("\(symbolID).json")

        guard let resolvedURL = existingFileURL(symbolURL) ?? HorizontalProjectPoolIndex.url(.symbol, symbolID, poolURL: poolURL),
              let symbolJSON = try? JSONHelper.loadDictionary(from: resolvedURL) else {
            return nil
        }

        cache[symbolID] = symbolJSON
        return symbolJSON
    }

    private static func loadFrame(
        _ frameID: String,
        poolURL: URL,
        cache: inout [String: JSONDictionary]
    ) -> JSONDictionary? {
        let frameID = normalizedID(frameID)
        if let cached = cache[frameID] {
            return cached
        }

        guard let resolvedURL = existingFileURL(frameURL(frameID, poolURL: poolURL))
                ?? HorizontalProjectPoolIndex.url(.frame, frameID, poolURL: poolURL),
              let frameJSON = try? JSONHelper.loadDictionary(from: resolvedURL) else {
            return nil
        }

        cache[frameID] = frameJSON
        return frameJSON
    }

    private static func loadUnit(
        _ unitID: String,
        poolURL: URL,
        cache: inout [String: JSONDictionary]
    ) -> JSONDictionary? {
        let unitID = normalizedID(unitID)
        if let cached = cache[unitID] {
            return cached
        }

        let unitURL = poolURL
            .appendingPathComponent("units")
            .appendingPathComponent("cache")
            .appendingPathComponent("\(unitID).json")

        guard let resolvedURL = existingFileURL(unitURL) ?? HorizontalProjectPoolIndex.url(.unit, unitID, poolURL: poolURL),
              let unitJSON = try? JSONHelper.loadDictionary(from: resolvedURL) else {
            return nil
        }

        cache[unitID] = unitJSON
        return unitJSON
    }

    private static func loadUnitPinInfos(
        _ unitID: String,
        poolURL: URL,
        unitCache: inout [String: JSONDictionary],
        unitPinInfoCache: inout [String: [String: SchematicUnitPinInfo]]
    ) -> [String: SchematicUnitPinInfo] {
        let unitID = normalizedID(unitID)
        if let cached = unitPinInfoCache[unitID] {
            return cached
        }

        guard let unitJSON = loadUnit(unitID, poolURL: poolURL, cache: &unitCache) else {
            unitPinInfoCache[unitID] = [:]
            return [:]
        }

        let pins = unitJSON.dictionaryMap("pins").reduce(into: [String: SchematicUnitPinInfo]()) { result, item in
            let pinID = normalizedID(item.key)
            let pin = item.value
            result[pinID] = SchematicUnitPinInfo(
                primaryName: pin.string("primary_name") ?? "",
                primaryDirection: pin.string("direction") ?? "bidirectional",
                alternateNames: alternatePinNames(from: pin),
                alternateNameOptions: alternatePinNameOptions(from: pin)
            )
        }
        unitPinInfoCache[unitID] = pins
        return pins
    }

    private static func loadPartInfo(
        _ partID: String,
        poolURL: URL,
        partCache: inout [String: SchematicPartInfo],
        packageCache: inout [String: JSONDictionary]
    ) -> SchematicPartInfo? {
        let partID = normalizedID(partID)
        if let cached = partCache[partID] {
            return cached
        }

        let partURL = poolURL
            .appendingPathComponent("parts")
            .appendingPathComponent("cache")
            .appendingPathComponent("\(partID).json")

        guard let resolvedURL = existingFileURL(partURL) ?? HorizontalProjectPoolIndex.url(.part, partID, poolURL: poolURL),
              let partJSON = try? JSONHelper.loadDictionary(from: resolvedURL) else {
            return nil
        }

        let baseInfo = partJSON.string("base").flatMap { baseID in
            loadPartInfo(
                baseID,
                poolURL: poolURL,
                partCache: &partCache,
                packageCache: &packageCache
            )
        }

        let packageID = baseInfo == nil ? partJSON.string("package").map(normalizedID) : nil
        let padNamesByID = packageID
            .flatMap { loadPackage($0, poolURL: poolURL, cache: &packageCache) }?
            .dictionaryMap("pads")
            .reduce(into: [String: String]()) { result, item in
                result[normalizedID(item.key)] = item.value.string("name") ?? ""
            } ?? [:]

        var padNamesByGatePin = baseInfo?.padNamesByGatePin ?? [:]
        if baseInfo == nil {
            partJSON.dictionaryMap("pad_map").forEach { item in
                guard let gateID = item.value.string("gate"),
                      let pinID = item.value.string("pin") else {
                    return
                }

                let padName = padNamesByID[normalizedID(item.key)] ?? String(item.key.prefix(8))
                let gatePinPath = normalizedUUIDPath("\(gateID)/\(pinID)")
                padNamesByGatePin[gatePinPath, default: []].append(padName)
            }
        }
        let partInfo = SchematicPartInfo(
            padNamesByGatePin: padNamesByGatePin,
            details: partDetails(
                from: partJSON,
                baseDetails: baseInfo?.details,
                poolURL: poolURL,
                packageCache: &packageCache
            )
        )
        partCache[partID] = partInfo
        return partInfo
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
        guard !missingDetails.contains(partID) else {
            return nil
        }

        let partURL = poolURL
            .appendingPathComponent("parts")
            .appendingPathComponent("cache")
            .appendingPathComponent("\(partID).json")

        guard let resolvedURL = existingFileURL(partURL) ?? HorizontalProjectPoolIndex.url(.part, partID, poolURL: poolURL),
              let partJSON = try? JSONHelper.loadDictionary(from: resolvedURL) else {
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

        let details = partDetails(from: partJSON, baseDetails: baseDetails, poolURL: poolURL, packageCache: &packageCache)
        detailsCache[partID] = details
        return details
    }

    private static func partDetails(
        from partJSON: JSONDictionary,
        baseDetails: PartDetails? = nil,
        poolURL: URL,
        packageCache: inout [String: JSONDictionary]
    ) -> PartDetails {
        let packageID = baseDetails == nil ? partJSON.string("package").map(normalizedID) : nil
        let packageName = packageID
            .flatMap { loadPackage($0, poolURL: poolURL, cache: &packageCache) }?
            .string("name")
            ?? baseDetails?.packageName
        let part = HorizontalPartRecord(json: partJSON).resolved(base: baseDetails?.part)

        return PartDetails(
            value: nonEmpty(part.displayValue),
            mpn: nonEmpty(part.mpn),
            manufacturer: nonEmpty(part.manufacturer),
            packageName: packageName,
            description: nonEmpty(part.description),
            datasheet: nonEmpty(part.datasheet),
            // Horizon never inherits parametric data.
            parametricValues: parseParametricValues(from: partJSON.dictionary("parametric")),
            part: part
        )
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

        let packageURL = poolURL
            .appendingPathComponent("packages")
            .appendingPathComponent("cache")
            .appendingPathComponent(packageID)
            .appendingPathComponent("package.json")

        let cachedURL = existingDirectoryURL(packageURL.deletingLastPathComponent())
            .flatMap { existingFileURL($0.appendingPathComponent("package.json")) }
        guard let resolvedURL = cachedURL ?? HorizontalProjectPoolIndex.url(.package, packageID, poolURL: poolURL),
              let packageJSON = try? JSONHelper.loadDictionary(from: resolvedURL) else {
            return nil
        }

        cache[packageID] = packageJSON
        return packageJSON
    }

    private static func pinInnerPoint(
        from position: HorizontalPoint,
        orientation: String?,
        length: Double
    ) -> HorizontalPoint {
        switch orientation {
        case "left":
            return HorizontalPoint(x: position.x + length, y: position.y)
        case "right":
            return HorizontalPoint(x: position.x - length, y: position.y)
        case "up":
            return HorizontalPoint(x: position.x, y: position.y - length)
        case "down":
            return HorizontalPoint(x: position.x, y: position.y + length)
        default:
            return position
        }
    }

    private static func angle(forOrientation orientation: String?) -> Int {
        switch orientation {
        case "left":
            return 32_768
        case "up":
            return 16_384
        case "down":
            return 49_152
        default:
            return 0
        }
    }

    private static func busRipperConnectorOffset(for orientation: String) -> HorizontalPoint {
        let direction: HorizontalPoint
        switch orientation {
        case "right":
            direction = HorizontalPoint(x: 1, y: -1)
        case "down":
            direction = HorizontalPoint(x: -1, y: -1)
        case "left":
            direction = HorizontalPoint(x: -1, y: 1)
        default:
            direction = HorizontalPoint(x: 1, y: 1)
        }
        return direction * 1_250_000
    }

    private static func netLabelBoundsPoints(for label: HorizontalSchematicNetLabel) -> [HorizontalPoint] {
        labelBoundsPoints(
            id: label.id,
            text: label.text,
            position: label.position,
            size: label.size,
            orientation: label.orientation
        )
    }

    private static func busLabelBoundsPoints(for label: HorizontalBusLabel) -> [HorizontalPoint] {
        labelBoundsPoints(
            id: label.id,
            text: label.text,
            position: label.position,
            size: label.size,
            orientation: label.orientation
        )
    }

    private static func labelBoundsPoints(
        id: String,
        text: String,
        position: HorizontalPoint,
        size: Double,
        orientation: String
    ) -> [HorizontalPoint] {
        let horizonText = HorizontalText(
            id: "\(id)/label-bounds",
            text: text,
            position: position + busLabelTextShift(size: size, orientation: orientation),
            size: size,
            layer: nil,
            angle: angle(forOrientation: orientation),
            origin: .center
        )
        return [position] + horizonText.renderBoundsPoints
    }

    private static func busLabelTextShift(size: Double, orientation: String) -> HorizontalPoint {
        switch orientation {
        case "left":
            return HorizontalPoint(x: -size, y: 0)
        case "up":
            return HorizontalPoint(x: 0, y: size)
        case "down":
            return HorizontalPoint(x: 0, y: -size)
        default:
            return HorizontalPoint(x: size, y: 0)
        }
    }

    private static func rotate(_ point: HorizontalPoint, angle: Int) -> HorizontalPoint {
        switch angle {
        case 16_384:
            return HorizontalPoint(x: -point.y, y: point.x)
        case 32_768:
            return HorizontalPoint(x: -point.x, y: -point.y)
        case 49_152:
            return HorizontalPoint(x: point.y, y: -point.x)
        default:
            return point
        }
    }

    private static func substituteBlockSymbolText(_ text: String, refdes: String, name: String) -> String {
        text
            .replacingOccurrences(of: "$REFDES", with: refdes)
            .replacingOccurrences(of: "$RD", with: refdes)
            .replacingOccurrences(of: "$NAME", with: name)
            .replacingOccurrences(of: "${refdes}", with: refdes)
            .replacingOccurrences(of: "${name}", with: name)
    }

    private static func displayNetTieName(_ name: String?) -> String {
        guard let name, !name.isEmpty else {
            return "unnamed net"
        }
        return name
    }

    private struct PolygonVertex {
        var type: String
        var position: HorizontalPoint
        var arcCenter: HorizontalPoint
        var arcReverse: Bool

        init?(_ json: JSONDictionary) {
            guard let position = json.point("position") else {
                return nil
            }

            self.type = json.string("type") ?? "line"
            self.position = position
            self.arcCenter = json.point("arc_center") ?? .zero
            self.arcReverse = json.bool("arc_reverse") ?? false
        }
    }

    private static func parsePolygonVertices(
        from rawVertices: [JSONDictionary],
        transform: (HorizontalPoint) -> HorizontalPoint = { $0 }
    ) -> [HorizontalPoint] {
        let vertices = rawVertices.compactMap(PolygonVertex.init)
        guard vertices.count >= 2 else {
            return vertices.map { transform($0.position) }
        }

        return vertices.enumerated().flatMap { index, vertex -> [HorizontalPoint] in
            guard vertex.type == "arc" else {
                return [transform(vertex.position)]
            }

            let next = vertices[(index + 1) % vertices.count]
            return arcPolyline(
                from: vertex.position,
                to: next.position,
                centerHint: vertex.arcCenter,
                reverse: vertex.arcReverse
            ).dropLast().map(transform)
        }
    }

    private static func arcPolyline(
        from start: HorizontalPoint,
        to end: HorizontalPoint,
        centerHint: HorizontalPoint,
        reverse: Bool = false,
        precision: Int = 32
    ) -> [HorizontalPoint] {
        guard precision > 1 else {
            return [start, end]
        }

        let center = projectOntoPerpendicularBisector(start, end, centerHint)
        var radius = distance(start, center)
        let endRadius = distance(end, center)
        guard radius > 0, endRadius > 0 else {
            return [start, end]
        }

        var startAngle = atan2(start.y - center.y, start.x - center.x)
        var endAngle = atan2(end.y - center.y, end.x - center.x)
        if startAngle < 0 {
            startAngle += Double.pi * 2
        }
        if endAngle < 0 {
            endAngle += Double.pi * 2
        }

        var delta = endAngle - startAngle
        if delta < 0 {
            delta += Double.pi * 2
        }
        if reverse {
            delta -= Double.pi * 2
        }

        let step = delta / Double(precision)
        let radiusStep = (endRadius - radius) / Double(precision)

        var points = [start]
        for stepIndex in 1..<precision {
            let angle = startAngle + step * Double(stepIndex)
            points.append(
                HorizontalPoint(
                    x: center.x + cos(angle) * radius,
                    y: center.y + sin(angle) * radius
                )
            )
            radius += radiusStep
        }
        points.append(end)
        return points
    }

    private static func projectOntoPerpendicularBisector(
        _ start: HorizontalPoint,
        _ end: HorizontalPoint,
        _ point: HorizontalPoint
    ) -> HorizontalPoint {
        let midpoint = HorizontalPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let delta = HorizontalPoint(x: end.x - start.x, y: end.y - start.y)
        let magnitudeSquared = delta.x * delta.x + delta.y * delta.y
        guard magnitudeSquared != 0 else {
            return point
        }

        let projectedDistance = (dot(delta, midpoint) - dot(delta, point)) / magnitudeSquared
        return HorizontalPoint(
            x: point.x + delta.x * projectedDistance,
            y: point.y + delta.y * projectedDistance
        )
    }

    private static func dot(_ lhs: HorizontalPoint, _ rhs: HorizontalPoint) -> Double {
        lhs.x * rhs.x + lhs.y * rhs.y
    }

    private static func distance(_ lhs: HorizontalPoint, _ rhs: HorizontalPoint) -> Double {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }

    private static func circleBounds(_ circle: HorizontalCircle) -> [HorizontalPoint] {
        [
            HorizontalPoint(x: circle.center.x - circle.radius, y: circle.center.y - circle.radius),
            HorizontalPoint(x: circle.center.x + circle.radius, y: circle.center.y + circle.radius),
        ]
    }

    fileprivate static func normalizedID(_ id: String) -> String {
        id.lowercased()
    }

    private static func pointKey(_ point: HorizontalPoint) -> String {
        "\(Int64(point.x.rounded())):\(Int64(point.y.rounded()))"
    }

    fileprivate static func normalizedUUIDPath(_ path: String) -> String {
        path.split(separator: "/").map { normalizedID(String($0)) }.joined(separator: "/")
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

    private static func existingDirectoryURL(_ url: URL) -> URL? {
        var isDirectory = ObjCBool(false)
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return url
        }

        let directory = url.deletingLastPathComponent()
        let filename = url.lastPathComponent
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        return children.first {
            var isDirectory = ObjCBool(false)
            return FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDirectory)
                && isDirectory.boolValue
                && $0.lastPathComponent.caseInsensitiveCompare(filename) == .orderedSame
        }
    }
}

// MARK: - Pool previews

/// A pool symbol or frame drawn on its own — what the library browser's
/// preview shows. Coordinates are the item's own (a frame's origin is its
/// bottom-left corner), already run through the requested placement so a
/// symbol preview can show its per-orientation text placements.
struct HorizontalSymbolPreviewArtwork {
    var lines: [HorizontalSegment] = []
    var pins: [HorizontalSegment] = []
    var pinCircles: [HorizontalCircle] = []
    var polygons: [HorizontalPolygon] = []
    var texts: [HorizontalText] = []

    var points: [HorizontalPoint] {
        var result = [HorizontalPoint]()
        for segment in lines {
            result.append(segment.from)
            result.append(segment.to)
        }
        for segment in pins {
            result.append(segment.from)
            result.append(segment.to)
        }
        for circle in pinCircles {
            result.append(HorizontalPoint(x: circle.center.x - circle.radius, y: circle.center.y - circle.radius))
            result.append(HorizontalPoint(x: circle.center.x + circle.radius, y: circle.center.y + circle.radius))
        }
        for polygon in polygons {
            result.append(contentsOf: polygon.vertices)
        }
        for text in texts {
            result.append(contentsOf: text.renderBoundsPoints)
        }
        return result
    }
}

extension HorizontalSchematic {
    /// One pool symbol on its own, placed by `transform` (identity draws it as
    /// authored). Pin names come from `unitJSON`, the symbol's unit as the
    /// library browser resolved it — a base pool keeps its units in flat
    /// directories the project-pool loaders never look in. No component, so
    /// `$REFDES`-style texts keep their placeholders.
    static func symbolPreviewArtwork(
        symbolJSON: JSONDictionary,
        unitJSON: JSONDictionary?,
        poolURL: URL,
        transform: HorizontalPlacementTransform = .identity
    ) -> HorizontalSymbolPreviewArtwork {
        let resource = schematicSymbolResource(from: symbolJSON)
        var unitCache = [String: JSONDictionary]()
        if let unitID = resource.unitID.map(normalizedID), let unitJSON {
            unitCache[unitID] = unitJSON
        }
        var unitPinInfoCache = [String: [String: SchematicUnitPinInfo]]()
        var partCache = [String: SchematicPartInfo]()
        var packageCache = [String: JSONDictionary]()
        let artwork = parseSingleSymbolArtwork(
            symbolInstanceID: "preview",
            symbolItem: [:],
            symbolResource: resource,
            symbolTransform: transform,
            sheetTextsByID: [:],
            component: nil,
            poolURL: poolURL,
            unitCache: &unitCache,
            unitPinInfoCache: &unitPinInfoCache,
            partCache: &partCache,
            packageCache: &packageCache
        )
        return HorizontalSymbolPreviewArtwork(
            lines: artwork.lines,
            pins: artwork.pins,
            pinCircles: artwork.pinCircles,
            polygons: artwork.polygons,
            texts: artwork.texts
        )
    }

    /// One pool frame on its own: its artwork plus the page border, with the
    /// title-block placeholders left unsubstituted.
    static func framePreviewArtwork(frameJSON: JSONDictionary) -> HorizontalSymbolPreviewArtwork {
        let artwork = frameArtwork(from: frameJSON, substitutions: [:])
        return HorizontalSymbolPreviewArtwork(
            lines: artwork.lines,
            polygons: artwork.polygons,
            texts: artwork.texts
        )
    }
}

/// One or more symbol-editor pins baked on their own.
struct HorizontalSymbolEditorPinArtwork {
    var pins: [HorizontalSegment] = []
    var circles: [HorizontalCircle] = []
    var texts: [HorizontalText] = []
}

extension HorizontalSchematic {
    /// The artwork of `pins` as the symbol editor shows them: at their stored
    /// positions (identity transform), named from the context's unit in the
    /// chosen display mode, pads as "$PAD", and — when the editor asks for
    /// hidden names — the name / pad texts hidden pins would otherwise omit,
    /// under `pin-name-hidden` / `pin-pad-hidden` ids so they draw greyed.
    static func symbolEditorPinArtwork(
        pins: [HorizontalSymbolPin],
        context: HorizontalSymbolEditorContext
    ) -> HorizontalSymbolEditorPinArtwork {
        var unitCache = [String: JSONDictionary]()
        if let unitID = context.unitID.map(normalizedID), let unitJSON = context.unitJSON?.dictionary {
            unitCache[unitID] = unitJSON
        }
        var unitPinInfoCache = [String: [String: SchematicUnitPinInfo]]()
        var partCache = [String: SchematicPartInfo]()
        var packageCache = [String: JSONDictionary]()
        let symbolItem: JSONDictionary = ["pin_display_mode": context.pinDisplayMode.schematicMode]

        func bake(_ map: [String: JSONDictionary]) -> (pins: [HorizontalSegment], circles: [HorizontalCircle], texts: [HorizontalText], pinPositions: [String: HorizontalPoint]) {
            parseSymbolPins(
                from: map,
                symbolInstanceID: context.symbolID,
                symbolItem: symbolItem,
                unitID: context.unitID,
                symbolTransform: context.view?.transform ?? .identity,
                component: nil,
                poolURL: context.poolURL,
                unitCache: &unitCache,
                unitPinInfoCache: &unitPinInfoCache,
                partCache: &partCache,
                packageCache: &packageCache,
                padPlaceholder: "$PAD"
            )
        }

        var pinMap = [String: JSONDictionary]()
        for pin in pins {
            pinMap[pin.id] = pin.json(original: nil)
        }
        let visible = bake(pinMap)
        var artwork = HorizontalSymbolEditorPinArtwork(pins: visible.pins, circles: visible.circles, texts: visible.texts)

        guard context.showsJunctionsAndHiddenNames else {
            return artwork
        }
        let hiddenPins = pins.filter { !$0.nameVisible || !$0.padVisible }
        guard !hiddenPins.isEmpty else {
            return artwork
        }
        var forcedMap = [String: JSONDictionary]()
        for pin in hiddenPins {
            var json = pin.json(original: nil)
            json["name_visible"] = true
            json["pad_visible"] = true
            forcedMap[pin.id] = json
        }
        let forced = bake(forcedMap)
        for text in forced.texts {
            guard let pinID = HorizontalSchematicSheet.editorPinID(forGeometryID: text.id),
                  let pin = hiddenPins.first(where: { $0.id.lowercased() == pinID }) else {
                continue
            }
            var hidden = text
            if text.id.contains("/pin-name/"), !pin.nameVisible {
                hidden.id = text.id.replacingOccurrences(of: "/pin-name/", with: "/pin-name-hidden/")
                artwork.texts.append(hidden)
            } else if text.id.contains("/pin-pad/"), !pin.padVisible {
                hidden.id = text.id.replacingOccurrences(of: "/pin-pad/", with: "/pin-pad-hidden/")
                artwork.texts.append(hidden)
            }
        }
        return artwork
    }
}

extension HorizontalSchematicSheet {
    /// The default way round for a power symbol of `style`: ground and
    /// earth hang down, dot and antenna stand up (upstream's `create_attached`).
    static func defaultPowerSymbolOrientation(forStyle style: String?) -> String {
        style == "dot" || style == "antenna" ? "up" : "down"
    }

    /// Redraws the power symbol `id` at its junction from its net's style
    /// and name, replacing whatever artwork it had.
    mutating func rebakePowerSymbol(id: String) {
        guard let symbol = powerSymbols.first(where: { $0.id == id }),
              let position = junctions[symbol.junctionID] else {
            return
        }
        let prefix = id + "/"
        powerSymbolLines.removeAll { $0.id.hasPrefix(prefix) }
        powerSymbolCircles.removeAll { $0.id.hasPrefix(prefix) }
        powerSymbolTexts.removeAll { $0.id.hasPrefix(prefix) }
        let detail = symbol.netID.flatMap { netDetails[$0] }
        let artwork = HorizontalSchematic.powerSymbolArtwork(
            id: id,
            position: position,
            style: detail?.powerSymbolStyle ?? "gnd",
            orientation: symbol.orientation,
            mirror: symbol.mirrored,
            nameVisible: detail?.powerSymbolNameVisible ?? true,
            name: detail?.name ?? symbol.netID?.prefix(8).description ?? "power",
            netID: symbol.netID
        )
        powerSymbolLines.append(contentsOf: artwork.lines)
        powerSymbolCircles.append(contentsOf: artwork.circles)
        powerSymbolTexts.append(contentsOf: artwork.texts)
    }
}

extension HorizontalSchematicSheet {
    /// A hash of everything the canvas draws and hit-tests. The canvas keeps
    /// the scenes of pages it has left; this tells it whether a page changed
    /// while it was away. Linear in the sheet, so it is taken on a page
    /// switch, never per frame.
    var renderFingerprint: Int {
        var hasher = Hasher()
        hasher.combine(id)
        hasher.combine(name)
        hasher.combine(junctions)
        hasher.combine(junctionNetIDs)
        hasher.combine(warningContext)
        hasher.combine(netDetails)
        hasher.combine(netLines)
        hasher.combine(drawingLines)
        hasher.combine(drawingArcs)
        hasher.combine(busLabels)
        hasher.combine(busRipperLines)
        hasher.combine(busRipperTexts)
        hasher.combine(blockSymbolLines)
        hasher.combine(blockSymbolPorts)
        hasher.combine(blockSymbolTexts)
        hasher.combine(netTies)
        hasher.combine(symbols)
        hasher.combine(symbolLines)
        hasher.combine(symbolPins)
        hasher.combine(symbolPinCircles)
        hasher.combine(symbolPolygons)
        hasher.combine(symbolTexts)
        hasher.combine(noPopulateMarks)
        hasher.combine(frameLines)
        hasher.combine(framePolygons)
        hasher.combine(frameTexts)
        hasher.combine(texts)
        hasher.combine(drawingPolygons)
        hasher.combine(editablePins)
        hasher.combine(netLabels)
        hasher.combine(powerSymbols)
        hasher.combine(powerSymbolLines)
        hasher.combine(powerSymbolCircles)
        hasher.combine(powerSymbolTexts)
        hasher.combine(unplacedObjects)
        hasher.combine(bounds.minX)
        hasher.combine(bounds.minY)
        hasher.combine(bounds.maxX)
        hasher.combine(bounds.maxY)
        return hasher.finalize()
    }

    /// Whether any of `netIDs` is drawn on this sheet: a wire, a pin, a
    /// label, a power symbol, a block port or a junction. Pass them
    /// lowercased; the model's net IDs are lowercased as they are parsed.
    func containsAnyNet(_ netIDs: Set<String>) -> Bool {
        guard !netIDs.isEmpty else {
            return false
        }
        func matches(_ netID: String?) -> Bool {
            guard let netID else {
                return false
            }
            return netIDs.contains(netID)
        }
        return netLines.contains { matches($0.netID) }
            || netLabels.contains { matches($0.netID) }
            || powerSymbols.contains { matches($0.netID) }
            || symbolPins.contains { matches($0.netID) }
            || blockSymbolPorts.contains { matches($0.netID) }
            || junctionNetIDs.values.contains { matches($0) }
    }

    /// Whether this sheet draws any of `componentIDs`: a symbol of one of
    /// their gates. Pass them lowercased.
    func containsAnyComponent(_ componentIDs: Set<String>) -> Bool {
        guard !componentIDs.isEmpty else {
            return false
        }
        return symbols.contains { symbol in
            (symbol.componentID ?? symbol.componentDetails?.componentID).map { componentIDs.contains($0.lowercased()) } ?? false
        }
    }
}

extension HorizontalSchematicSheet {
    /// A hash of what the board's netlist depends on: which components are
    /// on the sheet and what they are, where their pins connect, and the
    /// nets' identities. Moving a symbol or drawing a line to nowhere does
    /// not change it; placing a part, wiring a pin or renaming a net does.
    var netlistSignature: Int {
        var hasher = Hasher()
        for symbol in symbols.sorted(by: { $0.id < $1.id }) {
            hasher.combine(symbol.id)
            hasher.combine(symbol.componentID ?? "")
            hasher.combine(symbol.gateID ?? "")
        }
        for componentID in componentInfo.keys.sorted() {
            let component = componentInfo[componentID]!
            hasher.combine(componentID)
            hasher.combine(component.refdes)
            hasher.combine(component.value)
            hasher.combine(component.partID ?? "")
            hasher.combine(component.noPopulate)
            for path in component.connections.keys.sorted() {
                hasher.combine(path)
                hasher.combine(component.connections[path]?.netID ?? "")
            }
        }
        for record in addedComponents.sorted(by: { $0.id < $1.id }) {
            hasher.combine(record.id)
            hasher.combine(record.partID)
            hasher.combine(record.refdes)
        }
        for netID in netDetails.keys.sorted() {
            let detail = netDetails[netID]!
            hasher.combine(netID)
            hasher.combine(detail.name)
            hasher.combine(detail.netClassID ?? "")
            hasher.combine(detail.isPower)
        }
        return hasher.finalize()
    }
}

/// One of the block's power nets, for the power net editor.
struct HorizontalPowerNetSummary: Identifiable, Hashable {
    var id: String
    var name: String
    var style: String
    /// Something on a sheet is on the net (a wire, label, symbol or pin),
    /// so it cannot be deleted.
    var isInUse: Bool
}

extension HorizontalSchematicSheet {
    /// The ids of every net something on this sheet is on.
    var usedNetIDs: Set<String> {
        var used = Set<String>()
        for netID in junctionNetIDs.values {
            used.insert(HorizontalSchematic.normalizedID(netID))
        }
        for line in netLines {
            if let netID = line.netID { used.insert(HorizontalSchematic.normalizedID(netID)) }
        }
        for label in netLabels {
            if let netID = label.netID { used.insert(HorizontalSchematic.normalizedID(netID)) }
        }
        for symbol in powerSymbols {
            if let netID = symbol.netID { used.insert(HorizontalSchematic.normalizedID(netID)) }
        }
        for tie in netTies {
            for netID in tie.netIDs { used.insert(HorizontalSchematic.normalizedID(netID)) }
        }
        for component in componentInfo.values {
            for connection in component.connections.values {
                if let netID = connection.netID { used.insert(HorizontalSchematic.normalizedID(netID)) }
            }
        }
        return used
    }

    /// Redraws the connector mark at the end of a placed symbol's pin from
    /// the component's connection for it: the open box of an unconnected
    /// pin, the cross of a pin marked not connected, nothing once it is on
    /// a net. Baked at load, so it has to be redone when the connection
    /// changes.
    mutating func rebakePinConnector(symbolID rawSymbolID: String, pinID rawPinID: String) {
        let symbolID = HorizontalSchematic.normalizedID(rawSymbolID)
        let pinID = HorizontalSchematic.normalizedID(rawPinID)
        let stemID = "\(symbolID)/pin/\(pinID)"
        guard let stem = symbolPins.first(where: { HorizontalSchematic.normalizedID($0.id) == stemID }),
              let symbol = symbols.first(where: { HorizontalSchematic.normalizedID($0.id) == symbolID }) else {
            return
        }
        let connectorPrefix = "\(symbolID)/pin-connector/\(pinID)"
        let textPrefix = "\(symbolID)/pin-connector-text/\(pinID)"
        symbolPins.removeAll { HorizontalSchematic.normalizedID($0.id).hasPrefix(connectorPrefix) }
        symbolTexts.removeAll { HorizontalSchematic.normalizedID($0.id).hasPrefix(textPrefix) }

        // The stem runs from the connection point into the body; its
        // direction is the pin's orientation as `pinInnerPoint` lays it.
        let inward = stem.to - stem.from
        let orientation: String
        if abs(inward.x) >= abs(inward.y) {
            orientation = inward.x >= 0 ? "left" : "right"
        } else {
            orientation = inward.y >= 0 ? "down" : "up"
        }
        let component = symbol.componentID.flatMap { componentInfo[HorizontalSchematic.normalizedID($0)] }
        let gatePinPath = symbol.gateID.map { HorizontalSchematic.normalizedUUIDPath("\($0)/\(pinID)") }
        let style = HorizontalSchematic.symbolPinConnectorStyle(for: gatePinPath, component: component)
        let netID = gatePinPath.flatMap { component?.connections[$0]?.netID }
        symbolPins.append(contentsOf: HorizontalSchematic.pinConnectorSegments(
            id: connectorPrefix,
            position: stem.from,
            orientation: orientation,
            connectorStyle: style
        ).map { segment in
            var segment = segment
            segment.netID = netID
            return segment
        })
        if let text = HorizontalSchematic.pinConnectorText(
            id: textPrefix,
            position: stem.from,
            orientation: orientation,
            connectorStyle: style
        ) {
            symbolTexts.append(text)
        }
    }

    /// Horizon's `Schematic::disconnect_symbol`, for a symbol being deleted:
    /// its gate leaves every net and no-connect mark, so placed again it
    /// starts unconnected rather than on the nets it had (a part's other
    /// gates keep the component, and with it the connections). Each goes into
    /// `removedConnections` for the save to take out of the block. Upstream
    /// does this only when the sheet has wires — its erase sits inside the
    /// wire loop — which reads as an oversight, and isn't copied.
    mutating func disconnectGate(componentID: String, gateID: String) {
        let normalizedID = HorizontalSchematic.normalizedID
        let componentID = normalizedID(componentID)
        let prefix = normalizedID(gateID) + "/"
        guard var info = componentInfo[componentID] else {
            return
        }
        let paths = info.connections.keys.filter { HorizontalSchematic.normalizedUUIDPath($0).hasPrefix(prefix) }
        guard !paths.isEmpty else {
            return
        }
        for path in paths {
            info.connections.removeValue(forKey: path)
            removedConnections[componentID, default: []].insert(HorizontalSchematic.normalizedUUIDPath(path))
        }
        componentInfo[componentID] = info
    }

    /// Horizon's `Schematic::delete_net_line`: a pin leaves its net when the
    /// wire deleted was the last one ending on it, so it shows the open box
    /// of an unconnected pin again rather than staying on the net with
    /// nothing drawn to it. `netLinesBefore` is the sheet's wires before the
    /// delete.
    mutating func disconnectPinsLeftWithoutWires(netLinesBefore: [HorizontalSegment]) {
        let normalizedID = HorizontalSchematic.normalizedID
        let pointKey = HorizontalCanvasModeSupport.pointKey
        let remainingIDs = Set(netLines.map { normalizedID($0.id) })
        let removedLines = netLinesBefore.filter { !remainingIDs.contains(normalizedID($0.id)) }
        guard !removedLines.isEmpty else {
            return
        }

        // The placed pins, named "<symbol>/<pin>" as a wire's stored endpoint
        // names them, and by their connection points.
        var placedPins = Set<String>()
        var pinAtPoint = [String: String]()
        for segment in symbolPins {
            let parts = normalizedID(segment.id).split(separator: "/").map(String.init)
            guard parts.count >= 3, parts[1] == "pin" else {
                continue
            }
            let pin = "\(parts[0])/\(parts[2])"
            placedPins.insert(pin)
            if pinAtPoint[pointKey(segment.from)] == nil {
                pinAtPoint[pointKey(segment.from)] = pin
            }
        }
        var junctionPointByID = [String: String]()
        for (id, point) in junctions { junctionPointByID[normalizedID(id)] = pointKey(point) }
        func pin(at endpoint: HorizontalSchematicEndpoint?, point: HorizontalPoint) -> String? {
            switch endpoint {
            case .pin(let id):
                return normalizedID(id)
            case .junction(let id) where junctionPointByID[normalizedID(id)] != pointKey(point):
                // The junction it named went (a pin placed on the wire's end
                // took its place), so the end is where it is, as the writer
                // resolves it.
                return pinAtPoint[pointKey(point)]
            case nil:
                // A wire drawn since the last load has only coordinates.
                return pinAtPoint[pointKey(point)]
            default:
                return nil
            }
        }

        var pins = Set<String>()
        for line in removedLines {
            if let from = pin(at: line.schematicFrom, point: line.from) { pins.insert(from) }
            if let to = pin(at: line.schematicTo, point: line.to) { pins.insert(to) }
        }
        // A pin whose symbol went with the wire has nothing left to redraw.
        for pinRef in pins where placedPins.contains(pinRef) {
            let stillWired = netLines.contains {
                pin(at: $0.schematicFrom, point: $0.from) == pinRef || pin(at: $0.schematicTo, point: $0.to) == pinRef
            }
            let parts = pinRef.split(separator: "/").map(String.init)
            guard !stillWired,
                  parts.count == 2,
                  let symbol = symbols.first(where: { normalizedID($0.id) == parts[0] }),
                  let componentID = symbol.componentID.map(normalizedID),
                  let gateID = symbol.gateID.map(normalizedID) else {
                continue
            }
            let gatePinPath = HorizontalSchematic.normalizedUUIDPath("\(gateID)/\(parts[1])")
            guard componentInfo[componentID]?.connections[gatePinPath]?.netID != nil else {
                continue
            }
            componentInfo[componentID]?.connections.removeValue(forKey: gatePinPath)
            removedConnections[componentID, default: []].insert(gatePinPath)
            func isPinGeometry(_ id: String) -> Bool {
                schematicMetalSymbolID(forGeometryID: id) == parts[0]
                    && Self.editorPinID(forGeometryID: id) == parts[1]
            }
            for index in symbolPins.indices where isPinGeometry(symbolPins[index].id) {
                symbolPins[index].netID = nil
            }
            for index in symbolPinCircles.indices where isPinGeometry(symbolPinCircles[index].id) {
                symbolPinCircles[index].netID = nil
            }
            for index in symbolTexts.indices where isPinGeometry(symbolTexts[index].id) {
                symbolTexts[index].netID = nil
            }
            rebakePinConnector(symbolID: parts[0], pinID: parts[1])
        }
    }

    /// The gates this sheet draws, as "component/gate", lowercased: the
    /// pins an edit on this sheet can wire, and so the only connections in
    /// its copy of the block's components it can vouch for.
    var drawnGateKeys: Set<String> {
        Set(symbols.compactMap { symbol in
            guard let componentID = symbol.componentID, let gateID = symbol.gateID else {
                return nil
            }
            return HorizontalSchematic.normalizedID(componentID) + "/" + HorizontalSchematic.normalizedID(gateID)
        })
    }

    /// Takes `edited`'s connections for `gates` into this sheet's copy of
    /// the block's components. Every sheet carries all of them, and only the
    /// sheet a gate is drawn on wires its pins, so after an edit there the
    /// other sheets' copies of those gates are out of date until this runs.
    /// A gate this sheet draws itself is left alone.
    mutating func adoptConnections(of gates: Set<String>, from edited: HorizontalSchematicSheet) {
        var gatesByComponent = [String: Set<String>]()
        for key in gates.subtracting(drawnGateKeys) {
            let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            gatesByComponent[parts[0], default: []].insert(parts[1])
        }
        func gate(of path: String) -> String {
            HorizontalSchematic.normalizedID(path.split(separator: "/").first.map(String.init) ?? path)
        }
        for (componentID, gateIDs) in gatesByComponent {
            guard let info = edited.componentInfo[componentID] else { continue }
            guard var mine = componentInfo[componentID] else {
                componentInfo[componentID] = info
                continue
            }
            mine.connections = mine.connections.filter { !gateIDs.contains(gate(of: $0.key)) }
            for (path, state) in info.connections where gateIDs.contains(gate(of: path)) {
                mine.connections[path] = state
            }
            componentInfo[componentID] = mine
        }
    }
}

extension HorizontalSchematic {
    /// `sheet` in place of the sheet with its id, with the grid every sheet
    /// shares, and the other sheets' copies of the gates it draws (or drew)
    /// brought up to date, so none of them holds a connection the edit
    /// changed.
    mutating func replaceSheet(_ sheet: HorizontalSchematicSheet) {
        let previous = sheets.first { $0.id == sheet.id }
        let gates = sheet.drawnGateKeys.union(previous?.drawnGateKeys ?? [])
        for index in sheets.indices {
            sheets[index].grid = sheet.grid
            if sheets[index].id != sheet.id {
                sheets[index].adoptConnections(of: gates, from: sheet)
            }
        }
        guard let index = sheets.firstIndex(where: { $0.id == sheet.id }) else {
            return
        }
        sheets[index] = sheet
        refreshNetLabelSheetReferences()
    }

    /// Each net label's text as the loader bakes it, for the sheets as they
    /// are now: the net's name and, on a label that shows them, the pages of
    /// the other sheets the net is labelled on (`SIG [2]`). A label put on a
    /// sheet, taken off one or moved to another net changes what the labels
    /// on every other sheet read, which until the next load said the old
    /// pages. A label whose net the sheet has no details of is left as it is.
    mutating func refreshNetLabelSheetReferences() {
        var pagesByNet = [String: [String: Int]]()
        for sheet in sheets {
            for label in sheet.netLabels {
                guard let netID = label.netID?.lowercased() else { continue }
                pagesByNet[netID, default: [:]][sheet.id] = sheet.index
            }
        }
        for index in sheets.indices {
            let sheet = sheets[index]
            for labelIndex in sheet.netLabels.indices {
                let label = sheet.netLabels[labelIndex]
                guard let netID = label.netID?.lowercased(), sheet.netDetails[netID] != nil else { continue }
                var text = sheet.netLabelText(forNet: netID, showsPort: label.showsPort)
                let pages = Set((pagesByNet[netID] ?? [:]).filter { $0.key != sheet.id }.values).sorted()
                if label.showsOffsheetRefs, !pages.isEmpty {
                    text += " [\(pages.map(String.init).joined(separator: ","))]"
                }
                if text != label.text {
                    sheets[index].netLabels[labelIndex].text = text
                }
            }
        }
    }
}

extension HorizontalSchematic {
    /// The block's power nets with whether anything on any sheet uses
    /// them. `currentSheetID` names the sheet whose net details are freshest
    /// (the one being edited); its entries win over the other sheets'.
    func powerNetSummaries(currentSheetID: String? = nil) -> [HorizontalPowerNetSummary] {
        var details = [String: HorizontalNetDetails]()
        for sheet in sheets where sheet.id != currentSheetID {
            for (netID, detail) in sheet.netDetails where detail.isPower {
                details[Self.normalizedID(netID)] = detail
            }
        }
        if let current = sheets.first(where: { $0.id == currentSheetID }) {
            let currentIDs = Set(current.netDetails.keys.map(Self.normalizedID))
            // The sheet being edited knows which nets exist now.
            details = details.filter { currentIDs.contains($0.key) }
            for (netID, detail) in current.netDetails where detail.isPower {
                details[Self.normalizedID(netID)] = detail
            }
            for removed in current.removedNetIDs {
                details.removeValue(forKey: Self.normalizedID(removed))
            }
        }
        let used = sheets.reduce(into: Set<String>()) { $0.formUnion($1.usedNetIDs) }
        return details.map { netID, detail in
            HorizontalPowerNetSummary(
                id: netID,
                name: detail.name,
                style: detail.powerSymbolStyle ?? "gnd",
                isInUse: used.contains(netID)
            )
        }
        .sorted { HorizontalNetNameOrder.precedes($0.name, $1.name) }
    }
}
