#if canImport(AppKit)
import AppKit
#endif
#if canImport(UIKit)
import UIKit
#endif
import CoreGraphics
import Foundation
import HorizontalStepImporter
import SwiftUI

private let pdfPointsPerNanometer = CGFloat(72.0 / 25_400_000.0)

enum HorizontalExportBackend {
    static func export(
        sections: [HorizontalExportSection],
        settings: HorizontalExportSettings,
        project: HorizontalProject,
        schematicPDFPalette: HorizontalCanvasPalette = HorizontalCanvasPalette.defaultPalette(kind: .schematic, mode: .light),
        boardPDFPalette: HorizontalCanvasPalette = HorizontalCanvasPalette.defaultPalette(kind: .board, mode: .light),
        silkscreenClipping: HorizontalSilkscreenClipping? = nil
    ) -> HorizontalExportStatus {
        guard !sections.isEmpty else {
            return HorizontalExportStatus(kind: .warning, message: "No export sections are enabled.")
        }

        let targetURL: URL
        do {
            targetURL = try HorizontalExportSettings.exportTargetDirectory(
                for: project,
                requestedPath: settings.targetDirectory
            )
        } catch {
            return HorizontalExportStatus(kind: .error, message: error.localizedDescription)
        }
        do {
            try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: true)
        } catch {
            return HorizontalExportStatus(kind: .error, message: "Could not create target directory: \(error.localizedDescription)")
        }

        var messages = [String]()
        var outputs = [URL]()
        var sectionOutputs = [HorizontalExportSection: [URL]]()
        for section in sections {
            let written = outputs.count
            do {
                switch section {
                case .schematicPDF:
                    let url = targetURL.appendingPathComponent(settings.schematicPDF.filename)
                    try exportSchematicPDF(project: project, settings: settings.schematicPDF, palette: schematicPDFPalette, to: url)
                    outputs.append(url)
                    messages.append("Schematic PDF -> \(url.lastPathComponent)")
                case .bom:
                    let url = targetURL.appendingPathComponent(settings.bom.filename)
                    try exportBOM(project: project, settings: settings.bom, to: url)
                    outputs.append(url)
                    messages.append("BOM -> \(url.lastPathComponent)")
                case .gerber:
                    let urls = try exportGerber(project: project, settings: settings.gerber, to: targetURL, silkscreenClipping: silkscreenClipping)
                    outputs += urls
                    messages.append("Gerber -> \(urls.map(\.lastPathComponent).joined(separator: ", "))")
                case .odb:
                    let url = try exportODB(project: project, settings: settings.odb, to: targetURL, silkscreenClipping: silkscreenClipping)
                    outputs.append(url)
                    messages.append("ODB -> \(url.lastPathComponent)")
                case .pickAndPlace:
                    let urls = try exportPickAndPlace(project: project, settings: settings.pickAndPlace, to: targetURL)
                    outputs += urls
                    messages.append("Pick and Place -> \(urls.map(\.lastPathComponent).joined(separator: ", "))")
                case .boardSTEP:
                    let url = targetURL.appendingPathComponent(settings.boardSTEP.filename)
                    let report = try exportBoardSTEP(project: project, settings: settings.boardSTEP, to: url)
                    outputs.append(url)
                    messages.append("3D Model -> \(url.lastPathComponent)\(stepExportNote(settings.boardSTEP, report: report))")
                case .boardDrawing:
                    let url = targetURL.appendingPathComponent(settings.boardDrawing.filename)
                    try exportBoardDrawingPDF(project: project, settings: settings.boardDrawing, palette: boardPDFPalette, to: url, silkscreenClipping: silkscreenClipping)
                    outputs.append(url)
                    messages.append("Board Drawing -> \(url.lastPathComponent)")
                case .boardDXF:
                    let url = targetURL.appendingPathComponent(settings.boardDXF.filename)
                    try exportBoardDXF(project: project, settings: settings.boardDXF, to: url, silkscreenClipping: silkscreenClipping)
                    outputs.append(url)
                    messages.append("Board DXF -> \(url.lastPathComponent)")
                }
            } catch {
                return HorizontalExportStatus(kind: .error, message: "\(section.title): \(error.localizedDescription)")
            }
            sectionOutputs[section] = Array(outputs[written...])
        }

        return HorizontalExportStatus(
            kind: .success, message: messages.joined(separator: " "), outputs: outputs, sectionOutputs: sectionOutputs
        )
    }

    private static func exportBOM(
        project: HorizontalProject,
        settings: HorizontalBOMExportSettings,
        to url: URL
    ) throws {
        let rows = bomRows(project: project, includeNoPopulate: settings.includeNoPopulate)
            .sorted { lhs, rhs in
                let result = lhs.value(for: settings.sortColumn).localizedStandardCompare(rhs.value(for: settings.sortColumn))
                return settings.sortOrder == .ascending ? result == .orderedAscending : result == .orderedDescending
            }
        let columns = orderedBOMColumns(settings.columns)
        let lines = [columns.map(\.title)] + rows.map { row in
            columns.map { row.value(for: $0) }
        }
        try writeCSV(lines, to: url)
    }

    /// The pages the schematic PDF prints, in order. Horizon prints the
    /// design page by page: each sheet of a block once for every instance
    /// that reaches it, under that instance's refdes; a schematic standing
    /// alone prints its sheets.
    static func schematicPages(of project: HorizontalProject) -> [HorizontalSchematicPage] {
        let pages = project.schematicPages
        guard pages.isEmpty else { return pages }
        let schematics = project.schematics.isEmpty
            ? project.schematic.map { [HorizontalProjectSchematic(block: HorizontalProjectBlock(uuid: $0.uuid, blockFilename: nil, schematicFilename: $0.url.lastPathComponent, symbolFilename: nil, isTop: true), schematicFilename: $0.url.lastPathComponent, schematic: $0)] } ?? []
            : project.schematics
        return schematics.flatMap { entry in entry.schematic.sheets.map { (entry.block, $0) } }.enumerated().map {
            HorizontalSchematicPage(block: $0.element.0, sheet: $0.element.1, path: [], number: $0.offset + 1)
        }
    }

    /// One page as the schematic PDF prints it, alone in a PDF of its own —
    /// what a render rasterizes, so it is the page the PDF has whatever comes
    /// before it. `total` numbers its frame among the design's pages; nil
    /// draws the sheet as its block holds it, for a block no instance uses.
    /// Returns the sheet as drawn.
    @discardableResult
    static func exportSchematicPage(
        project: HorizontalProject,
        page: HorizontalSchematicPage,
        total: Int?,
        settings: HorizontalSchematicPDFExportSettings,
        palette: HorizontalCanvasPalette = HorizontalCanvasPalette.defaultPalette(kind: .schematic, mode: .light),
        to url: URL
    ) throws -> HorizontalSchematicSheet {
        let sheet = total.map { project.drawnSheet(for: page, of: $0) } ?? page.sheet
        let bounds = schematicPageBounds(for: sheet)
        let pageSize = pdfPageSize(for: bounds)
        try writePDF(to: url, title: "\(project.displayTitle) Schematic", initialPageSize: pageSize) { context, _ in
            context.beginPDFPage(pdfPageInfo(pageSize: pageSize))
            drawSchematicSheet(sheet, context: context, transform: PDFWorldTransform(bounds: bounds, pageSize: pageSize, margin: 0),
                               palette: palette, minimumLineWidthMM: settings.minimumLineWidthMM)
            context.endPDFPage()
        }
        return sheet
    }

    private static func exportSchematicPDF(
        project: HorizontalProject,
        settings: HorizontalSchematicPDFExportSettings,
        palette: HorizontalCanvasPalette,
        to url: URL
    ) throws {
        let pages = schematicPages(of: project)
        guard !pages.isEmpty else {
            throw HorizontalExportError("No schematic sheets loaded.")
        }

        let drawn = pages.map { page in
            let sheet = project.drawnSheet(for: page, of: pages.count)
            return (page: page, sheet: sheet, bounds: schematicPageBounds(for: sheet))
        }
        let initialPageSize = drawn.first.map { pdfPageSize(for: $0.bounds) } ?? CGSize(width: 842, height: 595)
        // The first page each instance path reaches, which its block symbol
        // links to.
        var firstPages = [String: Int]()
        for page in pages where firstPages[page.path.joined(separator: "/")] == nil {
            firstPages[page.path.joined(separator: "/")] = page.number
        }

        try writePDF(to: url, title: "\(project.displayTitle) Schematic", initialPageSize: initialPageSize) { context, _ in
            for entry in drawn {
                let pageSize = pdfPageSize(for: entry.bounds)
                let transform = PDFWorldTransform(bounds: entry.bounds, pageSize: pageSize, margin: 0)
                context.beginPDFPage(pdfPageInfo(pageSize: pageSize))
                context.addDestination("page-\(entry.page.number)" as CFString, at: CGPoint(x: 0, y: pageSize.height))
                drawSchematicSheet(
                    entry.sheet,
                    context: context,
                    transform: transform,
                    palette: palette,
                    minimumLineWidthMM: settings.minimumLineWidthMM
                )
                for symbol in entry.sheet.blockSymbols {
                    let path = (entry.page.path + [symbol.instanceID.lowercased()]).joined(separator: "/")
                    let corners = entry.sheet.blockSymbolLines.filter { $0.id.hasPrefix(symbol.id + "/") }.flatMap { [$0.from, $0.to] }
                    guard let target = firstPages[path], !corners.isEmpty else { continue }
                    let box = HorizontalRect(points: corners)
                    let a = transform.point(HorizontalPoint(x: box.minX, y: box.minY))
                    let b = transform.point(HorizontalPoint(x: box.maxX, y: box.maxY))
                    context.setDestination("page-\(target)" as CFString, for: CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                                                                       width: abs(b.x - a.x), height: abs(b.y - a.y)))
                }
                context.endPDFPage()
            }
            CGPDFContextSetOutline(context, schematicOutline(pages) as CFDictionary)
        }
    }

    /// Horizon's schematic PDF outline: each sheet by name, with the blocks
    /// drawn on it under it by instance refdes, in italics in Horizon, and
    /// their sheets under them.
    private static func schematicOutline(_ pages: [HorizontalSchematicPage]) -> [String: Any] {
        func nodes(path: [String]) -> [[String: Any]] {
            pages.filter { $0.path == path }.map { page in
                let instances = page.sheet.blockSymbols
                    .sorted { $0.refdes.localizedStandardCompare($1.refdes) == .orderedAscending }
                    .map { symbol -> [String: Any] in
                        var node: [String: Any] = [kCGPDFOutlineTitle as String: symbol.refdes,
                                                   kCGPDFOutlineDestination as String: page.number]
                        let children = nodes(path: path + [symbol.instanceID.lowercased()])
                        if !children.isEmpty { node[kCGPDFOutlineChildren as String] = children }
                        return node
                    }
                var node: [String: Any] = [kCGPDFOutlineTitle as String: page.sheet.name,
                                           kCGPDFOutlineDestination as String: page.number]
                if !instances.isEmpty { node[kCGPDFOutlineChildren as String] = instances }
                return node
            }
        }
        return [kCGPDFOutlineChildren as String: nodes(path: [])]
    }

    private static func exportBoardDrawingPDF(
        project: HorizontalProject,
        settings: HorizontalBoardDrawingExportSettings,
        palette: HorizontalCanvasPalette,
        to url: URL,
        silkscreenClipping: HorizontalSilkscreenClipping? = nil
    ) throws {
        guard let board = project.board?.omittingPackageArtwork() else {
            throw HorizontalExportError("No board loaded.")
        }

        let layerSettings = Dictionary(uniqueKeysWithValues: settings.layers.map { ($0.layer, $0) })
        try writePDF(to: url, title: "\(project.displayTitle) Board") { context, pageSize in
            let bounds = (board.physicalBounds.isEmpty ? board.bounds : board.physicalBounds).padded(0.08)
            let transform = PDFWorldTransform(bounds: bounds, pageSize: pageSize)
            context.beginPDFPage(nil)
            if settings.mirrored {
                // Horizon's `export_pdf` with `mirror` set: the board seen
                // from below, the whole page with x running the other way
                // (its matrix is -1 0 0 1). The board is centred on the page,
                // so flipping the page about its middle keeps it where it is.
                context.translateBy(x: pageSize.width, y: 0)
                context.scaleBy(x: -1, y: 1)
            }
            drawBoard(
                board,
                context: context,
                transform: transform,
                palette: palette,
                layerSettings: layerSettings,
                minimumLineWidthMM: settings.minimumLineWidthMM,
                reverseLayers: settings.reverseLayers,
                holeDiameter: settings.useSpecifiedHoleDiameter ? settings.holeDiameterMM * 1_000_000 : nil,
                silkscreenClipping: silkscreenClipping
            )
            context.endPDFPage()
        }
    }

    private static func exportBoardDXF(
        project: HorizontalProject,
        settings: HorizontalBoardDXFExportSettings,
        to url: URL,
        silkscreenClipping: HorizontalSilkscreenClipping? = nil
    ) throws {
        guard let board = project.board?.omittingPackageArtwork() else {
            throw HorizontalExportError("No board loaded.")
        }

        let layerSettings = Dictionary(uniqueKeysWithValues: settings.layers.map { ($0.layer, $0) })
        let defaultWidth = max(settings.minimumLineWidthMM * 1_000_000, 80_000)
        var writer = HorizontalDXFWriter()
        let clippedSilk = silkscreenClipping.map { clipping in
            HorizontalSilkscreenClipper.clip(board: board, clipping: clipping)
        } ?? [:]
        func addClippedSilk(_ id: String, layer: Int?, setting: HorizontalExportLayerSetting) -> Bool {
            guard let layer, let clipped = clippedSilk[layer]?.object(id) else {
                return false
            }
            for fragment in clipped.fragments {
                let contour = HorizontalSilkscreenClipper.bridgedContour(fragment)
                guard contour.count >= 3 else { continue }
                writer.addClosedPolygon(
                    contour,
                    layer: dxfLayerName(for: setting),
                    color: setting.color,
                    fill: true,
                    outlineWidth: defaultWidth
                )
            }
            return true
        }

        for setting in settings.layers {
            writer.addLayer(dxfLayerName(for: setting), color: setting.color)
        }
        if settings.includeHoles {
            writer.addLayer("Holes", color: HorizontalRGBColor(red: 0.75, green: 0.75, blue: 0.75))
        }
        if settings.includeDimensions {
            writer.addLayer("Dimensions", color: HorizontalRGBColor(red: 0, green: 0, blue: 0))
        }

        func setting(for layer: Int?) -> HorizontalExportLayerSetting? {
            guard let layer, let setting = layerSettings[layer] else {
                return nil
            }
            return setting
        }

        func appendText(_ text: HorizontalText, setting: HorizontalExportLayerSetting) {
            for (from, to) in HorizontalOutlineTextRenderer.outlineSegments(for: text) {
                writer.addPolyline(
                    [from, to],
                    layer: dxfLayerName(for: setting),
                    color: setting.color,
                    width: max(text.width, defaultWidth)
                )
            }
        }

        func traceWidth(_ width: Double) -> Double {
            width > 0 ? width : defaultWidth
        }

        func addCopperAwareStroke(
            _ points: [HorizontalPoint],
            setting: HorizontalExportLayerSetting,
            width: Double
        ) {
            let layerName = dxfLayerName(for: setting)
            if HorizontalBoardLayers.isCopper(setting.layer) {
                writer.addGerberApertureStroke(
                    points,
                    layer: layerName,
                    color: setting.color,
                    width: width,
                    fill: setting.mode == .fill,
                    outlineWidth: defaultWidth
                )
            } else {
                writer.addPolyline(
                    points,
                    layer: layerName,
                    color: setting.color,
                    width: width
                )
            }
        }

        for plane in board.planes {
            guard let setting = setting(for: plane.layer) else { continue }
            for fragment in plane.renderFragments {
                for path in fragment.paths where path.count >= 3 {
                    writer.addClosedPolygon(
                        path,
                        layer: dxfLayerName(for: setting),
                        color: setting.color,
                        fill: setting.mode == .fill && !HorizontalBoardLayers.isCopper(setting.layer),
                        outlineWidth: defaultWidth
                    )
                }
            }
        }

        for polygon in board.polygons + board.packagePolygons {
            let vertices = polygon.renderVertices(arcPrecision: 32)
            guard let setting = setting(for: polygon.layer), vertices.count >= 3 else { continue }
            if addClippedSilk(polygon.id, layer: polygon.layer, setting: setting) { continue }
            writer.addClosedPolygon(
                vertices,
                layer: dxfLayerName(for: setting),
                color: setting.color,
                fill: setting.mode == .fill,
                outlineWidth: defaultWidth
            )
        }
        for pad in horizonPadOutlineFragments(board.packagePads) {
            guard let setting = setting(for: pad.layer) else { continue }
            for path in pad.paths where path.count >= 3 {
                writer.addClosedPolygon(
                    path,
                    layer: dxfLayerName(for: setting),
                    color: setting.color,
                    fill: setting.mode == .fill,
                    outlineWidth: defaultWidth
                )
            }
        }
        for via in board.vias {
            let ring = via.ringOutline()
            if ring.count >= 3 {
                for layer in via.copperLayers {
                    guard let setting = setting(for: layer) else { continue }
                    writer.addClosedPolygon(
                        ring,
                        layer: dxfLayerName(for: setting),
                        color: setting.color,
                        fill: setting.mode == .fill,
                        outlineWidth: defaultWidth
                    )
                }
            }
            for layer in via.maskLayers {
                let opening = via.maskOutline(on: layer)
                guard opening.count >= 3, let setting = setting(for: layer) else { continue }
                writer.addClosedPolygon(
                    opening,
                    layer: dxfLayerName(for: setting),
                    color: setting.color,
                    fill: setting.mode == .fill,
                    outlineWidth: defaultWidth
                )
            }
        }

        appendDerivedDXFPadLayer(
            targetLayer: HorizontalBoardLayers.topMask,
            sourceLayer: HorizontalBoardLayers.topCopper,
            board: board,
            setting: setting(for: HorizontalBoardLayers.topMask),
            writer: &writer,
            defaultWidth: defaultWidth
        )
        appendDerivedDXFPadLayer(
            targetLayer: HorizontalBoardLayers.bottomMask,
            sourceLayer: HorizontalBoardLayers.bottomCopper,
            board: board,
            setting: setting(for: HorizontalBoardLayers.bottomMask),
            writer: &writer,
            defaultWidth: defaultWidth
        )
        appendDerivedDXFPadLayer(
            targetLayer: HorizontalBoardLayers.topPaste,
            sourceLayer: HorizontalBoardLayers.topCopper,
            board: board,
            setting: setting(for: HorizontalBoardLayers.topPaste),
            writer: &writer,
            defaultWidth: defaultWidth
        )
        appendDerivedDXFPadLayer(
            targetLayer: HorizontalBoardLayers.bottomPaste,
            sourceLayer: HorizontalBoardLayers.bottomCopper,
            board: board,
            setting: setting(for: HorizontalBoardLayers.bottomPaste),
            writer: &writer,
            defaultWidth: defaultWidth
        )

        for keepout in board.keepouts {
            let vertices = keepout.polygon.renderVertices(arcPrecision: 32)
            guard let setting = setting(for: keepout.polygon.layer), vertices.count >= 3 else { continue }
            writer.addPolyline(
                vertices,
                layer: dxfLayerName(for: setting),
                color: setting.color,
                width: defaultWidth,
                closed: true
            )
        }

        for segment in board.tracks + board.netTies {
            guard let setting = setting(for: segment.layer) else { continue }
            if HorizontalBoardLayers.isCopper(setting.layer) {
                writer.addGerberApertureStroke(
                    segment.pathPoints,
                    layer: dxfLayerName(for: setting),
                    color: setting.color,
                    width: traceWidth(segment.width),
                    fill: setting.mode == .fill,
                    outlineWidth: defaultWidth
                )
            } else if let arc = segment.arc {
                writer.addArc(
                    arc,
                    layer: dxfLayerName(for: setting),
                    color: setting.color,
                    width: traceWidth(segment.width)
                )
            } else {
                writer.addPolyline(
                    segment.pathPoints,
                    layer: dxfLayerName(for: setting),
                    color: setting.color,
                    width: traceWidth(segment.width)
                )
            }
        }

        for segment in board.lines + board.packageLines {
            guard let setting = setting(for: segment.layer) else { continue }
            if addClippedSilk(segment.id, layer: segment.layer, setting: setting) { continue }
            addCopperAwareStroke(
                segment.pathPoints,
                setting: setting,
                width: max(segment.width, defaultWidth)
            )
        }

        for arc in board.arcs + board.packageArcs {
            guard let setting = setting(for: arc.layer) else { continue }
            if addClippedSilk(arc.id, layer: arc.layer, setting: setting) { continue }
            let width = HorizontalBoardLayers.isCopper(setting.layer) ? traceWidth(arc.width) : max(arc.width, defaultWidth)
            if HorizontalBoardLayers.isCopper(setting.layer) {
                addCopperAwareStroke(arc.polyline(), setting: setting, width: width)
            } else {
                writer.addArc(
                    arc,
                    layer: dxfLayerName(for: setting),
                    color: setting.color,
                    width: width
                )
            }
        }

        for decal in board.decals {
            for polygon in decal.polygons {
                let vertices = polygon.renderVertices(arcPrecision: 32)
                guard let setting = setting(for: polygon.layer), vertices.count >= 3 else { continue }
                if addClippedSilk(polygon.id, layer: polygon.layer, setting: setting) { continue }
                writer.addClosedPolygon(
                    vertices,
                    layer: dxfLayerName(for: setting),
                    color: setting.color,
                    fill: setting.mode == .fill,
                    outlineWidth: defaultWidth
                )
            }
            for line in decal.lines {
                guard let setting = setting(for: line.layer) else { continue }
                if addClippedSilk(line.id, layer: line.layer, setting: setting) { continue }
                addCopperAwareStroke(
                    line.pathPoints,
                    setting: setting,
                    width: max(line.width, defaultWidth)
                )
            }
            for arc in decal.arcs {
                guard let setting = setting(for: arc.layer) else { continue }
                if addClippedSilk(arc.id, layer: arc.layer, setting: setting) { continue }
                let width = max(arc.width, defaultWidth)
                if HorizontalBoardLayers.isCopper(setting.layer) {
                    addCopperAwareStroke(arc.polyline(), setting: setting, width: width)
                } else {
                    writer.addArc(
                        arc,
                        layer: dxfLayerName(for: setting),
                        color: setting.color,
                        width: width
                    )
                }
            }
            for text in decal.texts {
                guard let setting = setting(for: text.layer) else { continue }
                if addClippedSilk(text.id, layer: text.layer, setting: setting) { continue }
                appendText(text, setting: setting)
            }
        }

        for text in board.texts + board.packageTexts {
            guard let setting = setting(for: text.layer) else { continue }
            if addClippedSilk(text.id, layer: text.layer, setting: setting) { continue }
            appendText(text, setting: setting)
        }

        if settings.includeDimensions {
            appendDXFDimensions(board.dimensions, writer: &writer, width: defaultWidth)
        }

        if settings.includeHoles {
            for hole in board.holes + board.viaHoles + board.packageHoles {
                if hole.shape == .slot, hole.effectiveLength > hole.diameter {
                    writer.addPolyline(
                        hole.outlinePoints(),
                        layer: "Holes",
                        color: HorizontalRGBColor(red: 0.75, green: 0.75, blue: 0.75),
                        width: defaultWidth,
                        closed: true
                    )
                } else {
                    writer.addCircle(
                        center: hole.position,
                        radius: hole.diameter / 2,
                        layer: "Holes",
                        color: HorizontalRGBColor(red: 0.75, green: 0.75, blue: 0.75),
                        width: defaultWidth
                    )
                }
            }
        }

        try writer.write(to: url)
    }

    private static func dxfLayerName(for setting: HorizontalExportLayerSetting) -> String {
        let sanitizedName = setting.name
            .components(separatedBy: CharacterSet(charactersIn: "<>/\\\":;?*|=`,"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = sanitizedName.isEmpty ? HorizontalBoardLayers.name(for: setting.layer) : sanitizedName
        return "\(name) (\(setting.layer))"
    }

    private static func appendDerivedDXFPadLayer(
        targetLayer: Int,
        sourceLayer: Int,
        board: HorizontalBoard,
        setting: HorizontalExportLayerSetting?,
        writer: inout HorizontalDXFWriter,
        defaultWidth: Double
    ) {
        guard let setting else {
            return
        }

        let hasExplicitGeometry = (board.polygons + board.packagePolygons + board.packagePads)
            .contains { $0.layer == targetLayer && $0.renderVertices(arcPrecision: 32).count >= 3 }
        guard !hasExplicitGeometry else {
            return
        }

        for pad in horizonPadOutlineFragments(board.packagePads).filter({ $0.layer == sourceLayer }) {
            for path in pad.paths where path.count >= 3 {
                writer.addClosedPolygon(
                    path,
                    layer: dxfLayerName(for: setting),
                    color: setting.color,
                    fill: setting.mode == .fill,
                    outlineWidth: defaultWidth
                )
            }
        }
    }

    private static func bomRows(project: HorizontalProject, includeNoPopulate: Bool) -> [BOMRow] {
        var componentsByID = [String: SchematicComponentInfo]()
        for schematic in project.schematics {
            for sheet in schematic.schematic.sheets {
                for (componentID, component) in sheet.componentInfo {
                    componentsByID[normalizedID(componentID)] = component
                }
            }
        }
        if componentsByID.isEmpty, let schematic = project.schematic {
            for sheet in schematic.sheets {
                for (componentID, component) in sheet.componentInfo {
                    componentsByID[normalizedID(componentID)] = component
                }
            }
        }
        // Horizon's `Block::get_BOM` walks the instances: a block's part is
        // on it once for every instance, with that instance's refdes, and
        // not at all for a block nothing uses.
        if let flattened = project.flattenedBlock {
            componentsByID = flattened.instances.reduce(into: [String: SchematicComponentInfo]()) { result, instance in
                guard var component = componentsByID[instance.componentID] else { return }
                component.refdes = instance.refdes
                component.noPopulate = instance.noPopulate
                result[instance.flatID] = component
            }
        }

        var rowsByKey = [BOMRowKey: BOMRow]()
        for component in componentsByID.values {
            guard includeNoPopulate || !component.noPopulate else {
                continue
            }
            // Horizon's BOM is a list of parts: a component with none is not
            // on it, and nor is a part flagged exclude_bom (a test pad, a
            // mounting hole).
            guard component.partID != nil, component.details?.excludeFromBOM != true else {
                continue
            }
            let details = component.details
            let key = BOMRowKey(
                mpn: nonEmpty(details?.mpn) ?? nonEmpty(component.partID) ?? "",
                value: nonEmpty(component.value) ?? nonEmpty(details?.value) ?? "",
                manufacturer: nonEmpty(details?.manufacturer) ?? "",
                packageName: nonEmpty(details?.packageName) ?? "",
                description: nonEmpty(details?.description) ?? "",
                datasheet: nonEmpty(details?.datasheet) ?? ""
            )
            var row = rowsByKey[key] ?? BOMRow(key: key, refdes: [])
            if let refdes = nonEmpty(component.refdes) {
                row.refdes.append(refdes)
            }
            rowsByKey[key] = row
        }

        return rowsByKey.values.map { row in
            var row = row
            row.refdes.sort { $0.localizedStandardCompare($1) == .orderedAscending }
            return row
        }
    }

    private static func exportPickAndPlace(
        project: HorizontalProject,
        settings: HorizontalPnPExportSettings,
        to directoryURL: URL
    ) throws -> [URL] {
        guard let board = project.board else {
            throw HorizontalExportError("No board loaded.")
        }

        let rows = board.packages.compactMap { package -> PnPRow? in
            guard settings.includeNoPopulate || package.componentDetails?.noPopulate != true else {
                return nil
            }
            // A part flagged exclude_pnp is placed by hand or not at all.
            guard package.componentDetails?.excludeFromPnP != true else {
                return nil
            }
            return PnPRow(package: package, settings: settings)
        }.sorted {
            $0.refdes.localizedStandardCompare($1.refdes) == .orderedAscending
        }
        let columns = orderedPnPColumns(settings.columns)

        func write(_ rows: [PnPRow], filename: String) throws -> URL {
            let url = directoryURL.appendingPathComponent(filename)
            let lines = [columns.map(\.title)] + rows.map { row in
                columns.map { row.value(for: $0) }
            }
            try writeCSV(lines, to: url)
            return url
        }

        switch settings.mode {
        case .merged:
            return [try write(rows, filename: settings.filenameMerged)]
        case .individual:
            return [
                try write(rows.filter { $0.side == settings.topSide }, filename: settings.filenameTop),
                try write(rows.filter { $0.side == settings.bottomSide }, filename: settings.filenameBottom)
            ]
        }
    }

    /// Internal (not private) so the Gerber tests can drive it directly.
    static func exportGerber(
        project: HorizontalProject,
        settings: HorizontalGerberExportSettings,
        to directoryURL: URL,
        silkscreenClipping: HorizontalSilkscreenClipping? = nil
    ) throws -> [URL] {
        guard let board = project.board?.omittingPackageArtwork() else {
            throw HorizontalExportError("No board loaded.")
        }

        let prefix = nonEmpty(settings.prefix) ?? HorizontalExportSettings.sanitizedFilename(project.displayTitle)
        let innerLayerCount = HorizontalGerberFileAttributes.innerLayerCount(
            of: board,
            exporting: settings.layers.map(\.layer) + board.vias.flatMap { [$0.drillSpan.start, $0.drillSpan.end] }
        )
        let softwareVersion = HorizontalGerberFileAttributes.applicationVersion
        var written = [URL]()
        for layer in settings.layers where layer.enabled {
            let layerObjects = gerberObjects(for: board, layer: layer.layer, outlineWidthMM: settings.outlineWidthMM, silkscreenClipping: silkscreenClipping)
            guard !layerObjects.isEmpty else {
                continue
            }
            let suffix = nonBlankPreservingWhitespace(layer.filename) ?? " \(HorizontalBoardLayers.name(for: layer.layer)).gbr"
            let url = directoryURL.appendingPathComponent("\(prefix)\(suffix)")
            let attributes = HorizontalGerberFileAttributes.header(
                for: layer.layer,
                innerLayerCount: innerLayerCount,
                userLayer: board.userLayers.first { $0.id == layer.layer },
                softwareVersion: softwareVersion
            )
            try writeGerberLayer(layerObjects, layerName: layer.name, attributes: attributes, to: url)
            written.append(url)
        }

        let drillURLs = try writeDrillFiles(
            board: board, settings: settings, prefix: prefix,
            innerLayerCount: innerLayerCount, softwareVersion: softwareVersion, to: directoryURL
        )
        written.append(contentsOf: drillURLs)

        let staleManifestURL = directoryURL.appendingPathComponent("\(prefix)-gerber-files.txt")
        if FileManager.default.fileExists(atPath: staleManifestURL.path) {
            try FileManager.default.removeItem(at: staleManifestURL)
        }

        guard !written.isEmpty else {
            throw HorizontalExportError("No Gerber layers or drills were generated.")
        }

        if settings.zipOutput {
            let zipURL = directoryURL.appendingPathComponent("\(prefix).zip")
            try writeFlatZip(files: written, to: zipURL)
            if settings.removeIndividualFilesAfterZip {
                for url in written where FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                return [zipURL]
            }
            written.append(zipURL)
        }

        return written
    }

    private static func writeFlatZip(files: [URL], to url: URL) throws {
        guard !files.isEmpty else {
            return
        }
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        let entries = try HorizontalArchiveWriter.flatFileEntries(files)
        try HorizontalArchiveWriter.zipData(entries: entries).write(to: url)
    }

    /// Internal (not private) so the ODB tests can drive it directly.
    static func exportODB(
        project: HorizontalProject,
        settings: HorizontalODBExportSettings,
        to directoryURL: URL,
        silkscreenClipping: HorizontalSilkscreenClipping? = nil
    ) throws -> URL {
        guard let board = project.board?.omittingPackageArtwork() else {
            throw HorizontalExportError("No board loaded.")
        }

        let jobName = odbLegalEntityName(nonEmpty(settings.jobName) ?? project.displayTitle)
        let fileManager = FileManager.default

        switch settings.format {
        case .directory:
            let directoryName = nonEmpty(settings.directoryName) ?? jobName
            let jobURL = directoryURL.appendingPathComponent(directoryName, isDirectory: true)
            if fileManager.fileExists(atPath: jobURL.path) {
                try fileManager.removeItem(at: jobURL)
            }
            try writeODBJob(project: project, board: board, jobName: jobName, to: jobURL, silkscreenClipping: silkscreenClipping)
            return jobURL
        case .tgz, .zip:
            let filename = nonEmpty(settings.filename) ?? "\(jobName).\(settings.format == .tgz ? "tgz" : "zip")"
            let outputURL = directoryURL.appendingPathComponent(filename)
            let scratchRoot = fileManager.temporaryDirectory
                .appendingPathComponent("Horizontal-ODB-\(UUID().uuidString)", isDirectory: true)
            let jobURL = scratchRoot.appendingPathComponent(jobName, isDirectory: true)
            try writeODBJob(project: project, board: board, jobName: jobName, to: jobURL, silkscreenClipping: silkscreenClipping)
            if fileManager.fileExists(atPath: outputURL.path) {
                try fileManager.removeItem(at: outputURL)
            }
            switch settings.format {
            case .tgz:
                let entries = try HorizontalArchiveWriter.directoryTreeEntries(root: jobURL, topLevelName: jobName)
                try HorizontalArchiveWriter.targzData(entries: entries).write(to: outputURL)
            case .zip:
                let entries = try HorizontalArchiveWriter.directoryTreeEntries(root: jobURL, topLevelName: jobName)
                try HorizontalArchiveWriter.zipData(entries: entries).write(to: outputURL)
            case .directory:
                break
            }
            try? fileManager.removeItem(at: scratchRoot)
            return outputURL
        }
    }

    /// What a STEP export put with the board, for the status line: " (board
    /// body only)", or what it was with, and how many models it left out for
    /// being small.
    static func stepExportNote(_ settings: HorizontalSTEPExportSettings, report: STEPExportReport) -> String {
        var parts = [String]()
        switch settings.copperLayers {
        case .none: break
        case .outer: parts.append("top and bottom copper")
        case .all: parts.append("all copper layers")
        }
        if settings.include3DModels {
            parts.append("component models")
        }
        guard !parts.isEmpty else {
            return " (board body only)"
        }
        var note = " (with " + parts.joined(separator: " and ")
        if report.omittedComponentCount > 0 {
            let size = String(format: "%g", settings.minimumComponentSizeMM)
            note += ", \(report.omittedComponentCount) smaller than \(size) mm left out"
        }
        return note + ")"
    }

    /// What a STEP export wrote beside the board.
    struct STEPExportReport: Equatable {
        /// Placed models left out for being smaller than the settings'
        /// minimum size in every dimension.
        var omittedComponentCount = 0
    }

    /// One copper layer of a STEP export: its slabs' outlines and holes, in
    /// nanometres, and where they stand, in millimetres.
    struct STEPCopperLayer {
        var layer: Int
        var z: Double
        var thickness: Double
        var fragments: [[[HorizontalPoint]]]
    }

    @discardableResult
    static func exportBoardSTEP(
        project: HorizontalProject,
        settings: HorizontalSTEPExportSettings,
        to url: URL
    ) throws -> STEPExportReport {
        guard let board = project.board?.omittingPackageArtwork() else {
            throw HorizontalExportError("No board loaded.")
        }
        let outline = boardProfile(for: board)?.outline ?? []
        guard outline.count >= 3 else {
            throw HorizontalExportError("No board outline available.")
        }

        let outlinePoints = outline.map { point in
            HNStepPoint(x: point.x / 1_000_000, y: point.y / 1_000_000)
        }
        let minimumHoleDiameter = max(settings.minimumHoleDiameterMM, 0)
        let drilledHoles = (board.holes + board.viaHoles + board.packageHoles)
            .filter { $0.diameter / 1_000_000 >= minimumHoleDiameter }
        let holes = drilledHoles.map { hole in
            HNStepHole(
                x: hole.position.x / 1_000_000,
                y: hole.position.y / 1_000_000,
                diameter: hole.diameter / 1_000_000,
                plated: hole.plated
            )
        }
        let thicknessMM = max(board.totalSubstrateThickness / 1_000_000, 0.2)
        let label = nonEmpty(settings.labelPrefix) ?? project.displayTitle

        // Gather placed component 3D models. C-string storage is held alive until
        // after the export call by `cStringAllocations` (freed in the defer).
        var cStringAllocations = [UnsafeMutablePointer<CChar>]()
        defer { cStringAllocations.forEach { free($0) } }
        func cString(_ value: String) -> UnsafePointer<CChar> {
            let duplicate = strdup(value) ?? UnsafeMutablePointer<CChar>.allocate(capacity: 1)
            cStringAllocations.append(duplicate)
            return UnsafePointer(duplicate)
        }
        func radians(_ horizonAngle: Int) -> Double {
            Double(horizonAngle) / 65_536.0 * Double.pi * 2
        }

        var modelInstances = [HNStepModelInstance]()
        if settings.include3DModels {
            for package in board.packages {
                guard let model = package.model3D else { continue }
                if package.componentDetails?.noPopulate == true { continue }
                let modelPath = model.fileURL.path
                guard !modelPath.isEmpty,
                      FileManager.default.fileExists(atPath: modelPath) else { continue }
                let refdes = nonEmpty(package.componentDetails?.refdes) ?? package.label
                modelInstances.append(HNStepModelInstance(
                    path: cString(modelPath),
                    name: cString(refdes),
                    posX: package.position.x / 1_000_000,
                    posY: package.position.y / 1_000_000,
                    rotation: radians(package.angle),
                    bottom: package.mirrored,
                    offsetX: model.x / 1_000_000,
                    offsetY: model.y / 1_000_000,
                    offsetZ: model.z / 1_000_000,
                    orientRoll: radians(model.roll),
                    orientPitch: radians(model.pitch),
                    orientYaw: radians(model.yaw)
                ))
            }
        }

        // Each copper layer's paths in millimetres, laid end to end as
        // HNStepCopperLayer takes them; the arrays outlive the export call.
        let copperLayers = stepCopperLayers(
            for: board, selection: settings.copperLayers, boardThickness: thicknessMM, holes: drilledHoles
        )
        let copperPoints = copperLayers.map { layer in
            layer.fragments.flatMap { $0.flatMap { $0 } }.map { HNStepPoint(x: $0.x / 1_000_000, y: $0.y / 1_000_000) }
        }
        let copperPathPointCounts = copperLayers.map { layer in
            layer.fragments.flatMap { $0.map { UInt32($0.count) } }
        }
        let copperFragmentPathCounts = copperLayers.map { layer in
            layer.fragments.map { UInt32($0.count) }
        }
        let copperPointBuffers = copperPoints.map { points in
            let buffer = UnsafeMutableBufferPointer<HNStepPoint>.allocate(capacity: max(points.count, 1))
            _ = buffer.initialize(from: points)
            return buffer
        }
        let copperCountBuffers = (copperPathPointCounts + copperFragmentPathCounts).map { counts in
            let buffer = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: max(counts.count, 1))
            _ = buffer.initialize(from: counts)
            return buffer
        }
        defer {
            copperPointBuffers.forEach { $0.deallocate() }
            copperCountBuffers.forEach { $0.deallocate() }
        }
        let nativeCopperLayers = copperLayers.indices.map { index in
            HNStepCopperLayer(
                name: cString(HorizontalBoardLayers.name(for: copperLayers[index].layer)),
                z: copperLayers[index].z,
                thickness: copperLayers[index].thickness,
                points: UnsafePointer(copperPointBuffers[index].baseAddress),
                pathPointCounts: UnsafePointer(copperCountBuffers[index].baseAddress),
                fragmentPathCounts: UnsafePointer(copperCountBuffers[copperLayers.count + index].baseAddress),
                fragmentCount: UInt32(copperLayers[index].fragments.count)
            )
        }
        let minimumModelSize = settings.omitSmallComponents ? max(settings.minimumComponentSizeMM, 0) : 0

        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var report = HNStepExportReport()
        let success = url.path.withCString { pathPointer in
            label.withCString { labelPointer in
                outlinePoints.withUnsafeBufferPointer { outlineBuffer in
                    holes.withUnsafeBufferPointer { holeBuffer in
                        modelInstances.withUnsafeBufferPointer { modelBuffer in
                            nativeCopperLayers.withUnsafeBufferPointer { copperBuffer in
                                var options = HNStepExportOptions(
                                    copperLayers: copperBuffer.baseAddress,
                                    copperLayerCount: UInt32(copperBuffer.count),
                                    minimumModelSize: minimumModelSize
                                )
                                return HNStepExportBoardWithOptions(
                                    pathPointer,
                                    outlineBuffer.baseAddress,
                                    UInt32(outlineBuffer.count),
                                    holeBuffer.baseAddress,
                                    UInt32(holeBuffer.count),
                                    thicknessMM,
                                    labelPointer,
                                    modelBuffer.baseAddress,
                                    UInt32(modelBuffer.count),
                                    &options,
                                    &report
                                )
                            }
                        }
                    }
                }
            }
        }
        guard success else {
            throw HorizontalExportError("OCCT could not write the board STEP file.")
        }
        try HorizontalReproducibleExport.settleSTEP(at: url)
        return STEPExportReport(omittedComponentCount: Int(report.omittedModelCount))
    }

    /// The copper layers a STEP export asks for, top first, each where it
    /// stands on a board body `boardThickness` thick, which is its substrate
    /// alone: the top copper on the body's top face, the bottom copper under
    /// its bottom face, and an inner layer inside the body, under the
    /// substrate of the layers above it. A layer's copper is what its Gerber
    /// file draws, every track, pad, via ring, fill and text made one, less
    /// the holes drilled through the board, so a hole the board leaves out
    /// for being smaller than the minimum diameter leaves the copper whole.
    static func stepCopperLayers(
        for board: HorizontalBoard,
        selection: HorizontalSTEPCopperLayers,
        boardThickness: Double,
        holes: [HorizontalHole]
    ) -> [STEPCopperLayer] {
        guard selection != .none else {
            return []
        }
        let stackup = board.stackupLayers.filter { HorizontalBoardLayers.isCopper($0.layer) }
        let boardLayers = stackup.isEmpty
            ? [HorizontalBoardLayers.topCopper, HorizontalBoardLayers.bottomCopper]
            : Array(Set(stackup.map(\.layer) + [HorizontalBoardLayers.topCopper, HorizontalBoardLayers.bottomCopper]))
        let layers = boardLayers
            .filter { selection == .all || $0 == HorizontalBoardLayers.topCopper || $0 == HorizontalBoardLayers.bottomCopper }
            .sorted(by: >)

        let drills = holes.compactMap(stepDrillOutline)
        return layers.compactMap { layer in
            let stackupThickness = stackup.first { $0.layer == layer }?.copperThickness ?? 0
            let copperThickness = stackupThickness > 0 ? stackupThickness / 1_000_000 : 0.035
            let z: Double
            switch layer {
            case HorizontalBoardLayers.topCopper:
                z = boardThickness
            case HorizontalBoardLayers.bottomCopper:
                z = -copperThickness
            default:
                let above = stackup
                    .filter { $0.layer > layer }
                    .reduce(0) { $0 + max($1.substrateThickness, 0) } / 1_000_000
                z = max(boardThickness - above - copperThickness, 0)
            }
            let fragments = stepCopperFragments(on: layer, of: board, drills: drills)
            guard !fragments.isEmpty else {
                return nil
            }
            return STEPCopperLayer(layer: layer, z: z, thickness: copperThickness, fragments: fragments)
        }
    }

    /// A layer's copper as fragments, each an outline and the holes inside
    /// it: the objects its Gerber file draws made closed paths, strokes as
    /// capsules, outlines counterclockwise and holes clockwise, so filled
    /// non-zero they are what the layer draws, less `drills`, 3 µm in from
    /// every edge.
    private static func stepCopperFragments(
        on layer: Int,
        of board: HorizontalBoard,
        drills: [[HorizontalPoint]]
    ) -> [[[HorizontalPoint]]] {
        var paths = [[HorizontalPoint]]()
        func appendStroke(_ from: HorizontalPoint, _ to: HorizontalPoint, width: Double) {
            if let capsule = gerberApertureCapsule(from: from, to: to, width: width) {
                paths.append(oriented(capsule, counterclockwise: true))
            } else if width > 0 {
                paths.append(circlePath(center: from, radius: width / 2, segments: 24))
            }
        }
        func appendArea(_ outline: [HorizontalPoint], holes: [[HorizontalPoint]]) {
            guard outline.count >= 3 else { return }
            paths.append(oriented(outline, counterclockwise: true))
            paths += holes.filter { $0.count >= 3 }.map { oriented($0, counterclockwise: false) }
        }
        for object in gerberObjects(for: board, layer: layer, outlineWidthMM: 0) {
            switch object {
            case let .line(from, to, width):
                appendStroke(from, to, width: width)
            case let .polyline(points, width):
                for (from, to) in zip(points, points.dropFirst()) {
                    appendStroke(from, to, width: width)
                }
            case let .region(outline, holes), let .fill(outline, holes):
                appendArea(outline, holes: holes)
            }
        }
        guard !paths.isEmpty else {
            return []
        }
        // Shrunk a little, which opens the points where copper narrows to
        // nothing: no hole of a fragment touches its outline or another hole.
        return HorizontalPolygonBoolean.simpleDifference(paths, drills, inset: stepCopperInset)
    }

    /// How much a STEP export's copper is shrunk, in nanometres: more than
    /// the STEP writer lets an arc stand off the chords it draws in their
    /// place (arcMaximumSagitta), so arcs bulging into a gap the shrinking
    /// opened cannot meet.
    static let stepCopperInset = 3_000.0

    /// The outline a hole cuts from copper: a circle as wide as the hole, or a
    /// slot from one end's centre to the other's, its edge outside the
    /// hole's so no copper is left in it.
    private static func stepDrillOutline(_ hole: HorizontalHole) -> [HorizontalPoint]? {
        guard hole.diameter > 0 else {
            return nil
        }
        let segments = 32
        let radius = hole.diameter / 2 / cos(Double.pi / Double(segments))
        if let ends = slotEnds(of: hole),
           let slot = gerberApertureCapsule(from: ends.from, to: ends.to, width: radius * 2, segments: segments / 2) {
            return oriented(slot, counterclockwise: true)
        }
        return circlePath(center: hole.position, radius: radius, segments: segments)
    }

    private static func circlePath(center: HorizontalPoint, radius: Double, segments: Int) -> [HorizontalPoint] {
        (0..<segments).map { index in
            let angle = Double(index) / Double(segments) * Double.pi * 2
            return HorizontalPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        }
    }

    private static func oriented(_ path: [HorizontalPoint], counterclockwise: Bool) -> [HorizontalPoint] {
        (signedArea(path) > 0) == counterclockwise ? path : path.reversed()
    }

    private static func writePDF(
        to url: URL,
        title: String,
        initialPageSize: CGSize = CGSize(width: 842, height: 595),
        render: (CGContext, CGSize) throws -> Void
    ) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var mediaBox = CGRect(origin: .zero, size: initialPageSize)
        guard let context = CGContext(
            url as CFURL,
            mediaBox: &mediaBox,
            [
                kCGPDFContextTitle as String: title,
                kCGPDFContextCreator as String: "Horizontal"
            ] as CFDictionary
        ) else {
            throw HorizontalExportError("Could not create PDF context.")
        }
        try render(context, mediaBox.size)
        context.closePDF()
        try HorizontalReproducibleExport.settlePDF(at: url)
    }

    private static func pdfPageInfo(pageSize: CGSize) -> CFDictionary {
        let mediaBox = CGRect(origin: .zero, size: pageSize)
        let mediaBoxData = withUnsafeBytes(of: mediaBox) { Data($0) } as NSData
        return [kCGPDFContextMediaBox as String: mediaBoxData] as CFDictionary
    }

    private static func pdfPageSize(for bounds: HorizontalRect) -> CGSize {
        CGSize(
            width: max(CGFloat(max(bounds.width, 1)) * pdfPointsPerNanometer, 1),
            height: max(CGFloat(max(bounds.height, 1)) * pdfPointsPerNanometer, 1)
        )
    }

    private static func drawSchematicSheet(
        _ sheet: HorizontalSchematicSheet,
        context: CGContext,
        transform: PDFWorldTransform,
        palette: HorizontalCanvasPalette,
        minimumLineWidthMM: Double
    ) {
        let symbolColor = rgbColor(from: palette.pin)
        let annotationColor = rgbColor(from: palette.pinAnnotation)
        let netColor = rgbColor(from: palette.net)
        let busColor = rgbColor(from: palette.bus)
        let frameColor = rgbColor(from: palette.frame)
        let drawingColor = symbolColor
        let lineWidth = max(minimumLineWidthMM * 1_000_000, 80_000)

        context.setFillColor(rgbColor(from: palette.background).cgColor(alpha: 1))
        context.fill(CGRect(origin: .zero, size: transform.pageSize))

        drawSegments(sheet.frameLines, color: frameColor, width: lineWidth, context: context, transform: transform)
        drawPolygons(sheet.framePolygons, color: frameColor, context: context, transform: transform, fill: false, width: lineWidth)
        drawTexts(sheet.frameTexts, color: frameColor, context: context, transform: transform, width: lineWidth)
        drawSegments(sheet.drawingLines, color: drawingColor, width: lineWidth, context: context, transform: transform)
        drawArcs(sheet.drawingArcs, color: drawingColor, width: lineWidth, context: context, transform: transform)
        drawSegments(sheet.blockSymbolLines, color: symbolColor, width: lineWidth, context: context, transform: transform)
        drawSegments(sheet.blockSymbolPorts, color: symbolColor, width: lineWidth, context: context, transform: transform)
        drawTexts(sheet.blockSymbolTexts, color: annotationColor, context: context, transform: transform, width: lineWidth)
        drawPolygons(sheet.symbolPolygons, color: symbolColor, context: context, transform: transform, fill: false, width: lineWidth)
        drawSegments(sheet.symbolLines, color: symbolColor, width: lineWidth, context: context, transform: transform)
        drawSegments(sheet.symbolPins, color: symbolColor, width: lineWidth, context: context, transform: transform)
        drawCircles(sheet.symbolPinCircles, color: symbolColor, context: context, transform: transform, width: lineWidth)
        drawTexts(sheet.symbolTexts, color: annotationColor, context: context, transform: transform, width: lineWidth)
        drawSegments(sheet.netLines, color: netColor, width: max(lineWidth, 140_000), context: context, transform: transform)
        drawNetLabels(sheet.netLabels, color: netColor, context: context, transform: transform, width: lineWidth)
        drawBusLabels(sheet.busLabels, color: busColor, context: context, transform: transform, width: lineWidth)
        drawSegments(sheet.busRipperLines, color: busColor, width: lineWidth, context: context, transform: transform)
        drawTexts(sheet.busRipperTexts, color: busColor, context: context, transform: transform, width: lineWidth)
        drawSegments(sheet.powerSymbolLines, color: symbolColor, width: lineWidth, context: context, transform: transform)
        drawCircles(sheet.powerSymbolCircles, color: symbolColor, context: context, transform: transform, width: lineWidth)
        drawTexts(sheet.powerSymbolTexts, color: symbolColor, context: context, transform: transform, width: lineWidth)
        drawTexts(sheet.texts, color: drawingColor, context: context, transform: transform, width: lineWidth)
    }

    private static func drawBoard(
        _ board: HorizontalBoard,
        context: CGContext,
        transform: PDFWorldTransform,
        palette: HorizontalCanvasPalette,
        layerSettings: [Int: HorizontalExportLayerSetting],
        minimumLineWidthMM: Double,
        reverseLayers: Bool = false,
        holeDiameter: Double? = nil,
        silkscreenClipping: HorizontalSilkscreenClipping? = nil
    ) {
        context.setFillColor(rgbColor(from: palette.background).cgColor(alpha: 1))
        context.fill(CGRect(origin: .zero, size: transform.pageSize))
        let defaultWidth = max(minimumLineWidthMM * 1_000_000, 80_000)
        let clippedSilk = silkscreenClipping.map { clipping in
            HorizontalSilkscreenClipper.clip(board: board, clipping: clipping)
        } ?? [:]
        func drawClippedSilk(_ id: String, layer: Int?, setting: HorizontalExportLayerSetting) -> Bool {
            guard let layer, let clipped = clippedSilk[layer]?.object(id) else {
                return false
            }
            for fragment in clipped.fragments {
                let contour = HorizontalSilkscreenClipper.bridgedContour(fragment)
                guard contour.count >= 3 else { continue }
                drawPolygonVertices(contour, color: setting.color, context: context, transform: transform, fill: true, width: defaultWidth)
            }
            return true
        }

        // Horizon's `export_pdf` paints one layer at a time, the lowest in
        // the stack first, so what is on top of the board is on top of the
        // drawing; with the layers reversed the bottom of the board is.
        let padFragments = horizonPadOutlineFragments(board.packagePads)
        for setting in paintOrder(of: layerSettings, board: board, reversed: reverseLayers) {
            let layer = setting.layer
            for plane in board.planes where plane.layer == layer {
                for fragment in plane.renderFragments {
                    for path in fragment.paths {
                        drawPolygonVertices(path, color: setting.color, context: context, transform: transform, fill: true, width: defaultWidth, alpha: 0.28)
                    }
                }
            }
            for polygon in board.polygons + board.packagePolygons where polygon.layer == layer {
                if drawClippedSilk(polygon.id, layer: polygon.layer, setting: setting) { continue }
                drawPolygonVertices(polygon.renderVertices(arcPrecision: 32), color: setting.color, context: context, transform: transform, fill: setting.mode == .fill, width: defaultWidth)
            }
            for pad in padFragments where pad.layer == layer {
                for path in pad.paths where path.count >= 3 {
                    drawPolygonVertices(path, color: setting.color, context: context, transform: transform, fill: setting.mode == .fill, width: defaultWidth)
                }
            }
            for via in board.vias {
                if via.copperLayers.contains(layer) {
                    let ring = via.ringOutline()
                    if ring.count >= 3 {
                        drawPolygonVertices(ring, color: setting.color, context: context, transform: transform, fill: setting.mode == .fill, width: defaultWidth)
                    }
                }
                if via.maskLayers.contains(layer) {
                    let opening = via.maskOutline(on: layer)
                    if opening.count >= 3 {
                        drawPolygonVertices(opening, color: setting.color, context: context, transform: transform, fill: setting.mode == .fill, width: defaultWidth)
                    }
                }
            }
            for keepout in board.keepouts where keepout.polygon.layer == layer {
                drawPolygonVertices(keepout.polygon.renderVertices(arcPrecision: 32), color: setting.color, context: context, transform: transform, fill: false, width: defaultWidth, alpha: 0.7)
            }
            for segment in board.tracks + board.netTies + board.lines + board.packageLines where segment.layer == layer {
                if drawClippedSilk(segment.id, layer: segment.layer, setting: setting) { continue }
                drawSegment(segment, color: setting.color, width: max(segment.width, defaultWidth), context: context, transform: transform)
            }
            for arc in board.arcs + board.packageArcs where arc.layer == layer {
                if drawClippedSilk(arc.id, layer: arc.layer, setting: setting) { continue }
                drawArc(arc, color: setting.color, width: max(arc.width, defaultWidth), context: context, transform: transform)
            }
            for decal in board.decals {
                for polygon in decal.polygons where polygon.layer == layer {
                    if drawClippedSilk(polygon.id, layer: polygon.layer, setting: setting) { continue }
                    drawPolygonVertices(polygon.renderVertices(arcPrecision: 32), color: setting.color, context: context, transform: transform, fill: setting.mode == .fill, width: defaultWidth)
                }
                for line in decal.lines where line.layer == layer {
                    if drawClippedSilk(line.id, layer: line.layer, setting: setting) { continue }
                    drawSegment(line, color: setting.color, width: max(line.width, defaultWidth), context: context, transform: transform)
                }
                for arc in decal.arcs where arc.layer == layer {
                    if drawClippedSilk(arc.id, layer: arc.layer, setting: setting) { continue }
                    drawArc(arc, color: setting.color, width: max(arc.width, defaultWidth), context: context, transform: transform)
                }
                for text in decal.texts where text.layer == layer {
                    if drawClippedSilk(text.id, layer: text.layer, setting: setting) { continue }
                    drawText(text, color: setting.color, context: context, transform: transform, width: defaultWidth)
                }
            }
            for text in board.texts + board.packageTexts where text.layer == layer {
                if drawClippedSilk(text.id, layer: text.layer, setting: setting) { continue }
                drawText(text, color: setting.color, context: context, transform: transform, width: defaultWidth)
            }
        }
        // Dimensions and holes go on top whichever way the layers run.
        // (Horizon has them as two more layers above the board's, which its
        // reversed order paints first, under the copper that then hides
        // them.)
        drawDimensions(board.dimensions, color: rgbColor(from: palette.layerColor(for: HorizontalBoardLayers.dimensions)), context: context, transform: transform, width: defaultWidth)
        let holeColor = HorizontalRGBColor(red: 0.95, green: 0.95, blue: 0.95)
        for hole in board.holes + board.viaHoles + board.packageHoles {
            // Horizon's "Holes size: Specified": every hole at the one
            // diameter, a slot keeping its length (`CanvasPDF::img_hole`).
            var drawn = hole
            if let holeDiameter {
                drawn.diameter = holeDiameter
            }
            if drawn.shape == .slot, drawn.effectiveLength > drawn.diameter {
                drawPolygonVertices(drawn.outlinePoints(precision: 32), color: holeColor, context: context, transform: transform, fill: false, width: defaultWidth)
            } else {
                drawCircle(center: drawn.position, radius: drawn.diameter / 2, color: holeColor, context: context, transform: transform, width: defaultWidth)
            }
        }
    }

    /// The enabled layers of a board drawing in the order they are painted,
    /// as Horizon's `export_pdf` sorts them: by where each lies in the stack
    /// (`LayerProvider::get_layer_position`: a user layer where the board
    /// puts it, any other at its own number), the lowest first, or the
    /// highest first when `reversed`.
    static func paintOrder(
        of layerSettings: [Int: HorizontalExportLayerSetting],
        board: HorizontalBoard,
        reversed: Bool
    ) -> [HorizontalExportLayerSetting] {
        let userPositions = board.userLayers.reduce(into: [Int: Double]()) { $0[$1.id] = $1.position ?? Double($1.id) }
        func position(_ layer: Int) -> Double {
            userPositions[layer] ?? Double(layer)
        }
        let ascending = layerSettings.values.filter(\.enabled).sorted {
            let a = position($0.layer), b = position($1.layer)
            return a == b ? $0.layer < $1.layer : a < b
        }
        return reversed ? ascending.reversed() : ascending
    }

    private static func writeCSV(_ rows: [[String]], to url: URL) throws {
        let csv = rows.map { row in
            row.map(csvEscaped).joined(separator: ",")
        }.joined(separator: "\n") + "\n"
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(csv.utf8).write(to: url, options: [.atomic])
    }

    private static func csvEscaped(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return value
    }

    private static func orderedBOMColumns(_ selected: Set<HorizontalBOMColumn>) -> [HorizontalBOMColumn] {
        let columns = HorizontalBOMColumn.allCases.filter { selected.contains($0) }
        return columns.isEmpty ? [.quantity, .mpn, .value, .manufacturer, .refdes] : columns
    }

    private static func orderedPnPColumns(_ selected: Set<HorizontalPnPColumn>) -> [HorizontalPnPColumn] {
        let columns = HorizontalPnPColumn.allCases.filter { selected.contains($0) }
        return columns.isEmpty ? [.refdes, .x, .y, .angle, .side] : columns
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func nonBlankPreservingWhitespace(_ value: String?) -> String? {
        guard let value else {
            return nil
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
    }

    private static func normalizedID(_ id: String) -> String {
        id.lowercased()
    }

    private static func schematicBounds(for sheet: HorizontalSchematicSheet) -> HorizontalRect {
        var points = [HorizontalPoint]()
        points += sheet.frameLines.flatMap { [$0.from, $0.to] }
        points += sheet.framePolygons.flatMap { $0.renderVertices(arcPrecision: 32) }
        points += sheet.frameTexts.flatMap(\.renderBoundsPoints)
        points += sheet.drawingLines.flatMap { [$0.from, $0.to] }
        points += sheet.drawingArcs.flatMap { $0.polyline() }
        points += sheet.blockSymbolLines.flatMap { [$0.from, $0.to] }
        points += sheet.blockSymbolPorts.flatMap { [$0.from, $0.to] }
        points += sheet.blockSymbolTexts.flatMap(\.renderBoundsPoints)
        points += sheet.symbolPolygons.flatMap { $0.renderVertices(arcPrecision: 32) }
        points += sheet.symbolLines.flatMap { [$0.from, $0.to] }
        points += sheet.symbolPins.flatMap { [$0.from, $0.to] }
        points += sheet.symbolPinCircles.flatMap { circleBoundsPoints(center: $0.center, radius: $0.radius) }
        points += sheet.symbolTexts.flatMap(\.renderBoundsPoints)
        points += sheet.netLines.flatMap { [$0.from, $0.to] }
        points += sheet.netLabels.flatMap { labelBoundsPoints(id: $0.id, text: $0.text, position: $0.position, size: $0.size, orientation: $0.orientation) }
        points += sheet.busLabels.flatMap { labelBoundsPoints(id: $0.id, text: $0.text, position: $0.position, size: $0.size, orientation: $0.orientation) }
        points += sheet.busRipperLines.flatMap { [$0.from, $0.to] }
        points += sheet.busRipperTexts.flatMap(\.renderBoundsPoints)
        points += sheet.powerSymbolLines.flatMap { [$0.from, $0.to] }
        points += sheet.powerSymbolCircles.flatMap { circleBoundsPoints(center: $0.center, radius: $0.radius) }
        points += sheet.powerSymbolTexts.flatMap(\.renderBoundsPoints)
        points += sheet.texts.flatMap(\.renderBoundsPoints)
        let bounds = HorizontalRect(points: points)
        return bounds.isEmpty ? sheet.bounds : bounds
    }

    private static func schematicPageBounds(for sheet: HorizontalSchematicSheet) -> HorizontalRect {
        let framePoints = sheet.frameLines.flatMap { [$0.from, $0.to] }
            + sheet.framePolygons.flatMap { $0.renderVertices(arcPrecision: 32) }
        let frameBounds = HorizontalRect(points: framePoints)
        if !frameBounds.isEmpty && frameBounds.width > 0 && frameBounds.height > 0 {
            return frameBounds
        }

        let contentBounds = schematicBounds(for: sheet)
        if !contentBounds.isEmpty {
            return contentBounds.padded(0.02)
        }
        return sheet.bounds
    }

    private static func drawSegments(
        _ segments: [HorizontalSegment],
        color: HorizontalRGBColor,
        width: Double,
        context: CGContext,
        transform: PDFWorldTransform
    ) {
        for segment in segments {
            drawSegment(segment, color: color, width: max(segment.width, width), context: context, transform: transform)
        }
    }

    private static func drawSegment(
        _ segment: HorizontalSegment,
        color: HorizontalRGBColor,
        width: Double,
        context: CGContext,
        transform: PDFWorldTransform,
        alpha: CGFloat = 1
    ) {
        if let arc = segment.arc {
            drawArc(arc, color: color, width: width, context: context, transform: transform, alpha: alpha)
            return
        }

        context.saveGState()
        context.setStrokeColor(color.cgColor(alpha: alpha))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(max(transform.length(width), 0.35))
        context.move(to: transform.point(segment.from))
        context.addLine(to: transform.point(segment.to))
        context.strokePath()
        context.restoreGState()
    }

    private static func drawArcs(
        _ arcs: [HorizontalArc],
        color: HorizontalRGBColor,
        width: Double,
        context: CGContext,
        transform: PDFWorldTransform
    ) {
        for arc in arcs {
            drawArc(arc, color: color, width: max(arc.width, width), context: context, transform: transform)
        }
    }

    private static func drawArc(
        _ arc: HorizontalArc,
        color: HorizontalRGBColor,
        width: Double,
        context: CGContext,
        transform: PDFWorldTransform,
        alpha: CGFloat = 1
    ) {
        drawPolyline(arc.polyline(), color: color, width: width, context: context, transform: transform, alpha: alpha)
    }

    private static func drawPolyline(
        _ points: [HorizontalPoint],
        color: HorizontalRGBColor,
        width: Double,
        context: CGContext,
        transform: PDFWorldTransform,
        alpha: CGFloat = 1
    ) {
        guard let first = points.first else {
            return
        }
        context.saveGState()
        context.setStrokeColor(color.cgColor(alpha: alpha))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(max(transform.length(width), 0.35))
        context.move(to: transform.point(first))
        for point in points.dropFirst() {
            context.addLine(to: transform.point(point))
        }
        context.strokePath()
        context.restoreGState()
    }

    private static func drawPolygons(
        _ polygons: [HorizontalPolygon],
        color: HorizontalRGBColor,
        context: CGContext,
        transform: PDFWorldTransform,
        fill: Bool,
        width: Double
    ) {
        for polygon in polygons {
            drawPolygonVertices(
                polygon.renderVertices(arcPrecision: 32),
                color: color,
                context: context,
                transform: transform,
                fill: fill,
                width: width
            )
        }
    }

    private static func drawPolygonVertices(
        _ vertices: [HorizontalPoint],
        color: HorizontalRGBColor,
        context: CGContext,
        transform: PDFWorldTransform,
        fill: Bool,
        width: Double,
        alpha: CGFloat = 1
    ) {
        guard let first = vertices.first else {
            return
        }
        context.saveGState()
        context.setLineJoin(.round)
        context.setStrokeColor(color.cgColor(alpha: alpha))
        context.setFillColor(color.cgColor(alpha: alpha))
        context.setLineWidth(max(transform.length(width), 0.35))
        context.move(to: transform.point(first))
        for vertex in vertices.dropFirst() {
            context.addLine(to: transform.point(vertex))
        }
        context.closePath()
        if fill {
            context.fillPath()
        } else {
            context.strokePath()
        }
        context.restoreGState()
    }

    private static func drawCircles(
        _ circles: [HorizontalCircle],
        color: HorizontalRGBColor,
        context: CGContext,
        transform: PDFWorldTransform,
        width: Double
    ) {
        for circle in circles {
            drawCircle(center: circle.center, radius: circle.radius, color: color, context: context, transform: transform, width: width)
        }
    }

    private static func drawCircle(
        center: HorizontalPoint,
        radius: Double,
        color: HorizontalRGBColor,
        context: CGContext,
        transform: PDFWorldTransform,
        width: Double,
        fill: Bool = false,
        alpha: CGFloat = 1
    ) {
        let screenCenter = transform.point(center)
        let screenRadius = max(transform.length(radius), 0.2)
        let rect = CGRect(
            x: screenCenter.x - screenRadius,
            y: screenCenter.y - screenRadius,
            width: screenRadius * 2,
            height: screenRadius * 2
        )
        context.saveGState()
        context.setStrokeColor(color.cgColor(alpha: alpha))
        context.setFillColor(color.cgColor(alpha: alpha))
        context.setLineWidth(max(transform.length(width), 0.35))
        if fill {
            context.fillEllipse(in: rect)
        } else {
            context.strokeEllipse(in: rect)
        }
        context.restoreGState()
    }

    /// The lines a dimension is drawn with, as the canvas draws it: the two
    /// extension lines, the measuring line (broken for its label where the
    /// label fits between the arrows) and the arrowheads. Its label is
    /// `labelText`. The board drawing, the DXF and the Gerber and ODB
    /// Dimensions layer draw these.
    private static func dimensionLines(_ dimension: HorizontalDimension) -> [(HorizontalPoint, HorizontalPoint)] {
        let geometry = dimension.measurementGeometry
        let vector = geometry.p1Projected - geometry.p0Projected
        let length = hypot(vector.x, vector.y)
        guard length > 0 else {
            return []
        }

        let direction = vector.normalized
        let normal = geometry.normal
        let sign = dimension.labelDistance >= 0 ? 1.0 : -1.0
        let q0 = geometry.p0Projected + normal * dimension.labelDistance
        let q1 = geometry.p1Projected + normal * dimension.labelDistance
        let extensionLength = dimension.labelDistance + sign * dimension.labelSize / 2

        var lines = [
            (dimension.p0, geometry.p0Projected + normal * extensionLength),
            (dimension.p1, geometry.p1Projected + normal * extensionLength)
        ]

        let labelWidth = HorizontalOutlineTextRenderer.textWidth(
            dimension.label,
            font: .simplex,
            size: dimension.labelSize
        )
        let center = q0 + vector * 0.5
        let lineGap = labelWidth / 2 + dimension.labelSize * 0.45
        let labelFitsBetweenArrows = labelWidth + dimension.labelSize * 2 <= length

        if !labelFitsBetweenArrows {
            lines.append((q0, q1))
        } else {
            lines.append((q0, center - direction * lineGap))
            lines.append((center + direction * lineGap, q1))
        }

        let arrowMul = length > dimension.labelSize * 2 ? 1.0 : -1.0
        let angle = atan2(direction.y, direction.x)
        let size = dimension.labelSize
        for (origin, arrowDirection) in [(q0, arrowMul), (q1, -arrowMul)] {
            lines.append((origin, origin + rotate(HorizontalPoint(x: arrowDirection * size, y: size / 2), angle: angle)))
            lines.append((origin, origin + rotate(HorizontalPoint(x: arrowDirection * size, y: -size / 2), angle: angle)))
        }
        return lines
    }

    private static func drawDimensions(
        _ dimensions: [HorizontalDimension],
        color: HorizontalRGBColor,
        context: CGContext,
        transform: PDFWorldTransform,
        width: Double
    ) {
        let lineWidth = max(width, 70_000)
        for dimension in dimensions {
            for (from, to) in dimensionLines(dimension) {
                drawDimensionLine(from: from, to: to, color: color, width: lineWidth, context: context, transform: transform)
            }
            if let labelText = dimension.labelText {
                drawText(labelText, color: color, context: context, transform: transform, width: lineWidth)
            }
        }
    }

    private static func drawDimensionLine(
        from: HorizontalPoint,
        to: HorizontalPoint,
        color: HorizontalRGBColor,
        width: Double,
        context: CGContext,
        transform: PDFWorldTransform
    ) {
        drawSegment(
            HorizontalSegment(id: "dimension", from: from, to: to, width: width, layer: nil),
            color: color,
            width: width,
            context: context,
            transform: transform,
            alpha: 0.72
        )
    }

    private static func appendDXFDimensions(
        _ dimensions: [HorizontalDimension],
        writer: inout HorizontalDXFWriter,
        width: Double
    ) {
        let color = HorizontalRGBColor(red: 0, green: 0, blue: 0)
        let lineWidth = max(width, 70_000)
        for dimension in dimensions {
            let labelLines = dimension.labelText.map(HorizontalOutlineTextRenderer.outlineSegments(for:)) ?? []
            for (from, to) in dimensionLines(dimension) + labelLines {
                writer.addPolyline([from, to], layer: "Dimensions", color: color, width: lineWidth)
            }
        }
    }

    private static func rotate(_ point: HorizontalPoint, angle: Double) -> HorizontalPoint {
        HorizontalPoint(
            x: point.x * cos(angle) - point.y * sin(angle),
            y: point.x * sin(angle) + point.y * cos(angle)
        )
    }

    private static func drawTexts(
        _ texts: [HorizontalText],
        color: HorizontalRGBColor,
        context: CGContext,
        transform: PDFWorldTransform,
        width: Double
    ) {
        for text in texts {
            drawText(text, color: color, context: context, transform: transform, width: width)
        }
    }

    private static func drawText(
        _ text: HorizontalText,
        color: HorizontalRGBColor,
        context: CGContext,
        transform: PDFWorldTransform,
        width: Double
    ) {
        let segments = HorizontalOutlineTextRenderer.outlineSegments(for: text)
        for (from, to) in segments {
            drawSegment(
                HorizontalSegment(id: "\(text.id)/stroke", from: from, to: to, width: max(text.width, width), layer: text.layer, netID: text.netID),
                color: color,
                width: max(text.width, width),
                context: context,
                transform: transform
            )
        }
    }

    private static func drawNetLabels(
        _ labels: [HorizontalSchematicNetLabel],
        color: HorizontalRGBColor,
        context: CGContext,
        transform: PDFWorldTransform,
        width: Double
    ) {
        for label in labels {
            drawFlagLabel(
                id: label.id,
                text: label.text,
                position: label.position,
                size: label.size,
                orientation: label.orientation,
                netID: label.netID,
                color: color,
                context: context,
                transform: transform,
                width: width
            )
        }
    }

    private static func drawBusLabels(
        _ labels: [HorizontalBusLabel],
        color: HorizontalRGBColor,
        context: CGContext,
        transform: PDFWorldTransform,
        width: Double
    ) {
        for label in labels {
            drawFlagLabel(
                id: label.id,
                text: label.text,
                position: label.position,
                size: label.size,
                orientation: label.orientation,
                netID: label.netID,
                color: color,
                context: context,
                transform: transform,
                width: width
            )
        }
    }

    private static func drawFlagLabel(
        id: String,
        text labelText: String,
        position: HorizontalPoint,
        size: Double,
        orientation: String,
        netID: String?,
        color: HorizontalRGBColor,
        context: CGContext,
        transform: PDFWorldTransform,
        width: Double
    ) {
        let text = flagLabelText(
            id: id,
            text: labelText,
            position: position,
            size: size,
            orientation: orientation,
            netID: netID,
            width: width
        )
        let (min, max) = labelBounds(for: text)
        let points = flagPoints(position: position, min: min, max: max, orientation: orientation)
        drawPolygonVertices(points, color: color, context: context, transform: transform, fill: true, width: width, alpha: 0.08)
        drawPolyline(points, color: color, width: width, context: context, transform: transform)
        drawText(text, color: color, context: context, transform: transform, width: width)
    }

    private static func flagLabelText(
        id: String,
        text labelText: String,
        position: HorizontalPoint,
        size: Double,
        orientation: String,
        netID: String?,
        width: Double
    ) -> HorizontalText {
        HorizontalText(
            id: "\(id)/label-text",
            text: labelText,
            position: position + labelTextShift(size: size, orientation: orientation),
            size: size,
            layer: nil,
            netID: netID,
            angle: textAngle(forOrientation: orientation),
            width: width,
            origin: .center,
            font: .simplex
        )
    }

    private static func labelBounds(for text: HorizontalText) -> (HorizontalPoint, HorizontalPoint) {
        let segments = HorizontalOutlineTextRenderer.outlineSegments(for: text)
        let points = [text.position] + segments.flatMap { [$0.0, $0.1] }
        let bounds = HorizontalRect(points: points)
        let enlarge = text.size / 4
        return (
            HorizontalPoint(x: bounds.minX - enlarge, y: bounds.minY - enlarge),
            HorizontalPoint(x: bounds.maxX + enlarge, y: bounds.maxY + enlarge)
        )
    }

    private static func labelBoundsPoints(
        id: String,
        text labelText: String,
        position: HorizontalPoint,
        size: Double,
        orientation: String
    ) -> [HorizontalPoint] {
        let text = flagLabelText(
            id: id,
            text: labelText,
            position: position,
            size: size,
            orientation: orientation,
            netID: nil,
            width: 0
        )
        let (min, max) = labelBounds(for: text)
        return flagBoundsPoints(position: position, min: min, max: max)
    }

    private static func flagBoundsPoints(position: HorizontalPoint, min: HorizontalPoint, max: HorizontalPoint) -> [HorizontalPoint] {
        [
            position,
            min,
            max,
            HorizontalPoint(x: min.x, y: max.y),
            HorizontalPoint(x: max.x, y: min.y)
        ]
    }

    private static func flagPoints(
        position: HorizontalPoint,
        min: HorizontalPoint,
        max: HorizontalPoint,
        orientation: String
    ) -> [HorizontalPoint] {
        let topLeft = HorizontalPoint(x: min.x, y: max.y)
        let bottomRight = HorizontalPoint(x: max.x, y: min.y)
        switch orientation {
        case "left":
            return [min, topLeft, max, position, bottomRight, min]
        case "up":
            return [position, min, topLeft, max, bottomRight, position]
        case "down":
            return [position, max, bottomRight, min, topLeft, position]
        default:
            return [max, bottomRight, min, position, topLeft, max]
        }
    }

    private static func circleBoundsPoints(center: HorizontalPoint, radius: Double) -> [HorizontalPoint] {
        [
            HorizontalPoint(x: center.x - radius, y: center.y - radius),
            HorizontalPoint(x: center.x + radius, y: center.y + radius)
        ]
    }

    private static func labelTextShift(size: Double, orientation: String) -> HorizontalPoint {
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

    private static func textAngle(forOrientation orientation: String) -> Int {
        switch orientation {
        case "up":
            return 16_384
        case "left":
            return 32_768
        case "down":
            return 49_152
        default:
            return 0
        }
    }

    private static func gerberObjects(
        for board: HorizontalBoard,
        layer targetLayer: Int,
        outlineWidthMM: Double,
        silkscreenClipping: HorizontalSilkscreenClipping? = nil,
        excludingPads excludedPads: Set<String> = [],
        includingNetCopper: Bool = true
    ) -> [GerberPrimitive] {
        let defaultWidth = max(outlineWidthMM * 1_000_000, 10_000)
        var objects = [GerberPrimitive]()

        // Silkscreen clipped to the solder mask goes out as regions; every
        // object the clipping left alone goes out exactly as before.
        let clippedSilk = silkscreenClipping.flatMap { clipping in
            HorizontalSilkscreenClipper.clippedLayer(targetLayer, board: board, clipping: clipping)
        }
        func appendClippedSilk(_ id: String) -> Bool {
            guard let clipped = clippedSilk?.object(id) else {
                return false
            }
            for fragment in clipped.fragments {
                let contour = HorizontalSilkscreenClipper.bridgedContour(fragment)
                if contour.count >= 3 {
                    objects.append(.region(contour))
                }
            }
            return true
        }

        func appendText(_ text: HorizontalText) {
            guard text.layer == targetLayer else {
                return
            }
            if appendClippedSilk(text.id) {
                return
            }
            let width = max(text.width, defaultWidth)
            for (from, to) in HorizontalOutlineTextRenderer.outlineSegments(for: text) {
                objects.append(.line(from, to, width))
            }
        }

        // A plane fragment's first path is its outline and the rest are its
        // holes. The fills lead the layer, larger outlines first, so a fill
        // inside another's hole comes after it (see GerberPrimitive.fill).
        let fills = board.planes
            .filter { includingNetCopper && $0.layer == targetLayer }
            .flatMap(\.renderFragments)
            .compactMap { fragment -> (outline: [HorizontalPoint], holes: [[HorizontalPoint]])? in
                guard let outline = fragment.paths.first, outline.count >= 3 else { return nil }
                return (outline, fragment.paths.dropFirst().filter { $0.count >= 3 })
            }
        for fill in fills.sorted(by: { abs(signedArea($0.outline)) > abs(signedArea($1.outline)) }) {
            objects.append(.fill(fill.outline, holes: fill.holes))
        }
        for polygon in board.polygons + board.packagePolygons where polygon.layer == targetLayer {
            if appendClippedSilk(polygon.id) { continue }
            // The outline is where the board is cut, so it is drawn as its
            // edges at the outline width, as Horizon's CanvasGerber draws an
            // outline or outline notes polygon; filled, it read as a solid
            // board-sized region.
            if HorizontalBoardLayers.isOutline(targetLayer) {
                for index in polygon.polygonVertices.indices {
                    let edge = polygon.edgePolyline(at: index, arcPrecision: 32)
                    if edge.count == 2 {
                        objects.append(.line(edge[0], edge[1], defaultWidth))
                    } else if edge.count > 2 {
                        objects.append(.polyline(edge, defaultWidth))
                    }
                }
                continue
            }
            let vertices = polygon.renderVertices(arcPrecision: 32)
            guard vertices.count >= 3 else { continue }
            objects.append(.region(vertices))
        }
        let pads = excludedPads.isEmpty ? board.packagePads : board.packagePads.filter { !excludedPads.contains($0.id) }
        for pad in horizonPadOutlineFragments(pads) where pad.layer == targetLayer {
            guard let outline = pad.paths.first, outline.count >= 3 else { continue }
            objects.append(.region(outline, holes: pad.paths.dropFirst().filter { $0.count >= 3 }))
        }
        // Via annular rings. A via's padstack copper is a circle of its
        // diameter on every copper layer of its span (Horizon's via padstacks
        // put the same `via_diameter` circle on top, inner and bottom), so the
        // ring goes on exactly the layers the canvas renders it on.
        for via in board.vias where includingNetCopper && via.copperLayers.contains(targetLayer) {
            let ring = via.ringOutline()
            guard ring.count >= 3 else { continue }
            objects.append(.region(ring))
        }
        // Via solder-mask openings: the padstack's expanded mask circle, on
        // the mask files exactly as the canvas shows it. maskOutline is empty
        // for every non-mask target layer and for tented vias.
        for via in board.vias {
            let opening = via.maskOutline(on: targetLayer)
            guard opening.count >= 3 else { continue }
            objects.append(.region(opening))
        }
        // Keepouts are design-rule regions, not copper or artwork: Horizon's
        // Gerber export skips them, so they never reach fabrication output.
        for segment in (includingNetCopper ? board.tracks : []) + board.netTies + board.lines + board.packageLines where segment.layer == targetLayer {
            if appendClippedSilk(segment.id) { continue }
            if let arc = segment.arc {
                objects.append(.polyline(arc.polyline(), max(segment.width, defaultWidth)))
            } else {
                objects.append(.line(segment.from, segment.to, max(segment.width, defaultWidth)))
            }
        }
        for arc in board.arcs where arc.layer == targetLayer {
            if appendClippedSilk(arc.id) { continue }
            objects.append(.polyline(arc.polyline(), max(arc.width, defaultWidth)))
        }
        for arc in board.packageArcs where arc.layer == targetLayer {
            if appendClippedSilk(arc.id) { continue }
            objects.append(.polyline(arc.polyline(), max(arc.width, defaultWidth)))
        }
        for decal in board.decals {
            for polygon in decal.polygons where polygon.layer == targetLayer {
                if appendClippedSilk(polygon.id) { continue }
                let vertices = polygon.renderVertices(arcPrecision: 32)
                guard vertices.count >= 3 else { continue }
                objects.append(.region(vertices))
            }
            for line in decal.lines where line.layer == targetLayer {
                if appendClippedSilk(line.id) { continue }
                objects.append(.line(line.from, line.to, max(line.width, defaultWidth)))
            }
            for arc in decal.arcs where arc.layer == targetLayer {
                if appendClippedSilk(arc.id) { continue }
                objects.append(.polyline(arc.polyline(), max(arc.width, defaultWidth)))
            }
            decal.texts.forEach(appendText)
        }
        (board.texts + board.packageTexts).forEach(appendText)
        // Dimensions belong to no board layer. Their own layer draws them as
        // the canvas does, at the outline width (Horizon draws them 10 µm
        // wide).
        if targetLayer == HorizontalBoardLayers.dimensions {
            for dimension in board.dimensions {
                for (from, to) in dimensionLines(dimension) {
                    objects.append(.line(from, to, defaultWidth))
                }
                if let label = dimension.labelText {
                    let width = max(label.width, defaultWidth)
                    for (from, to) in HorizontalOutlineTextRenderer.outlineSegments(for: label) {
                        objects.append(.line(from, to, width))
                    }
                }
            }
        }
        return objects
    }

    private static func writeGerberLayer(_ objects: [GerberPrimitive], layerName: String, attributes: [String], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var widths = Set<Double>()
        for object in objects {
            switch object {
            case .line(_, _, let width), .polyline(_, let width):
                widths.insert(max(width, 10_000))
            case .region, .fill:
                break
            }
        }
        let sortedWidths = widths.sorted()
        var apertureCodes = [Double: Int]()
        for (index, width) in sortedWidths.enumerated() {
            apertureCodes[width] = 10 + index
        }

        // The X2 attributes belong in the header, before the first
        // operation code.
        var lines = ["G04 Horizontal \(HorizontalGerberFileAttributes.string(layerName))*"] + attributes + [
            "%FSLAX46Y46*%",
            "%MOMM*%",
            "%LPD*%"
        ]
        for width in sortedWidths {
            let code = apertureCodes[width] ?? 10
            lines.append("%ADD\(code)C,\(String(format: "%.6f", width / 1_000_000))*%")
        }
        lines.append("G01*")

        func coordinate(_ point: HorizontalPoint) -> String {
            "X\(Int64(point.x.rounded()))Y\(Int64(point.y.rounded()))"
        }

        func selectAperture(_ width: Double) {
            let normalizedWidth = max(width, 10_000)
            let code = apertureCodes[normalizedWidth] ?? apertureCodes[sortedWidths.min() ?? normalizedWidth] ?? 10
            lines.append("D\(code)*")
        }

        func appendRegion(_ points: [HorizontalPoint]) {
            guard let first = points.first else {
                return
            }
            lines.append("G36*")
            lines.append("\(coordinate(first))D02*")
            for point in points.dropFirst() {
                lines.append("\(coordinate(point))D01*")
            }
            lines.append("\(coordinate(first))D01*")
            lines.append("G37*")
        }

        // Clear polarity takes its hole out of everything drawn before it, so
        // only the fills that lead the layer use it, as Horizon's GerberWriter
        // writes plane fragments: outline dark, holes clear. A region with
        // holes anywhere else goes out as one contour bridged to its holes.
        var clear = false
        func setClear(_ value: Bool) {
            if clear != value {
                lines.append(value ? "%LPC*%" : "%LPD*%")
                clear = value
            }
        }
        var fillsLead = true
        for object in objects {
            if case .fill(let outline, let holes) = object, fillsLead {
                setClear(false)
                appendRegion(outline)
                if !holes.isEmpty {
                    setClear(true)
                    holes.forEach(appendRegion)
                }
                continue
            }
            fillsLead = false
            setClear(false)
            switch object {
            case .line(let from, let to, let width):
                selectAperture(width)
                lines.append("\(coordinate(from))D02*")
                lines.append("\(coordinate(to))D01*")
            case .polyline(let points, let width):
                guard let first = points.first else {
                    continue
                }
                selectAperture(width)
                lines.append("\(coordinate(first))D02*")
                for point in points.dropFirst() {
                    lines.append("\(coordinate(point))D01*")
                }
            case .region(let points, let holes), .fill(let points, let holes):
                appendRegion(holes.isEmpty ? points : HorizontalSilkscreenClipper.bridgedContour([points] + holes))
            }
        }
        setClear(false)
        lines.append("M02*")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: [.atomic])
    }

    /// The through holes in one file, or plated and unplated in two, and each
    /// blind or buried via span in a file of its own whatever the mode, as
    /// Horizon's GerberExporter::get_drill_writer sorts them: a fab drills a
    /// span from its own layers, so its holes can't share a file with the
    /// through holes. Every hole went in the one file.
    private static func writeDrillFiles(
        board: HorizontalBoard,
        settings: HorizontalGerberExportSettings,
        prefix: String,
        innerLayerCount: Int,
        softwareVersion: String?,
        to directoryURL: URL
    ) throws -> [URL] {
        let viaSpans = viaHoleSpans(of: board)
        var through = [DrillHit]()
        var bySpan = [HorizontalViaSpan: [DrillHit]]()
        for hole in board.holes + board.viaHoles + board.packageHoles where hole.diameter > 0 {
            let hit = DrillHit(position: hole.position, diameter: hole.diameter, plated: hole.plated, slot: slotEnds(of: hole))
            let span = viaSpans[hole.id.lowercased()] ?? .through
            if span.isThrough {
                through.append(hit)
            } else {
                bySpan[span, default: []].append(hit)
            }
        }

        func write(_ hits: [DrillHit], span: HorizontalViaSpan, suffix: String) throws -> URL? {
            guard !hits.isEmpty else {
                return nil
            }
            let url = directoryURL.appendingPathComponent("\(prefix)\(suffix)")
            let plated: Bool? = hits.allSatisfy(\.plated) ? true : hits.contains(where: \.plated) ? nil : false
            let comments = HorizontalGerberFileAttributes.drillHeader(
                span: span, plated: plated, innerLayerCount: innerLayerCount, softwareVersion: softwareVersion
            )
            try writeExcellon(hits, comments: comments, to: url)
            return url
        }

        var written: [URL?]
        switch settings.drillMode {
        case .merged:
            written = [try write(through, span: .through, suffix: settings.drillPTHSuffix)]
        case .individual:
            written = try [
                write(through.filter(\.plated), span: .through, suffix: settings.drillPTHSuffix),
                write(through.filter { !$0.plated }, span: .through, suffix: settings.drillNPTHSuffix)
            ]
        }
        for span in bySpan.keys.sorted(by: { ($0.start, $0.end) > ($1.start, $1.end) }) {
            let suffix = settings.spanDrills.first { $0.span == span }?.suffix
                ?? HorizontalExportSettings.defaultDrillSuffix(for: span)
            written.append(try write(bySpan[span] ?? [], span: span, suffix: suffix))
        }
        return written.compactMap { $0 }
    }

    private static func writeExcellon(_ hits: [DrillHit], comments: [String], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let sortedDiameters = Array(Set(hits.map(\.diameter))).sorted()
        let toolCodes = Dictionary(uniqueKeysWithValues: sortedDiameters.enumerated().map { index, diameter in
            (diameter, index + 1)
        })
        var lines = ["M48"] + comments + ["METRIC,TZ"]
        for diameter in sortedDiameters {
            let code = toolCodes[diameter] ?? 1
            lines.append("T\(String(format: "%02d", code))C\(String(format: "%.4f", diameter / 1_000_000))")
        }
        lines.append("%")
        for diameter in sortedDiameters {
            let code = toolCodes[diameter] ?? 1
            lines.append("T\(String(format: "%02d", code))")
            for hit in hits where hit.diameter == diameter {
                // A slot is drilled from one end's centre to the other's
                // (G85), as Horizon's ExcellonWriter writes it; drilled at
                // its centre alone, it came out a round hole.
                if let slot = hit.slot {
                    lines.append(String(
                        format: "X%.4fY%.4fG85X%.4fY%.4f",
                        slot.from.x / 1_000_000, slot.from.y / 1_000_000, slot.to.x / 1_000_000, slot.to.y / 1_000_000
                    ))
                } else {
                    lines.append(String(format: "X%.4fY%.4f", hit.position.x / 1_000_000, hit.position.y / 1_000_000))
                }
            }
        }
        lines.append("M30")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: [.atomic])
    }

    private static func writeODBJob(
        project: HorizontalProject,
        board: HorizontalBoard,
        jobName: String,
        to jobURL: URL,
        silkscreenClipping: HorizontalSilkscreenClipping? = nil
    ) throws {
        try FileManager.default.createDirectory(at: jobURL, withIntermediateDirectories: true)
        let stepName = odbLegalEntityName(project.displayTitle.isEmpty ? "pcb" : project.displayTitle)
        let layerIDs = boardLayerIDs(for: board)
        // A layer's name is its directory and its matrix key, so two layers
        // may not share one (a user layer called Outline, say).
        var usedNames = Set<String>()
        func uniqueName(_ baseName: String) -> String {
            var name = baseName
            var suffix = 2
            while !usedNames.insert(name).inserted {
                name = "\(baseName)_\(suffix)"
                suffix += 1
            }
            return name
        }
        let assembly = HorizontalODBAssembly(board: board) { odbLayerName(for: $0, board: board) }
        let netCopper = HorizontalODBNets(board: board)
        // Each layer's pads, the parts' then the vias', then the tracks and
        // planes, then the rest, so a feature's index is known before the
        // file is written.
        let layers = layerIDs.compactMap { layer -> ODBLayer? in
            let objects = (netCopper.objectsByLayer[layer] ?? []) + gerberObjects(
                for: board, layer: layer, outlineWidthMM: 0.01, silkscreenClipping: silkscreenClipping,
                excludingPads: assembly.padPolygonIDs, includingNetCopper: false
            )
            let pads = (assembly.padsByLayer[layer] ?? []) + (netCopper.viaPadsByLayer[layer] ?? [])
            guard !objects.isEmpty || !pads.isEmpty else {
                return nil
            }
            return ODBLayer(
                name: uniqueName(odbLayerName(for: layer, board: board)), type: odbLayerType(for: layer),
                context: odbLayerContext(for: layer), objects: objects, pads: pads
            )
        }
        // A drill layer for each span of copper holes run through, named
        // for its ends as Horizon's get_drills_layer_name names it, follows
        // the board's layers, and the drawings come last, as in Horizon's
        // matrix.
        let drillLayers = odbDrills(for: board).map { span, drills in
            let start = odbLayerName(for: span.start, board: board)
            let end = odbLayerName(for: span.end, board: board)
            return ODBLayer(name: uniqueName("drills-\(start)-\(end)"), type: "DRILL", context: "BOARD", drills: drills, span: (start, end))
        }
        // The components on each side are a layer of their own, the top's
        // above the board's layers and the bottom's below, as in Horizon's.
        let componentLayer = { (bottom: Bool) in
            ODBLayer(name: bottom ? "comp_+_bot" : "comp_+_top", type: "COMPONENT", context: "BOARD", componentSide: bottom)
        }
        let matrixLayers = (assembly.top.isEmpty ? [] : [componentLayer(false)])
            + layers.filter { $0.context != "MISC" }
            + (assembly.bottom.isEmpty ? [] : [componentLayer(true)])
            + drillLayers
            + layers.filter { $0.context == "MISC" }
        var drillFeatures = [String: (layer: String, index: Int)]()
        for layer in drillLayers {
            for (index, drill) in layer.drills.enumerated() {
                drillFeatures[drill.id.lowercased()] = (layer.name, index)
            }
        }
        let nets = odbNets(of: board)
        let otherSubnets = netCopper.subnets.mapValues { subnets in
            subnets.map { subnet in
                (record: subnet.record, features: subnet.features.compactMap { layer, feature -> (type: String, layer: String, index: Int)? in
                    let name = layer.map { odbLayerName(for: $0, board: board) } ?? ""
                    let parts = layer.flatMap { assembly.padsByLayer[$0]?.count } ?? 0
                    switch feature {
                    case .via(let index):
                        return ("C", name, parts + index)
                    case .object(let index):
                        let vias = layer.flatMap { netCopper.viaPadsByLayer[$0]?.count } ?? 0
                        return ("C", name, parts + vias + index)
                    case .hole(let id):
                        return drillFeatures[id.lowercased()].map { ("H", $0.layer, $0.index) }
                    }
                })
            }
        }

        try writeODBMatrix(stepName: stepName, layers: matrixLayers, to: jobURL.appendingPathComponent("matrix/matrix"))
        try writeODBInfo(project: project, jobName: jobName, to: jobURL.appendingPathComponent("misc/info"))
        try writeODBStepHeader(to: jobURL.appendingPathComponent("steps/\(stepName)/stephdr"))
        for layer in matrixLayers {
            let layerURL = jobURL.appendingPathComponent("steps/\(stepName)/layers/\(layer.name)")
            let url = layerURL.appendingPathComponent("features")
            if let bottom = layer.componentSide {
                try writeODBFeatures([], to: url)
                try writeODBText(assembly.componentsText(bottom: bottom, nets: nets), to: layerURL.appendingPathComponent("components"))
            } else if layer.span != nil {
                try writeODBDrillFeatures(layer.drills, to: url)
            } else {
                try writeODBFeatures(layer.objects, pads: layer.pads, to: url)
            }
        }
        // The symbols directory is written even when every pad is a
        // standard symbol, so a reader looking for it finds it.
        try FileManager.default.createDirectory(at: jobURL.appendingPathComponent("symbols"), withIntermediateDirectories: true)
        for symbol in assembly.symbols {
            try writeODBFeatures(
                symbol.surfaces.map { .region($0[0], holes: Array($0.dropFirst())) },
                to: jobURL.appendingPathComponent("symbols/\(symbol.name)/features")
            )
        }
        try writeODBProfile(board: board, to: jobURL.appendingPathComponent("steps/\(stepName)/profile"))
        try writeODBText(
            assembly.edaDataText(nets: nets, otherSubnets: otherSubnets) { drillFeatures[$0.lowercased()] },
            to: jobURL.appendingPathComponent("steps/\(stepName)/eda/data")
        )
    }

    private static func writeODBMatrix(stepName: String, layers: [ODBLayer], to url: URL) throws {
        var row = 1
        var lines = [String]()
        lines += odbArray("STEP", [
            ("COL", "1"),
            ("NAME", stepName)
        ])
        for layer in layers {
            var fields = [
                ("ROW", "\(row)"),
                ("CONTEXT", layer.context),
                ("TYPE", layer.type),
                ("NAME", layer.name),
                ("POLARITY", "POSITIVE")
            ]
            // Only a drill layer has a span; the copper layers below the top
            // were given one from bottom to top, which no layer has.
            if let span = layer.span {
                fields.append(("START_NAME", span.start))
                fields.append(("END_NAME", span.end))
            }
            lines += odbArray("LAYER", fields)
            row += 1
        }
        try writeODBText(lines.joined(), to: url)
    }

    /// The job's `misc/info`. It carries no creation or save date: with one,
    /// two exports of the same design were never the same file.
    private static func writeODBInfo(project: HorizontalProject, jobName: String, to url: URL) throws {
        let text = [
            "UNITS=MM",
            "ODB_VERSION_MAJOR=8",
            "ODB_VERSION_MINOR=1",
            "ODB_SOURCE=Horizontal",
            "JOB_NAME=\(jobName)",
            "SAVE_APP=Horizontal",
            "PROJECT_NAME=\(project.displayTitle)"
        ].joined(separator: "\r\n") + "\r\n"
        try writeODBText(text, to: url)
    }

    private static func writeODBStepHeader(to url: URL) throws {
        let text = [
            "UNITS=MM",
            "X_DATUM=0",
            "Y_DATUM=0",
            "X_ORIGIN=0",
            "Y_ORIGIN=0",
            "AFFECTING_BOM=0",
            "AFFECTING_BOM_CHANGED=0"
        ].joined(separator: "\r\n") + "\r\n"
        try writeODBText(text, to: url)
    }

    /// A features file. Pads come first, so a pad's index among them is its
    /// feature's index, which `eda/data` refers to it by.
    private static func writeODBFeatures(_ objects: [GerberPrimitive], pads: [HorizontalODBAssembly.Pad] = [], to url: URL) throws {
        var widths = Set<Double>()
        for object in objects {
            switch object {
            case .line(_, _, let width), .polyline(_, let width):
                widths.insert(max(width, 10_000))
            case .region, .fill:
                break
            }
        }
        var padSymbols = [String]()
        var padSymbolIDs = [String: Int]()
        for pad in pads where padSymbolIDs[pad.symbol] == nil {
            padSymbolIDs[pad.symbol] = padSymbols.count
            padSymbols.append(pad.symbol)
        }
        let sortedWidths = widths.sorted()
        let symbolIDs = Dictionary(uniqueKeysWithValues: sortedWidths.enumerated().map { index, width in
            (width, padSymbols.count + index)
        })
        var lines = [
            "UNITS=MM",
            "#Symbols"
        ]
        // A user symbol's name starts with "_"; a standard one is in mm.
        for (index, symbol) in padSymbols.enumerated() {
            lines.append("$\(index) \(symbol)\(symbol.hasPrefix("_") ? "" : " M")")
        }
        for width in sortedWidths {
            let symbol = symbolIDs[width] ?? 0
            lines.append("$\(symbol) r\(String(format: "%.3f", width / 1_000)) M")
        }
        if !pads.isEmpty {
            lines.append("@0 .pad_usage")
            lines.append("@1 .smd")
        }
        for pad in pads {
            lines.append(HorizontalODBAssembly.padRecord(pad, symbol: padSymbolIDs[pad.symbol] ?? 0))
        }
        for object in objects {
            switch object {
            case .line(let from, let to, let width):
                let symbol = symbolIDs[max(width, 10_000)] ?? 0
                lines.append("L \(odbPoint(from)) \(odbPoint(to)) \(symbol) P 0")
            case .polyline(let points, let width):
                let symbol = symbolIDs[max(width, 10_000)] ?? 0
                for pair in zip(points, points.dropFirst()) {
                    lines.append("L \(odbPoint(pair.0)) \(odbPoint(pair.1)) \(symbol) P 0")
                }
            case .region(let points, let holes), .fill(let points, let holes):
                guard points.count >= 3 else {
                    continue
                }
                // One surface: its island (I), clockwise, then its holes (H),
                // counterclockwise, as ODB++ has them and Horizon's
                // SurfaceData writes them. Written as holes, a surface with no
                // island drew nothing.
                lines.append("S P 0")
                for (contour, island) in [(points, true)] + holes.map({ ($0, false) }) where contour.count >= 3 {
                    let clockwise = signedArea(contour) < 0
                    let oriented = clockwise == island ? contour : Array(contour.reversed())
                    lines.append("OB \(odbPoint(oriented[oriented.count - 1])) \(island ? "I" : "H")")
                    for point in oriented {
                        lines.append("OS \(odbPoint(point))")
                    }
                    lines.append("OE")
                }
                lines.append("SE")
            }
        }
        try writeODBText(lines.joined(separator: "\r\n") + "\r\n", to: url)
    }

    /// The board's holes by the span of copper each runs through, the through
    /// span first: a via's hole runs its via's span, every other hole the
    /// board's, as Horizon's Board::get_drill_spans has them.
    private static func odbDrills(for board: HorizontalBoard) -> [(span: HorizontalViaSpan, drills: [ODBDrill])] {
        let through = HorizontalViaSpan.through
        let viaSpans = viaHoleSpans(of: board)
        func drill(_ hole: HorizontalHole, _ kind: ODBDrill.Kind) -> ODBDrill {
            ODBDrill(id: hole.id, position: hole.position, diameter: hole.diameter, kind: kind, slot: slotEnds(of: hole))
        }
        var bySpan = [HorizontalViaSpan: [ODBDrill]]()
        for hole in board.viaHoles where hole.diameter > 0 {
            bySpan[viaSpans[hole.id.lowercased()] ?? through, default: []].append(drill(hole, .via))
        }
        for hole in board.holes + board.packageHoles where hole.diameter > 0 {
            bySpan[through, default: []].append(drill(hole, hole.plated ? .plated : .nonPlated))
        }
        return bySpan
            .sorted { ($0.key != through ? 1 : 0, -$0.key.start, $0.key.end) < ($1.key != through ? 1 : 0, -$1.key.start, $1.key.end) }
            .map { ($0.key, $0.value) }
    }

    /// Each via hole's span, by its hole id (`<via id>/hole`, lowercased).
    private static func viaHoleSpans(of board: HorizontalBoard) -> [String: HorizontalViaSpan] {
        Dictionary(board.vias.map { ("\($0.id)/hole".lowercased(), $0.drillSpan) }, uniquingKeysWith: { first, _ in first })
    }

    /// A slot's two ends' centres, half its length less its radius either
    /// side of its middle along its angle; nil for a round hole or a slot no
    /// longer than it is wide.
    private static func slotEnds(of hole: HorizontalHole) -> (from: HorizontalPoint, to: HorizontalPoint)? {
        let offset = hole.shape == .slot ? (hole.effectiveLength - hole.diameter) / 2 : 0
        guard offset > 0 else {
            return nil
        }
        let transform = HorizontalPlacementTransform(shift: hole.position, angle: hole.angle, mirrored: false)
        return (transform.applying(to: HorizontalPoint(x: -offset, y: 0)), transform.applying(to: HorizontalPoint(x: offset, y: 0)))
    }

    /// A drill layer's features: a pad flashed for each round hole and a line
    /// along each slot, as wide as the hole, each with its `.drill`
    /// attribute, as Horizon's CanvasODB::img_hole writes them.
    private static func writeODBDrillFeatures(_ drills: [ODBDrill], to url: URL) throws {
        let diameters = Set(drills.map(\.diameter)).sorted()
        let symbolIDs = Dictionary(uniqueKeysWithValues: diameters.enumerated().map { index, diameter in
            (diameter, index)
        })
        var lines = [
            "UNITS=MM",
            "#Symbols"
        ]
        for diameter in diameters {
            lines.append("$\(symbolIDs[diameter] ?? 0) r\(String(format: "%.3f", diameter / 1_000)) M")
        }
        lines.append("@0 .drill")
        for drill in drills {
            let symbol = symbolIDs[drill.diameter] ?? 0
            if let slot = drill.slot {
                lines.append("L \(odbPoint(slot.from)) \(odbPoint(slot.to)) \(symbol) P 0 ;0=\(drill.kind.rawValue)")
            } else {
                lines.append("P \(odbPoint(drill.position)) \(symbol) P 0 8 0 ;0=\(drill.kind.rawValue)")
            }
        }
        try writeODBText(lines.joined(separator: "\r\n") + "\r\n", to: url)
    }

    /// The step's profile is a features file holding one surface, the board
    /// outline less its cutouts, as Horizon's ODB export writes it. It was
    /// written as bare contours with no units (read as inches) and the
    /// outline marked a hole.
    private static func writeODBProfile(board: HorizontalBoard, to url: URL) throws {
        guard let profile = boardProfile(for: board) else {
            try writeODBText("", to: url)
            return
        }
        try writeODBFeatures([.region(profile.outline, holes: profile.cutouts)], to: url)
    }

    /// The nets in `eda/data` after `$NONE$`: by name, and nets of one name
    /// (the unnamed ones) by id, so the list is the same one at every export.
    /// An unnamed net is `$` and its id, and each net has its class and its
    /// diff pair's names, as Horizon's EDAData::add_net has them.
    private static func odbNets(of board: HorizontalBoard) -> [HorizontalODBAssembly.Net] {
        func name(_ net: HorizontalNetDetails) -> String {
            odbLegalName(net.name.isEmpty ? "$\(net.id)" : net.name)
        }
        return board.netDetails.values
            .sorted { $0.name == $1.name ? $0.id < $1.id : HorizontalNetNameOrder.precedes($0.name, $1.name) }
            .map { net in
                var pair: String?
                if let other = net.diffpairID.flatMap({ id in board.netDetails.values.first { $0.id.lowercased() == id.lowercased() } }) {
                    pair = [String(name(net).prefix(31)), String(name(other).prefix(31))].sorted().joined(separator: ",")
                }
                let netClass = net.netClassName.map(odbLegalAttributeText).flatMap { $0.isEmpty ? nil : $0 }
                return HorizontalODBAssembly.Net(id: net.id, name: name(net), netClass: netClass, diffPair: pair)
            }
    }

    private static func writeODBText(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: [.atomic])
    }

    private static func odbArray(_ name: String, _ fields: [(String, String)]) -> [String] {
        var lines = ["\(name) {\r\n"]
        for (key, value) in fields {
            lines.append("    \(key)=\(value)\r\n")
        }
        lines.append("}\r\n\r\n")
        return lines
    }

    /// The board's shape: the outline polygon around the others and the
    /// cutouts it holds, as Horizon's Board::get_outline takes them. The one
    /// around the others is the largest, which picks one whatever order the
    /// loader lists them in; taking the first, a cutout could be the board.
    /// A board with no outline polygons is its bounds.
    private static func boardProfile(for board: HorizontalBoard) -> (outline: [HorizontalPoint], cutouts: [[HorizontalPoint]])? {
        let outlinePolygons = (board.polygons + board.packagePolygons)
            .filter { $0.layer == HorizontalBoardLayers.outline }
            .map { $0.renderVertices(arcPrecision: 32) }
            .filter { $0.count >= 3 }
        if let outer = outlinePolygons.indices.max(by: { abs(signedArea(outlinePolygons[$0])) < abs(signedArea(outlinePolygons[$1])) }) {
            return (outlinePolygons[outer], outlinePolygons.indices.filter { $0 != outer }.map { outlinePolygons[$0] })
        }

        let bounds = board.physicalBounds.isEmpty ? board.bounds : board.physicalBounds
        guard !bounds.isEmpty else {
            return nil
        }
        return ([
            HorizontalPoint(x: bounds.minX, y: bounds.minY),
            HorizontalPoint(x: bounds.maxX, y: bounds.minY),
            HorizontalPoint(x: bounds.maxX, y: bounds.maxY),
            HorizontalPoint(x: bounds.minX, y: bounds.maxY)
        ], [])
    }

    /// Twice a contour's signed area: positive counterclockwise.
    private static func signedArea(_ points: [HorizontalPoint]) -> Double {
        zip(points, points.dropFirst() + points.prefix(1)).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
    }

    private static func boardLayerIDs(for board: HorizontalBoard) -> [Int] {
        let fixedLayers = [
            HorizontalBoardLayers.outline,
            HorizontalBoardLayers.topPaste,
            HorizontalBoardLayers.topSilkscreen,
            HorizontalBoardLayers.topMask,
            HorizontalBoardLayers.topCopper,
            HorizontalBoardLayers.bottomCopper,
            HorizontalBoardLayers.bottomMask,
            HorizontalBoardLayers.bottomSilkscreen,
            HorizontalBoardLayers.bottomPaste
        ]
        let layers = Set(
            fixedLayers
                + board.stackupLayers.map(\.layer)
                + board.userLayers.map(\.id)
                + board.polygons.compactMap(\.layer)
                + board.packagePolygons.compactMap(\.layer)
                + board.packagePads.compactMap(\.layer)
                + board.tracks.compactMap(\.layer)
                + board.netTies.compactMap(\.layer)
                + board.lines.compactMap(\.layer)
                + board.packageLines.compactMap(\.layer)
                + board.arcs.compactMap(\.layer)
                + board.packageArcs.compactMap(\.layer)
                + board.decals.flatMap { decal in
                    decal.polygons.compactMap(\.layer)
                        + decal.lines.compactMap(\.layer)
                        + decal.arcs.compactMap(\.layer)
                        + decal.texts.compactMap(\.layer)
                }
                + board.texts.compactMap(\.layer)
                + board.packageTexts.compactMap(\.layer)
        )
        return HorizontalBoardLayers.all.filter { layers.contains($0) }
            + (board.dimensions.isEmpty ? [] : [HorizontalBoardLayers.dimensions])
    }

    private static func odbLayerName(for layer: Int, board: HorizontalBoard?) -> String {
        switch layer {
        case HorizontalBoardLayers.topCopper:
            return "signal_top"
        case HorizontalBoardLayers.bottomCopper:
            return "signal_bottom"
        case HorizontalBoardLayers.in8Copper...HorizontalBoardLayers.in1Copper:
            return "signal_inner_\(-layer)"
        case HorizontalBoardLayers.topSilkscreen:
            return "silkscreen_top"
        case HorizontalBoardLayers.bottomSilkscreen:
            return "silkscreen_bottom"
        case HorizontalBoardLayers.topMask:
            return "mask_top"
        case HorizontalBoardLayers.bottomMask:
            return "mask_bottom"
        case HorizontalBoardLayers.topPaste:
            return "paste_top"
        case HorizontalBoardLayers.bottomPaste:
            return "paste_bottom"
        case HorizontalBoardLayers.topAssembly:
            return "assembly_top"
        case HorizontalBoardLayers.bottomAssembly:
            return "assembly_bottom"
        // Horizon exports none of these and names what it doesn't know
        // layer_id_<n>; they get names in the same scheme here.
        case HorizontalBoardLayers.outline:
            return "outline"
        case HorizontalBoardLayers.outlineNotes:
            return "outline_notes"
        case HorizontalBoardLayers.topNotes:
            return "notes_top"
        case HorizontalBoardLayers.bottomNotes:
            return "notes_bottom"
        case HorizontalBoardLayers.topCourtyard:
            return "courtyard_top"
        case HorizontalBoardLayers.bottomCourtyard:
            return "courtyard_bottom"
        case HorizontalBoardLayers.topPackage:
            return "package_top"
        case HorizontalBoardLayers.bottomPackage:
            return "package_bottom"
        case HorizontalBoardLayers.dimensions:
            return "dimensions"
        case HorizontalBoardLayers.firstUserLayer...HorizontalBoardLayers.lastUserLayer:
            let fallback = "user_\(layer - HorizontalBoardLayers.firstUserLayer + 1)"
            guard let name = board?.userLayers.first(where: { $0.id == layer })?.name else {
                return fallback
            }
            return odbLegalEntityName(name, fallback: fallback)
        default:
            return "layer_id_\(layer)"
        }
    }

    private static func odbLayerType(for layer: Int) -> String {
        switch layer {
        case HorizontalBoardLayers.topPaste, HorizontalBoardLayers.bottomPaste:
            return "SOLDER_PASTE"
        case HorizontalBoardLayers.topSilkscreen, HorizontalBoardLayers.bottomSilkscreen:
            return "SILK_SCREEN"
        case HorizontalBoardLayers.topMask, HorizontalBoardLayers.bottomMask:
            return "SOLDER_MASK"
        default:
            if HorizontalBoardLayers.isCopper(layer) {
                return "SIGNAL"
            }
            return "DOCUMENT"
        }
    }

    /// Drawings that make nothing on the board are MISC, as Horizon has its
    /// assembly and documentation layers; the outline stays with the board.
    private static func odbLayerContext(for layer: Int) -> String {
        switch layer {
        case HorizontalBoardLayers.topAssembly, HorizontalBoardLayers.bottomAssembly,
             HorizontalBoardLayers.topNotes, HorizontalBoardLayers.bottomNotes,
             HorizontalBoardLayers.topCourtyard, HorizontalBoardLayers.bottomCourtyard,
             HorizontalBoardLayers.topPackage, HorizontalBoardLayers.bottomPackage,
             HorizontalBoardLayers.outlineNotes, HorizontalBoardLayers.dimensions:
            return "MISC"
        default:
            return HorizontalBoardLayers.isUser(layer) ? "MISC" : "BOARD"
        }
    }

    private static func odbPoint(_ point: HorizontalPoint) -> String {
        String(format: "%.6f %.6f", point.x / 1_000_000, point.y / 1_000_000)
    }

    /// A name as ODB++ takes one, as Horizon's make_legal_name makes it:
    /// ASCII, with spaces, semicolons and what doesn't print as `_`.
    static func odbLegalName(_ value: String) -> String {
        let mapped = odbASCII(value).unicodeScalars.map { scalar -> Character in
            scalar.value > 32 && scalar.value < 127 && scalar != ";" ? Character(scalar) : "_"
        }
        let output = String(mapped)
        return output.isEmpty ? "_" : output
    }

    /// An attribute's text, as Horizon's make_legal_string_attribute makes
    /// it: printable ASCII and spaces.
    private static func odbLegalAttributeText(_ value: String) -> String {
        String(odbASCII(value).unicodeScalars.map { scalar -> Character in
            scalar.value >= 32 && scalar.value < 127 ? Character(scalar) : (scalar.properties.isWhitespace ? " " : "_")
        })
    }

    /// Transliterated to ASCII where it can be, as Horizon's utf8_to_ascii.
    private static func odbASCII(_ value: String) -> String {
        value.applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? value
    }

    static func odbLegalEntityName(_ value: String, fallback: String = "pcb") -> String {
        let mapped = value.lowercased().unicodeScalars.map { scalar -> Character in
            if CharacterSet.lowercaseLetters.contains(scalar)
                || CharacterSet.decimalDigits.contains(scalar)
                || scalar == "_" || scalar == "-" || scalar == "+" {
                return Character(scalar)
            }
            return "_"
        }
        let output = String(mapped).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return output.isEmpty ? fallback : output
    }
}

#if canImport(AppKit)
public enum HorizontalBoardThumbnailRenderer {
    public static func image(forProjectAt url: URL, fitting requestedSize: CGSize) throws -> NSImage {
        let didAccessSecurityScopedResource = url.startAccessingSecurityScopedResource()
        defer {
            if didAccessSecurityScopedResource {
                url.stopAccessingSecurityScopedResource()
            }
        }

        var result: Result<NSImage, Error>?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: url,
            options: [],
            error: &coordinationError
        ) { coordinatedURL in
            result = Result {
                let project = try HorizontalProject.load(from: coordinatedURL)
                return try HorizontalExportBackend.boardThumbnailImage(
                    project: project,
                    fitting: requestedSize
                )
            }
        }

        if let result {
            return try result.get()
        }
        if let coordinationError {
            throw coordinationError
        }
        throw previewError("Quick Look could not coordinate access to \(url.lastPathComponent).")
    }

    private static func previewError(_ message: String) -> NSError {
        NSError(
            domain: "com.twarge.horizontal.QuickLook",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}

public enum HorizontalSchematicPreviewRenderer {
    public static func pdfURL(forProjectAt url: URL) throws -> URL {
        let didAccessSecurityScopedResource = url.startAccessingSecurityScopedResource()
        defer {
            if didAccessSecurityScopedResource {
                url.stopAccessingSecurityScopedResource()
            }
        }

        var result: Result<URL, Error>?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: url,
            options: [],
            error: &coordinationError
        ) { coordinatedURL in
            result = Result {
                let project = try HorizontalProject.load(from: coordinatedURL)
                let outputURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("HorizontalQuickLook-\(UUID().uuidString)")
                    .appendingPathExtension("pdf")
                try HorizontalExportBackend.writeSchematicPreviewPDF(
                    project: project,
                    to: outputURL
                )
                return outputURL
            }
        }

        if let result {
            return try result.get()
        }
        if let coordinationError {
            throw coordinationError
        }
        throw previewError("Quick Look could not coordinate access to \(url.lastPathComponent).")
    }

    public static func image(forProjectAt url: URL, fitting requestedSize: CGSize) throws -> NSImage {
        let pdfURL = try pdfURL(forProjectAt: url)
        return try image(forPDFAt: pdfURL, fitting: requestedSize)
    }

    private static func image(forPDFAt url: URL, fitting requestedSize: CGSize) throws -> NSImage {
        guard let document = CGPDFDocument(url as CFURL),
              let page = document.page(at: 1) else {
            throw previewError("Could not render schematic preview.")
        }

        let pageBounds = page.getBoxRect(.mediaBox)
        let size = CGSize(
            width: max(requestedSize.width.rounded(.up), 96),
            height: max(requestedSize.height.rounded(.up), 96)
        )
        let scale = min(size.width / max(pageBounds.width, 1), size.height / max(pageBounds.height, 1))
        let drawSize = CGSize(width: pageBounds.width * scale, height: pageBounds.height * scale)
        let drawOrigin = CGPoint(
            x: (size.width - drawSize.width) / 2,
            y: (size.height - drawSize.height) / 2
        )

        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.windowBackgroundColor.setFill()
        CGRect(origin: .zero, size: size).fill()
        if let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.translateBy(x: drawOrigin.x, y: drawOrigin.y)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -pageBounds.minX, y: -pageBounds.minY)
            context.drawPDFPage(page)
            context.restoreGState()
        }
        image.unlockFocus()
        return image
    }

    private static func previewError(_ message: String) -> NSError {
        NSError(
            domain: "com.twarge.horizontal.QuickLook",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}

extension HorizontalExportBackend {
    fileprivate static func boardThumbnailImage(project: HorizontalProject, fitting requestedSize: CGSize) throws -> NSImage {
        guard let board = project.board?.omittingPackageArtwork() else {
            throw HorizontalExportError("No board loaded.")
        }

        let size = CGSize(
            width: max(requestedSize.width.rounded(.up), 96),
            height: max(requestedSize.height.rounded(.up), 96)
        )
        let palette = HorizontalCanvasPalette.defaultPalette(kind: .board, mode: .dark)
        let layerSettings = boardThumbnailLayerSettings(palette: palette)
        let image = NSImage(size: size)
        image.lockFocus()
        if let context = NSGraphicsContext.current?.cgContext {
            context.setAllowsAntialiasing(true)
            context.setShouldAntialias(true)
            let bounds = (board.physicalBounds.isEmpty ? board.bounds : board.physicalBounds).padded(0.08)
            let transform = PDFWorldTransform(bounds: bounds, pageSize: size, margin: 8)
            drawBoardThumbnail(
                board,
                context: context,
                transform: transform,
                palette: palette,
                layerSettings: layerSettings,
                minimumLineWidthMM: 0.08
            )
        }
        image.unlockFocus()
        return image
    }

    private static func boardThumbnailLayerSettings(palette: HorizontalCanvasPalette) -> [Int: HorizontalExportLayerSetting] {
        let layers: [(Int, HorizontalPDFLayerMode)] = [
            (HorizontalBoardLayers.outline, .outline),
            (HorizontalBoardLayers.topCopper, .fill),
            (HorizontalBoardLayers.topSilkscreen, .fill)
        ]
        return Dictionary(uniqueKeysWithValues: layers.map { layer, mode in
            (
                layer,
                HorizontalExportLayerSetting(
                    layer: layer,
                    name: HorizontalBoardLayers.name(for: layer),
                    enabled: true,
                    filename: "",
                    mode: mode,
                    color: rgbColor(from: palette.layerColor(for: layer))
                )
            )
        })
    }

    private static func drawBoardThumbnail(
        _ board: HorizontalBoard,
        context: CGContext,
        transform: PDFWorldTransform,
        palette: HorizontalCanvasPalette,
        layerSettings: [Int: HorizontalExportLayerSetting],
        minimumLineWidthMM: Double
    ) {
        context.setFillColor(rgbColor(from: palette.background).cgColor(alpha: 1))
        context.fill(CGRect(origin: .zero, size: transform.pageSize))
        let defaultWidth = max(minimumLineWidthMM * 1_000_000, 80_000)

        func setting(for layer: Int?) -> HorizontalExportLayerSetting? {
            guard let layer, let setting = layerSettings[layer], setting.enabled else {
                return nil
            }
            return setting
        }

        for plane in board.planes {
            guard let setting = setting(for: plane.layer) else { continue }
            for fragment in plane.renderFragments {
                for path in fragment.paths {
                    drawPolygonVertices(path, color: setting.color, context: context, transform: transform, fill: true, width: defaultWidth, alpha: 0.4)
                }
            }
        }
        for polygon in board.polygons + board.packagePolygons {
            guard let setting = setting(for: polygon.layer) else { continue }
            drawPolygonVertices(polygon.renderVertices(arcPrecision: 32), color: setting.color, context: context, transform: transform, fill: setting.mode == .fill, width: defaultWidth)
        }
        for pad in horizonPadOutlineFragments(board.packagePads) {
            guard let setting = setting(for: pad.layer) else { continue }
            for path in pad.paths where path.count >= 3 {
                drawPolygonVertices(path, color: setting.color, context: context, transform: transform, fill: setting.mode == .fill, width: defaultWidth)
            }
        }
        for segment in board.tracks + board.netTies + board.lines + board.packageLines {
            guard let setting = setting(for: segment.layer) else { continue }
            drawSegment(segment, color: setting.color, width: max(segment.width, defaultWidth), context: context, transform: transform)
        }
        for arc in board.arcs + board.packageArcs {
            guard let setting = setting(for: arc.layer) else { continue }
            drawArc(arc, color: setting.color, width: max(arc.width, defaultWidth), context: context, transform: transform)
        }
        for decal in board.decals {
            for polygon in decal.polygons {
                guard let setting = setting(for: polygon.layer) else { continue }
                drawPolygonVertices(polygon.renderVertices(arcPrecision: 32), color: setting.color, context: context, transform: transform, fill: setting.mode == .fill, width: defaultWidth)
            }
            for line in decal.lines {
                guard let setting = setting(for: line.layer) else { continue }
                drawSegment(line, color: setting.color, width: max(line.width, defaultWidth), context: context, transform: transform)
            }
            for arc in decal.arcs {
                guard let setting = setting(for: arc.layer) else { continue }
                drawArc(arc, color: setting.color, width: max(arc.width, defaultWidth), context: context, transform: transform)
            }
            for text in decal.texts {
                guard let setting = setting(for: text.layer) else { continue }
                drawText(text, color: setting.color, context: context, transform: transform, width: defaultWidth)
            }
        }
        for text in board.texts + board.packageTexts {
            guard let setting = setting(for: text.layer) else { continue }
            drawText(text, color: setting.color, context: context, transform: transform, width: defaultWidth)
        }
        for hole in board.holes + board.viaHoles + board.packageHoles {
            drawCircle(
                center: hole.position,
                radius: hole.diameter / 2,
                color: HorizontalRGBColor(red: 0.95, green: 0.95, blue: 0.95),
                context: context,
                transform: transform,
                width: defaultWidth
            )
        }
    }

    static func writeSchematicPreviewPDF(project: HorizontalProject, to url: URL) throws {
        try exportSchematicPDF(
            project: project,
            settings: HorizontalSchematicPDFExportSettings(filename: url.lastPathComponent),
            palette: HorizontalCanvasPalette.defaultPalette(kind: .schematic, mode: .light),
            to: url
        )
    }

    /// The board as the board drawing export draws it, with the layers that
    /// export has on by default. Package bodies, assembly drawings and
    /// courtyards are outlines, as a render has them, so the copper under a
    /// part can be read.
    static func writeBoardPreviewPDF(project: HorizontalProject, to url: URL) throws {
        var settings = HorizontalExportSettings(project: project).boardDrawing
        settings.filename = url.lastPathComponent
        for index in settings.layers.indices
        where HorizontalDispatchRender.outlinedLayers.contains(settings.layers[index].layer) {
            settings.layers[index].mode = .outline
        }
        try exportBoardDrawingPDF(
            project: project,
            settings: settings,
            palette: HorizontalCanvasPalette.defaultPalette(kind: .board, mode: .light),
            to: url
        )
    }
}
#endif

private struct PDFWorldTransform {
    var bounds: HorizontalRect
    var pageSize: CGSize
    var margin: CGFloat = 36
    var scale: CGFloat
    var origin: CGPoint

    init(bounds: HorizontalRect, pageSize: CGSize, margin: CGFloat = 36) {
        self.bounds = bounds.isEmpty ? HorizontalRect(center: .zero, size: 100_000_000) : bounds
        self.pageSize = pageSize
        self.margin = margin
        let availableWidth = max(pageSize.width - margin * 2, 1)
        let availableHeight = max(pageSize.height - margin * 2, 1)
        scale = min(availableWidth / CGFloat(max(self.bounds.width, 1)), availableHeight / CGFloat(max(self.bounds.height, 1)))
        let contentWidth = CGFloat(max(self.bounds.width, 1)) * scale
        let contentHeight = CGFloat(max(self.bounds.height, 1)) * scale
        origin = CGPoint(
            x: (pageSize.width - contentWidth) / 2,
            y: (pageSize.height - contentHeight) / 2
        )
    }

    func point(_ point: HorizontalPoint) -> CGPoint {
        CGPoint(
            x: origin.x + CGFloat(point.x - bounds.minX) * scale,
            y: origin.y + CGFloat(point.y - bounds.minY) * scale
        )
    }

    func length(_ value: Double) -> CGFloat {
        CGFloat(value) * scale
    }
}

enum GerberPrimitive {
    case line(HorizontalPoint, HorizontalPoint, Double)
    case polyline([HorizontalPoint], Double)
    /// A filled contour less the holes inside it.
    case region([HorizontalPoint], holes: [[HorizontalPoint]] = [])
    /// A plane fragment: its outline less its holes. Fills lead their layer,
    /// larger outlines first, so the Gerber writer can clear their holes:
    /// whatever a hole falls on is fill it is cut from.
    case fill([HorizontalPoint], holes: [[HorizontalPoint]])
}

private struct HorizontalDXFLayer {
    var name: String
    var color: HorizontalRGBColor
}

private struct HorizontalDXFWriter {
    private var layers = [String: HorizontalDXFLayer]()
    private var layerOrder = [String]()
    private var entities = [String]()

    mutating func addLayer(_ name: String, color: HorizontalRGBColor) {
        let normalizedName = sanitizedLayerName(name)
        guard layers[normalizedName] == nil else {
            return
        }
        layers[normalizedName] = HorizontalDXFLayer(name: normalizedName, color: color)
        layerOrder.append(normalizedName)
    }

    mutating func addPolyline(
        _ points: [HorizontalPoint],
        layer: String,
        color: HorizontalRGBColor,
        width: Double,
        closed: Bool = false
    ) {
        let normalizedPoints = dxfPolylinePoints(points, closed: closed)
        guard normalizedPoints.count >= 2 else {
            return
        }

        let layerName = sanitizedLayerName(layer)
        addLayer(layerName, color: color)
        var entity = [String]()
        appendPair(0, "LWPOLYLINE", to: &entity)
        appendPair(100, "AcDbEntity", to: &entity)
        appendPair(8, layerName, to: &entity)
        appendPair(420, trueColor(color), to: &entity)
        appendPair(100, "AcDbPolyline", to: &entity)
        appendPair(90, normalizedPoints.count, to: &entity)
        appendPair(70, closed ? 1 : 0, to: &entity)
        appendPair(43, mm(width), to: &entity)
        for point in normalizedPoints {
            appendPair(10, mm(point.x), to: &entity)
            appendPair(20, mm(point.y), to: &entity)
        }
        entities.append(entity.joined())
    }

    mutating func addGerberApertureStroke(
        _ points: [HorizontalPoint],
        layer: String,
        color: HorizontalRGBColor,
        width: Double,
        fill: Bool,
        outlineWidth: Double
    ) {
        let strokePoints = normalizedPolylinePoints(points, closed: false)
        guard strokePoints.count >= 2 else {
            return
        }

        for pair in zip(strokePoints, strokePoints.dropFirst()) {
            guard let capsule = gerberApertureCapsule(from: pair.0, to: pair.1, width: width) else {
                continue
            }
            addClosedPolygon(
                capsule,
                layer: layer,
                color: color,
                fill: fill,
                outlineWidth: outlineWidth
            )
        }
    }

    mutating func addClosedPolygon(
        _ points: [HorizontalPoint],
        layer: String,
        color: HorizontalRGBColor,
        fill: Bool,
        outlineWidth: Double
    ) {
        let polygonPoints = normalizedPolylinePoints(points, closed: true)
        guard polygonPoints.count >= 3 else {
            return
        }
        if fill {
            addSolidHatch(polygonPoints, layer: layer, color: color)
        }
        addPolyline(
            polygonPoints,
            layer: layer,
            color: color,
            width: outlineWidth,
            closed: true
        )
    }

    mutating func addCircle(
        center: HorizontalPoint,
        radius: Double,
        layer: String,
        color: HorizontalRGBColor,
        width: Double
    ) {
        guard radius > 0 else {
            return
        }

        let layerName = sanitizedLayerName(layer)
        addLayer(layerName, color: color)
        var entity = [String]()
        appendPair(0, "CIRCLE", to: &entity)
        appendPair(100, "AcDbEntity", to: &entity)
        appendPair(8, layerName, to: &entity)
        appendPair(420, trueColor(color), to: &entity)
        appendPair(370, lineWeight(width), to: &entity)
        appendPair(100, "AcDbCircle", to: &entity)
        appendPair(10, mm(center.x), to: &entity)
        appendPair(20, mm(center.y), to: &entity)
        appendPair(30, "0.0", to: &entity)
        appendPair(40, mm(radius), to: &entity)
        entities.append(entity.joined())
    }

    mutating func addArc(
        _ arc: HorizontalArc,
        layer: String,
        color: HorizontalRGBColor,
        width: Double
    ) {
        let center = arc.projectedCenter
        let radius = arc.radius
        guard radius > 0 else {
            return
        }

        let fromAngle = degrees(atan2(arc.from.y - center.y, arc.from.x - center.x))
        let toAngle = degrees(atan2(arc.to.y - center.y, arc.to.x - center.x))
        let layerName = sanitizedLayerName(layer)
        addLayer(layerName, color: color)

        var entity = [String]()
        appendPair(0, "ARC", to: &entity)
        appendPair(100, "AcDbEntity", to: &entity)
        appendPair(8, layerName, to: &entity)
        appendPair(420, trueColor(color), to: &entity)
        appendPair(370, lineWeight(width), to: &entity)
        appendPair(100, "AcDbCircle", to: &entity)
        appendPair(10, mm(center.x), to: &entity)
        appendPair(20, mm(center.y), to: &entity)
        appendPair(30, "0.0", to: &entity)
        appendPair(40, mm(radius), to: &entity)
        appendPair(100, "AcDbArc", to: &entity)
        appendPair(50, arc.reverse ? toAngle : fromAngle, to: &entity)
        appendPair(51, arc.reverse ? fromAngle : toAngle, to: &entity)
        entities.append(entity.joined())
    }

    func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var lines = [String]()

        appendPair(0, "SECTION", to: &lines)
        appendPair(2, "HEADER", to: &lines)
        appendPair(9, "$ACADVER", to: &lines)
        appendPair(1, "AC1015", to: &lines)
        appendPair(9, "$INSUNITS", to: &lines)
        appendPair(70, 4, to: &lines)
        appendPair(0, "ENDSEC", to: &lines)

        appendPair(0, "SECTION", to: &lines)
        appendPair(2, "TABLES", to: &lines)
        appendPair(0, "TABLE", to: &lines)
        appendPair(2, "LAYER", to: &lines)
        appendPair(70, layerOrder.count, to: &lines)
        for layerName in layerOrder {
            guard let layer = layers[layerName] else {
                continue
            }
            appendPair(0, "LAYER", to: &lines)
            appendPair(100, "AcDbSymbolTableRecord", to: &lines)
            appendPair(100, "AcDbLayerTableRecord", to: &lines)
            appendPair(2, layer.name, to: &lines)
            appendPair(70, 0, to: &lines)
            appendPair(62, aciColor(layer.color), to: &lines)
            appendPair(420, trueColor(layer.color), to: &lines)
            appendPair(6, "CONTINUOUS", to: &lines)
        }
        appendPair(0, "ENDTAB", to: &lines)
        appendPair(0, "ENDSEC", to: &lines)

        appendPair(0, "SECTION", to: &lines)
        appendPair(2, "ENTITIES", to: &lines)
        lines.append(contentsOf: entities)
        appendPair(0, "ENDSEC", to: &lines)
        appendPair(0, "EOF", to: &lines)

        try Data(lines.joined().utf8).write(to: url, options: [.atomic])
    }

    private mutating func addSolidHatch(_ points: [HorizontalPoint], layer: String, color: HorizontalRGBColor) {
        let hatchPoints = normalizedPolylinePoints(points, closed: true)
        guard hatchPoints.count >= 3 else {
            return
        }

        let layerName = sanitizedLayerName(layer)
        addLayer(layerName, color: color)
        var entity = [String]()
        appendPair(0, "HATCH", to: &entity)
        appendPair(100, "AcDbEntity", to: &entity)
        appendPair(8, layerName, to: &entity)
        appendPair(420, trueColor(color), to: &entity)
        appendPair(100, "AcDbHatch", to: &entity)
        appendPair(10, "0.0", to: &entity)
        appendPair(20, "0.0", to: &entity)
        appendPair(30, "0.0", to: &entity)
        appendPair(210, "0.0", to: &entity)
        appendPair(220, "0.0", to: &entity)
        appendPair(230, "1.0", to: &entity)
        appendPair(2, "SOLID", to: &entity)
        appendPair(70, 1, to: &entity)
        appendPair(71, 0, to: &entity)
        appendPair(91, 1, to: &entity)
        appendPair(92, 7, to: &entity)
        appendPair(72, 1, to: &entity)
        appendPair(73, 1, to: &entity)
        appendPair(93, hatchPoints.count, to: &entity)
        for point in hatchPoints {
            appendPair(10, mm(point.x), to: &entity)
            appendPair(20, mm(point.y), to: &entity)
        }
        appendPair(97, 0, to: &entity)
        appendPair(75, 0, to: &entity)
        appendPair(76, 1, to: &entity)
        appendPair(98, 0, to: &entity)
        entities.append(entity.joined())
    }
}

private func appendPair(_ code: Int, _ value: String, to lines: inout [String]) {
    lines.append("\(code)\n\(value)\n")
}

private func appendPair(_ code: Int, _ value: Int, to lines: inout [String]) {
    appendPair(code, String(value), to: &lines)
}

private func appendPair(_ code: Int, _ value: Double, to lines: inout [String]) {
    appendPair(code, String(format: "%.6f", value), to: &lines)
}

private func mm(_ value: Double) -> Double {
    value / 1_000_000
}

private func lineWeight(_ width: Double) -> Int {
    min(max(Int((mm(width) * 100).rounded()), 0), 2_111)
}

private func degrees(_ radians: Double) -> Double {
    var value = radians * 180 / Double.pi
    while value < 0 {
        value += 360
    }
    while value >= 360 {
        value -= 360
    }
    return value
}

private func trueColor(_ color: HorizontalRGBColor) -> Int {
    let red = min(max(Int((color.red * 255).rounded()), 0), 255)
    let green = min(max(Int((color.green * 255).rounded()), 0), 255)
    let blue = min(max(Int((color.blue * 255).rounded()), 0), 255)
    return red << 16 | green << 8 | blue
}

private func aciColor(_ color: HorizontalRGBColor) -> Int {
    let red = color.red
    let green = color.green
    let blue = color.blue
    let brightness = max(red, green, blue)
    guard brightness > 0.08 else {
        return 7
    }
    if red > green * 1.35 && red > blue * 1.35 {
        return 1
    }
    if green > red * 1.35 && green > blue * 1.35 {
        return 3
    }
    if blue > red * 1.35 && blue > green * 1.35 {
        return 5
    }
    if red > 0.7 && green > 0.7 && blue < 0.35 {
        return 2
    }
    if green > 0.55 && blue > 0.55 && red < 0.35 {
        return 4
    }
    if red > 0.55 && blue > 0.55 && green < 0.35 {
        return 6
    }
    return 7
}

private func sanitizedLayerName(_ name: String) -> String {
    let invalid = CharacterSet(charactersIn: "<>/\\\":;?*|=`,")
        .union(.newlines)
        .union(.controlCharacters)
    let sanitized = name
        .components(separatedBy: invalid)
        .joined(separator: "-")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return sanitized.isEmpty ? "Layer" : sanitized
}

private func normalizedPolylinePoints(_ points: [HorizontalPoint], closed: Bool) -> [HorizontalPoint] {
    var normalized = points
    while normalized.count > 1, normalized.first == normalized.last {
        normalized.removeLast()
    }
    guard closed, normalized.count >= 3 else {
        return normalized
    }
    return normalized
}

private func dxfPolylinePoints(_ points: [HorizontalPoint], closed: Bool) -> [HorizontalPoint] {
    var normalized = normalizedPolylinePoints(points, closed: closed)
    guard closed,
          normalized.count >= 3,
          let first = normalized.first else {
        return normalized
    }
    normalized.append(first)
    return normalized
}

private func gerberApertureCapsule(
    from: HorizontalPoint,
    to: HorizontalPoint,
    width: Double,
    segments: Int = 12
) -> [HorizontalPoint]? {
    let radius = width / 2
    let vector = to - from
    let length = vector.length
    guard radius.isFinite,
          radius > 0,
          length.isFinite,
          length > 0.5 else {
        return nil
    }

    let direction = vector * (1 / length)
    let normal = HorizontalPoint(x: -direction.y, y: direction.x)
    let theta = atan2(direction.y, direction.x)
    let capSegments = max(segments, 2)

    var points = [HorizontalPoint]()
    points.reserveCapacity(capSegments * 2 + 4)
    points.append(from + normal * radius)
    points.append(to + normal * radius)

    for index in 1...capSegments {
        let angle = theta + Double.pi / 2 - Double(index) / Double(capSegments) * Double.pi
        points.append(to + HorizontalPoint(x: cos(angle) * radius, y: sin(angle) * radius))
    }

    points.append(from - normal * radius)

    for index in 1...capSegments {
        let angle = theta - Double.pi / 2 - Double(index) / Double(capSegments) * Double.pi
        points.append(from + HorizontalPoint(x: cos(angle) * radius, y: sin(angle) * radius))
    }

    return points
}

private struct DrillHit {
    var position: HorizontalPoint
    var diameter: Double
    var plated: Bool
    var slot: (from: HorizontalPoint, to: HorizontalPoint)?
}

private struct ODBLayer {
    var name: String
    var type: String
    var context: String
    var objects: [GerberPrimitive] = []
    var pads: [HorizontalODBAssembly.Pad] = []
    /// A components layer's side: true for the bottom.
    var componentSide: Bool? = nil
    /// A drill layer's holes and the layers its span runs from and to, the
    /// upper first.
    var drills: [ODBDrill] = []
    var span: (start: String, end: String)? = nil
}

/// A hole on an ODB++ drill layer.
private struct ODBDrill {
    /// The `.drill` attribute's options, in Horizon's order.
    enum Kind: Int {
        case plated = 0
        case nonPlated = 1
        case via = 2
    }

    var id: String
    var position: HorizontalPoint
    var diameter: Double
    var kind: Kind
    var slot: (from: HorizontalPoint, to: HorizontalPoint)?
}

private extension HorizontalRGBColor {
    func cgColor(alpha: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: alpha)
    }
}

/// A SwiftUI colour as the red, green and blue the exporters draw with: what
/// a palette colour is drawn in, and what a colour picked for a board
/// drawing's layer is kept as.
func rgbColor(from color: Color) -> HorizontalRGBColor {
    #if os(macOS)
    let nsColor = NSColor(color)
    let converted = nsColor.usingColorSpace(.deviceRGB) ?? nsColor
    return HorizontalRGBColor(
        red: Double(converted.redComponent),
        green: Double(converted.greenComponent),
        blue: Double(converted.blueComponent)
    )
    #else
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    var alpha: CGFloat = 0
    UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
    return HorizontalRGBColor(red: Double(red), green: Double(green), blue: Double(blue))
    #endif
}

private struct HorizontalExportError: LocalizedError {
    var message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

private struct BOMRowKey: Hashable {
    var mpn: String
    var value: String
    var manufacturer: String
    var packageName: String
    var description: String
    var datasheet: String
}

private struct BOMRow {
    var key: BOMRowKey
    var refdes: [String]

    var quantity: String {
        refdes.count.formatted()
    }

    func value(for column: HorizontalBOMColumn) -> String {
        switch column {
        case .quantity: quantity
        case .mpn: key.mpn
        case .value: key.value
        case .manufacturer: key.manufacturer
        case .refdes: refdes.joined(separator: ", ")
        case .package: key.packageName
        case .datasheet: key.datasheet
        case .description: key.description
        }
    }
}

private struct PnPRow {
    var refdes: String
    var x: String
    var y: String
    var angle: String
    var side: String
    var mpn: String
    var value: String
    var manufacturer: String
    var packageName: String

    init(package: HorizontalPlacement, settings: HorizontalPnPExportSettings) {
        let details = package.componentDetails
        refdes = details?.refdes ?? package.label
        x = Self.formatPosition(package.position.x, format: settings.positionFormat)
        y = Self.formatPosition(package.position.y, format: settings.positionFormat)
        angle = Self.formatAngle(package.angle)
        side = package.mirrored ? settings.bottomSide : settings.topSide
        mpn = details?.mpn ?? ""
        value = details?.value ?? ""
        manufacturer = details?.manufacturer ?? ""
        packageName = details?.packageName ?? package.packageID ?? ""
    }

    func value(for column: HorizontalPnPColumn) -> String {
        switch column {
        case .refdes: refdes
        case .x: x
        case .y: y
        case .angle: angle
        case .side: side
        case .mpn: mpn
        case .value: value
        case .manufacturer: manufacturer
        case .package: packageName
        }
    }

    private static func formatPosition(_ value: Double, format: String) -> String {
        let millimeters = value / 1_000_000
        let precision: Int
        if let match = format.range(of: #"(?<=%\.)\d+(?=m)"#, options: .regularExpression),
           let parsed = Int(format[match]) {
            precision = parsed
        } else {
            precision = 3
        }
        return String(format: "%.\(precision)f", millimeters)
    }

    private static func formatAngle(_ angle: Int) -> String {
        let degrees = Double(angle) / 65_536.0 * 360.0
        return String(format: "%.3f", degrees)
    }
}
