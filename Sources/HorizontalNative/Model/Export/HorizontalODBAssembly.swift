import Foundation

/// What an ODB++ job needs for assembly, as Horizon's ODB export writes it:
/// each package pad flashed as a pad feature of a symbol (a standard one, or
/// one of its own under `symbols/`), the components on `comp_+_top` and
/// `comp_+_bot`, and the packages, pins and pad nets in `eda/data`.
struct HorizontalODBAssembly {
    struct Pad {
        var position: HorizontalPoint
        var symbol: String
        var angle: Int
        var mirrored: Bool
        var smd: Bool
        var usage: Usage = .toeprint

        /// The `.pad_usage` attribute's options, in Horizon's order.
        enum Usage: Int {
            case toeprint = 0
            case via = 1
        }
    }

    /// A pad shape no standard symbol describes: its surfaces, each an
    /// outline and its holes, about the pad's origin.
    struct UserSymbol {
        var name: String
        var surfaces: [[[HorizontalPoint]]]
    }

    struct Pin {
        var name: String
        var center: HorizontalPoint
        var throughHole: Bool
        var mechanical: Bool
        /// The pad's copper in package coordinates.
        var bounds: HorizontalRect
        var circleDiameter: Double?
    }

    struct Package {
        var name: String
        var pins: [Pin]
        var pinIndexByPadID: [String: Int]
        var bounds: HorizontalRect
        var outlines: [[HorizontalPoint]]

        var pitch: Double {
            guard pins.count >= 2 else {
                return 1_000_000
            }
            var pitch = Double.infinity
            for (index, pin) in pins.enumerated() {
                for other in pins[(index + 1)...] {
                    pitch = min(pitch, hypot(pin.center.x - other.center.x, pin.center.y - other.center.y))
                }
            }
            return pitch
        }
    }

    struct Toeprint {
        var pin: Int
        var name: String
        var position: HorizontalPoint
        var netID: String?
        /// The pad features this toeprint is, by layer name and index.
        var copperFeatures: [(layer: String, index: Int)] = []
        var holeID: String?
    }

    struct Component {
        var package: Int
        var position: HorizontalPoint
        var angle: Int
        var name: String
        var partName: String
        var mountType: Int?
        var toeprints: [Toeprint]
    }

    /// A net as `eda/data` names it, with its class and its diff pair.
    struct Net {
        var id: String
        var name: String
        var netClass: String? = nil
        var diffPair: String? = nil
    }

    var padsByLayer: [Int: [Pad]] = [:]
    var symbols: [UserSymbol] = []
    var packages: [Package] = []
    var top: [Component] = []
    var bottom: [Component] = []
    /// The pad polygons written here as pads, which the layers' surfaces leave out.
    var padPolygonIDs = Set<String>()

    init(board: HorizontalBoard, layerName: (Int) -> String) {
        var padsByPackage = [String: [String: [HorizontalPolygon]]]()
        for polygon in board.packagePads {
            guard let (packageID, padID) = Self.packageAndPad(of: polygon.id), polygon.layer != nil else { continue }
            padsByPackage[packageID, default: [:]][padID, default: []].append(polygon)
        }
        var holesByPad = [String: HorizontalHole]()
        for hole in board.packageHoles {
            if let (packageID, padID) = Self.packageAndPad(of: hole.id) {
                holesByPad["\(packageID)/\(padID)"] = holesByPad["\(packageID)/\(padID)"] ?? hole
            }
        }

        var symbolNames = Set<String>()
        var symbolByKey = [String: String]()
        var packageIndexByKey = [String: Int]()

        let placed = board.packages.sorted {
            let (a, b) = (Self.refdes($0), Self.refdes($1))
            return a == b ? $0.id < $1.id : a.localizedStandardCompare(b) == .orderedAscending
        }
        for placement in placed {
            let packageID = placement.id.lowercased()
            guard let pads = padsByPackage[packageID] else { continue }
            let packageTransform = HorizontalPlacementTransform(shift: placement.position, angle: placement.angle, mirrored: placement.mirrored)
            let toPackage = packageTransform.inverse

            struct PlacedPad {
                var id: String
                var name: String
                var position: HorizontalPoint
                var transform: HorizontalPlacementTransform
                var polygons: [HorizontalPolygon]
                var hole: HorizontalHole?
            }
            var placedPads = [PlacedPad]()
            for (padID, polygons) in pads {
                let frame: PadLabelFrameDescriptor? = polygons.lazy.compactMap { $0.padLabelFrame }.first
                let key = "\(packageID)/\(padID)"
                let position: HorizontalPoint = board.packagePadPositions[key] ?? frame?.center ?? placement.position
                let name: String = polygons.lazy.compactMap { $0.metadata["Pad"] }.first ?? String(padID.prefix(8))
                let transform = HorizontalPlacementTransform(
                    shift: position,
                    angle: frame?.angle ?? placement.angle,
                    mirrored: frame?.mirrored ?? placement.mirrored
                )
                placedPads.append(PlacedPad(id: padID, name: name, position: position, transform: transform, polygons: polygons, hole: holesByPad[key]))
            }
            placedPads.sort { $0.name == $1.name ? $0.id < $1.id : $0.name.localizedStandardCompare($1.name) == .orderedAscending }

            // A package placed more than once is one package in eda/data,
            // its pins where the first placement has them.
            let packageKey = placement.packageID?.lowercased() ?? packageID
            let packageIndex: Int
            if let index = packageIndexByKey[packageKey] {
                packageIndex = index
            } else {
                packageIndex = packages.count
                packageIndexByKey[packageKey] = packageIndex
                packages.append(Self.package(
                    named: placement.componentDetails?.packageName ?? placement.packageID ?? placement.label,
                    pads: placedPads.map { ($0.id, $0.name, $0.position, $0.polygons, $0.hole) },
                    outlines: board.packagePolygons
                        .filter { $0.id.lowercased().hasPrefix(packageID + "/") }
                        .filter { $0.layer == HorizontalBoardLayers.topPackage || $0.layer == HorizontalBoardLayers.bottomPackage }
                        .map { $0.renderVertices(arcPrecision: 32).map(toPackage.applying) }
                        .filter { $0.count >= 3 },
                    toPackage: toPackage
                ))
            }
            let package = packages[packageIndex]

            var toeprints = [Toeprint]()
            for pad in placedPads {
                guard let pin = package.pinIndexByPadID[pad.id] else { continue }
                var toeprint = Toeprint(pin: pin, name: package.pins[pin].name, position: pad.position, netID: pad.polygons.lazy.compactMap { $0.netID }.first)
                if let hole = pad.hole, hole.plated {
                    toeprint.holeID = hole.id
                }
                let toPad = pad.transform.inverse
                var fragmentsByLayer = [Int: [[[HorizontalPoint]]]]()
                for fragment in horizonPadOutlineFragments(pad.polygons) {
                    guard let layer = fragment.layer else { continue }
                    fragmentsByLayer[layer, default: []].append(fragment.paths.map { $0.map(toPad.applying) })
                }
                for (layer, surfaces) in fragmentsByLayer.sorted(by: { $0.key > $1.key }) {
                    let name = layerName(layer)
                    let symbol: String
                    if let standard = Self.standardSymbol(surfaces) {
                        symbol = standard
                    } else {
                        let key = "\(name)|" + Self.geometryKey(surfaces)
                        if let existing = symbolByKey[key] {
                            symbol = existing
                        } else {
                            let padstack = pad.polygons.lazy.compactMap { $0.metadata["Padstack"] }.first ?? "pad"
                            let base = "_\(HorizontalExportBackend.odbLegalEntityName(padstack, fallback: "pad"))_\(name)"
                            var unique = base
                            var suffix = 1
                            while !symbolNames.insert(unique).inserted {
                                unique = "\(base)_\(suffix)"
                                suffix += 1
                            }
                            symbolByKey[key] = unique
                            symbols.append(UserSymbol(name: unique, surfaces: surfaces))
                            symbol = unique
                        }
                    }
                    let copper = HorizontalBoardLayers.isCopper(layer)
                    let outer = layer == HorizontalBoardLayers.topCopper || layer == HorizontalBoardLayers.bottomCopper
                    if copper {
                        toeprint.copperFeatures.append((name, padsByLayer[layer, default: []].count))
                    }
                    padsByLayer[layer, default: []].append(Pad(
                        position: pad.transform.shift,
                        symbol: symbol,
                        angle: pad.transform.angle,
                        mirrored: pad.transform.mirrored,
                        smd: outer && pad.hole == nil
                    ))
                }
                padPolygonIDs.formUnion(pad.polygons.map { $0.id })
                toeprints.append(toeprint)
            }

            let details = placement.componentDetails
            let component = Component(
                package: packageIndex,
                position: placement.position,
                angle: placement.mirrored ? -placement.angle : placement.angle,
                name: HorizontalExportBackend.odbLegalName(Self.refdes(placement)),
                partName: HorizontalExportBackend.odbLegalName(Self.nonEmpty(details?.mpn) ?? Self.nonEmpty(details?.value) ?? package.name),
                mountType: package.pins.contains(where: \.throughHole) ? 2 : (package.pins.isEmpty ? nil : 1),
                toeprints: toeprints
            )
            if placement.mirrored {
                bottom.append(component)
            } else {
                top.append(component)
            }
        }
    }

    // MARK: - Writing

    /// A side's `components`: each component and its toeprints, each
    /// toeprint naming its net and its subnet there as `edaDataText` numbers them.
    func componentsText(bottom side: Bool, nets: [Net]) -> String {
        let netIndex = Self.netIndex(nets: nets)
        let subnets = subnetNumbers(nets: nets)
        let components = side ? bottom : top
        var lines = ["UNITS=MM"]
        if components.contains(where: { $0.mountType != nil }) {
            lines.append("@0 .comp_mount_type")
        }
        for (index, component) in components.enumerated() {
            let attribute = component.mountType.map { " ;0=\($0)" } ?? ""
            lines.append("CMP \(component.package) \(Self.point(component.position)) \(Self.angle(component.angle)) N \(component.name) \(component.partName)\(attribute)")
            for (toeprintIndex, toeprint) in component.toeprints.enumerated() {
                let subnet = subnets["\(side)/\(index)/\(toeprintIndex)"] ?? 0
                lines.append("TOP \(toeprint.pin) \(Self.point(toeprint.position)) \(Self.angle(component.angle)) N \(netIndex(toeprint.netID)) \(subnet) \(toeprint.name)")
            }
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// `eda/data`: the nets, `$NONE$` first, each pad a toeprint subnet of
    /// its net naming the features it is; then the packages.
    /// `otherSubnets` are each net's trace, via and plane subnets by its
    /// lowercased id, each its record and its features (`C` or `H`, layer
    /// name, index).
    func edaDataText(
        nets: [Net],
        otherSubnets: [String: [(record: String, features: [(type: String, layer: String, index: Int)])]] = [:],
        drillFeature: (String) -> (layer: String, index: Int)?
    ) -> String {
        let netIndex = Self.netIndex(nets: nets)
        var subnetsByNet = [[String]](repeating: [], count: nets.count + 1)
        var layers = [String]()
        var layerIndex = [String: Int]()
        func layer(_ name: String) -> Int {
            if let index = layerIndex[name] {
                return index
            }
            layerIndex[name] = layers.count
            layers.append(name)
            return layers.count - 1
        }
        for (side, components) in [("T", top), ("B", bottom)] {
            for (componentIndex, component) in components.enumerated() {
                for (toeprintIndex, toeprint) in component.toeprints.enumerated() {
                    let net = netIndex(toeprint.netID)
                    var record = ["SNT TOP \(side) \(componentIndex) \(toeprintIndex)"]
                    for feature in toeprint.copperFeatures {
                        record.append("FID C \(layer(feature.layer)) \(feature.index)")
                    }
                    if let holeID = toeprint.holeID, let drill = drillFeature(holeID) {
                        record.append("FID H \(layer(drill.layer)) \(drill.index)")
                    }
                    subnetsByNet[net].append(record.joined(separator: "\r\n"))
                }
            }
        }
        for (index, net) in nets.enumerated() {
            for subnet in otherSubnets[net.id.lowercased()] ?? [] {
                let record = ["SNT \(subnet.record)"] + subnet.features.map { "FID \($0.type) \(layer($0.layer)) \($0.index)" }
                subnetsByNet[index + 1].append(record.joined(separator: "\r\n"))
            }
        }

        // Each net's class, and its pair's names, as text attributes.
        var texts = [String]()
        var textIndex = [String: Int]()
        func text(_ value: String) -> Int {
            if let index = textIndex[value] {
                return index
            }
            textIndex[value] = texts.count
            texts.append(value)
            return texts.count - 1
        }
        let netAttributes = nets.map { net -> String in
            var attributes = [String]()
            if let netClass = net.netClass {
                attributes.append("0=\(text(netClass))")
            }
            if let pair = net.diffPair {
                attributes.append("1=\(text(pair))")
            }
            return attributes.isEmpty ? "" : " ;" + attributes.joined(separator: ",")
        }

        var lines = ["HDR Horizontal", "UNITS=MM", (["LYR"] + layers).joined(separator: " ")]
        if !texts.isEmpty {
            lines += ["#@0 .net_type", "#@1 .diff_pair"]
            lines += texts.enumerated().map { "#&\($0.offset) \($0.element)" }
        }
        lines.append("NET $NONE$")
        lines += subnetsByNet[0]
        for (index, net) in nets.enumerated() {
            lines.append("NET \(net.name)\(netAttributes[index])")
            lines += subnetsByNet[index + 1]
        }
        for package in packages {
            let b = package.bounds
            lines.append("PKG \(package.name) \(Self.dim(package.pitch)) \(Self.dim(b.minX)) \(Self.dim(b.minY)) \(Self.dim(b.maxX)) \(Self.dim(b.maxY))")
            if package.outlines.isEmpty {
                lines.append(Self.rectangle(b))
            } else {
                for outline in package.outlines {
                    lines.append("CT")
                    lines += Self.contour(outline, island: true)
                    lines.append("CE")
                }
            }
            for pin in package.pins {
                let type = pin.throughHole ? "T" : "S"
                lines.append("PIN \(pin.name) \(type) \(Self.point(pin.center)) 0 \(pin.mechanical ? "M" : "E") \(type)")
                if let diameter = pin.circleDiameter {
                    lines.append("CR \(Self.point(pin.center)) \(Self.dim(diameter / 2))")
                } else {
                    lines.append(Self.rectangle(pin.bounds))
                }
            }
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// The subnet number each toeprint has within its net, by side,
    /// component and toeprint, as `edaDataText` numbers them.
    private func subnetNumbers(nets: [Net]) -> [String: Int] {
        let netIndex = Self.netIndex(nets: nets)
        var counts = [Int: Int]()
        var numbers = [String: Int]()
        for (side, components) in [(false, top), (true, bottom)] {
            for (componentIndex, component) in components.enumerated() {
                for (toeprintIndex, toeprint) in component.toeprints.enumerated() {
                    let net = netIndex(toeprint.netID)
                    numbers["\(side)/\(componentIndex)/\(toeprintIndex)"] = counts[net, default: 0]
                    counts[net, default: 0] += 1
                }
            }
        }
        return numbers
    }

    private static func netIndex(nets: [Net]) -> (String?) -> Int {
        var netIndexByID = [String: Int]()
        for (index, net) in nets.enumerated() {
            netIndexByID[net.id.lowercased()] = index + 1
        }
        return { id in id.flatMap { netIndexByID[$0.lowercased()] } ?? 0 }
    }

    /// A pad's record: flashed at its origin, mirrored (9) or not (8), turned
    /// clockwise as ODB++ turns it, a toeprint or a via and, on outer copper
    /// with no hole, SMD.
    static func padRecord(_ pad: Pad, symbol: Int) -> String {
        "P \(point(pad.position)) \(symbol) P 0 \(pad.mirrored ? 9 : 8) \(angle(pad.angle)) ;0=\(pad.usage.rawValue)\(pad.smd ? ",1" : "")"
    }

    // MARK: - Helpers

    private static func package(
        named name: String,
        pads: [(id: String, name: String, position: HorizontalPoint, polygons: [HorizontalPolygon], hole: HorizontalHole?)],
        outlines: [[HorizontalPoint]],
        toPackage: HorizontalPlacementTransform
    ) -> Package {
        var pins = [Pin]()
        var pinIndexByPadID = [String: Int]()
        var extent = outlines.flatMap { $0 }
        for pad in pads {
            let copper = pad.polygons.filter { $0.layer.map(HorizontalBoardLayers.isCopper) == true }
            let center = toPackage.applying(to: pad.position)
            let points = (copper.isEmpty ? pad.polygons : copper).flatMap { $0.renderVertices(arcPrecision: 32) }.map(toPackage.applying)
            extent += points.isEmpty ? [center] : points
            let outer = pad.polygons.filter { $0.layer == HorizontalBoardLayers.topCopper || $0.layer == HorizontalBoardLayers.bottomCopper }
            let circle = outer.first.flatMap { circleDiameter($0.renderVertices(arcPrecision: 32).map(toPackage.applying), about: center) }
            pinIndexByPadID[pad.id] = pins.count
            pins.append(Pin(
                name: HorizontalExportBackend.odbLegalName(pad.name),
                center: center,
                throughHole: pad.hole != nil,
                mechanical: pad.hole.map { !$0.plated } ?? false,
                bounds: HorizontalRect(points: points.isEmpty ? [center] : points),
                circleDiameter: circle
            ))
        }
        let bounds = HorizontalRect(points: extent)
        return Package(name: HorizontalExportBackend.odbLegalName(name), pins: pins, pinIndexByPadID: pinIndexByPadID, bounds: bounds, outlines: outlines)
    }

    /// The standard symbol a pad's shape on a layer is: a rectangle square
    /// to the pad's axes or a circle, either centred on its origin.
    private static func standardSymbol(_ surfaces: [[[HorizontalPoint]]]) -> String? {
        guard surfaces.count == 1, surfaces[0].count == 1 else {
            return nil
        }
        let contour = surfaces[0][0]
        let tolerance = 10.0
        let bounds = HorizontalRect(points: contour)
        guard abs(bounds.minX + bounds.maxX) < tolerance, abs(bounds.minY + bounds.maxY) < tolerance else {
            return nil
        }
        if contour.count == 4, contour.allSatisfy({ point in
            (abs(point.x - bounds.minX) < tolerance || abs(point.x - bounds.maxX) < tolerance)
                && (abs(point.y - bounds.minY) < tolerance || abs(point.y - bounds.maxY) < tolerance)
        }) {
            return "rect\(micrometres(bounds.width))x\(micrometres(bounds.height))"
        }
        if let diameter = circleDiameter(contour, about: .zero) {
            return "r\(micrometres(diameter))"
        }
        return nil
    }

    private static func circleDiameter(_ contour: [HorizontalPoint], about center: HorizontalPoint) -> Double? {
        guard contour.count >= 8 else {
            return nil
        }
        let radii = contour.map { hypot($0.x - center.x, $0.y - center.y) }
        guard let low = radii.min(), let high = radii.max(), low > 0, high - low < 10 else {
            return nil
        }
        return 2 * high
    }

    /// A pad shape to the 10 nm, which tells one user symbol from another.
    private static func geometryKey(_ surfaces: [[[HorizontalPoint]]]) -> String {
        var key = ""
        for surface in surfaces {
            for path in surface {
                for point in path {
                    let x = Int((point.x / 10).rounded())
                    let y = Int((point.y / 10).rounded())
                    key += "\(x),\(y);"
                }
                key += "|"
            }
            key += "#"
        }
        return key
    }

    private static func packageAndPad(of id: String) -> (String, String)? {
        let parts = id.lowercased().split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts[1] == "pad", !parts[0].isEmpty, !parts[2].isEmpty else {
            return nil
        }
        return (String(parts[0]), String(parts[2]))
    }

    private static func refdes(_ placement: HorizontalPlacement) -> String {
        nonEmpty(placement.componentDetails?.refdes) ?? placement.label
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return value
    }

    static func contour(_ points: [HorizontalPoint], island: Bool) -> [String] {
        let clockwise = zip(points, points.dropFirst() + points.prefix(1)).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y } < 0
        let oriented = clockwise == island ? points : Array(points.reversed())
        return ["OB \(point(oriented[oriented.count - 1])) \(island ? "I" : "H")"] + oriented.map { "OS \(point($0))" } + ["OE"]
    }

    private static func rectangle(_ rect: HorizontalRect) -> String {
        "RC \(dim(rect.minX)) \(dim(rect.minY)) \(dim(rect.width)) \(dim(rect.height))"
    }

    private static func point(_ point: HorizontalPoint) -> String {
        "\(dim(point.x)) \(dim(point.y))"
    }

    private static func dim(_ value: Double) -> String {
        String(format: "%.6f", value / 1_000_000)
    }

    static func micrometres(_ value: Double) -> String {
        String(format: "%.3f", value / 1_000)
    }

    /// Horizon's counterclockwise angle as ODB++'s clockwise degrees.
    private static func angle(_ angle: Int) -> String {
        let wrapped = ((65_536 - angle) % 65_536 + 65_536) % 65_536
        return String(format: "%.3f", Double(wrapped) * 360 / 65_536)
    }
}
