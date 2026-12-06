import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// The via a route drops with `v`, as Horizon's router drops one: `v` arms it,
/// the next click lays the route and drops it at the end of what it laid, and
/// the route goes on from it on the far layer. Its shape is the first enabled
/// via rule's that takes the route's net, and it is written so that it goes
/// on taking its shape from the rules.
///
/// Before, `v` dropped the via at once at the route's last point, so a route
/// started on a pad got its via in the pad; every route via took the padstack
/// and size of the board's first via definition or first via, whatever the
/// rules said; and a board with neither, as a new one is, got no via at all.
@Suite final class BoardRouteViaTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private let gnd = "6d1f3c2a-0b4e-4f6a-8c1d-2e3f4a5b6c7d"
    private let boardVia = HorizontalBoardViaTemplate(padstackID: "board-via", diameter: 450_000, holeDiameter: 250_000)

    private func rule(
        order: Int,
        match: [String: Any] = ["mode": "all"],
        padstack: String,
        diameter: Int = 500_000,
        hole: Int = 200_000,
        enabled: Bool = true
    ) -> [String: Any] {
        [
            "enabled": enabled,
            "order": order,
            "match": match,
            "padstack": padstack,
            "parameter_set": ["via_diameter": diameter, "hole_diameter": hole]
        ]
    }

    private func routeVia(net: String?, rules: [String: Any], template: HorizontalBoardViaTemplate? = nil) -> HorizontalBoardViaTemplate? {
        BoardTrackRouting.routeVia(
            netID: net,
            rules: HorizontalBoardRules(rules: ["via": rules], netDetails: [:]),
            template: template ?? boardVia
        )
    }

    @Test func testTheFirstRuleThatTakesTheNetShapesItsVia() throws {
        let rules: [String: Any] = [
            "r-gnd": rule(order: 0, match: ["mode": "net", "net": gnd], padstack: "gnd-via", diameter: 800_000, hole: 400_000),
            "r-all": rule(order: 1, padstack: "small-via")
        ]
        let ground = try #require(routeVia(net: gnd.uppercased(), rules: rules))
        #expect(ground.padstackID == "gnd-via")
        #expect(ground.diameter == 800_000)
        #expect(ground.holeDiameter == 400_000)
        #expect(ground.fromRules, "so it goes on taking its shape from the rules")
        #expect(ground.parameterSet == ["via_diameter": 800_000, "hole_diameter": 400_000])

        let other = try #require(routeVia(net: "another-net", rules: rules))
        #expect(other.padstackID == "small-via", "a net the first rule does not take falls to the next")
        #expect(other.diameter == 500_000)
        #expect(other.padstackID != boardVia.padstackID, "and never to the board's own vias")
    }

    @Test func testADisabledRuleTakesNoNet() throws {
        let rules: [String: Any] = [
            "r-off": rule(order: 0, padstack: "off-via", enabled: false),
            "r-on": rule(order: 1, padstack: "on-via")
        ]
        #expect(routeVia(net: gnd, rules: rules)?.padstackID == "on-via")
    }

    /// Horizon drops no via where the rules give none: a rule that takes the
    /// net but names no padstack, or no rule that takes it.
    @Test func testWhereTheRulesGiveNoPadstackThereIsNoVia() {
        let nullPadstack: [String: Any] = ["r": rule(order: 0, padstack: "00000000-0000-0000-0000-000000000000")]
        #expect(routeVia(net: gnd, rules: nullPadstack) == nil)
        let otherNet: [String: Any] = ["r": rule(order: 0, match: ["mode": "net", "net": gnd], padstack: "gnd-via")]
        #expect(routeVia(net: "another-net", rules: otherNet) == nil, "not the board's own via's shape")
    }

    /// A board whose rules say nothing about vias, and whose pool names no
    /// default via, still gets a via: the shape its own vias have. One whose
    /// via rules were all removed states none, and gets none, as in Horizon.
    @Test func testRulesSayingNothingOfViasTakeTheBoardsOwnViaAndNoViaRulesGiveNone() throws {
        let unstated = HorizontalBoardRules(rules: [:], netDetails: [:])
        #expect(!unstated.statesViaRules)
        let via = try #require(BoardTrackRouting.routeVia(netID: gnd, rules: unstated, template: boardVia))
        #expect(via == boardVia)
        #expect(!via.fromRules)
        #expect(BoardTrackRouting.routeVia(netID: gnd, rules: unstated, template: nil) == nil)
        #expect(routeVia(net: gnd, rules: [:]) == nil, "via rules all removed: none, not the board's own via")
    }

    /// Writes a project as Horizontal's template wrote one before it gave a
    /// new board Horizon's via rule: no via rules, no vias, no definitions,
    /// and the stock pool's default via. Returns its URL.
    private func oldTemplateProject(rules: [String: Any] = [:]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-old-template-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Test.horizontal")
        let pool = HorizontalProjectPoolTemplate(defaultViaUUID: HorizontalProjectArchive.horizonPoolCircularVia)
        try HorizontalProjectArchive.newProject(pool: pool, blankBoard: true).write(to: url)
        let boardURL = url.appendingPathComponent("board.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: boardURL)) as? [String: Any])
        json["rules"] = rules
        try JSONSerialization.data(withJSONObject: json).write(to: boardURL)
        return url
    }

    private func viaRules(in archive: HorizontalProjectArchive) throws -> [String: Any]? {
        let data = try #require(archive.regularFileData(relativePath: "board.json"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return (json["rules"] as? [String: Any])?["via"] as? [String: Any]
    }

    /// The board `v` gave no via on, then a custom one: it gets the via rule
    /// Horizon would have given it, with the pool's default via tented, so a
    /// route's via is the rules', and the board's next save writes the rule.
    @Test func testABoardWrittenWithNoViaRulesGetsHorizonsDefaultRuleWrittenOnItsNextSave() throws {
        let url = try oldTemplateProject()
        let project = try HorizontalProject.load(from: url)
        let board = try #require(project.board)
        #expect(!board.rules.statesViaRules)
        #expect(board.viaTemplate == nil)
        #expect(board.defaultViaPadstackID == HorizontalProjectArchive.horizonPoolTentedCircularVia, "the stock via, tented")
        let rule = try #require(board.rules.viaRules.first)
        #expect(board.rules.viaRules.count == 1)
        #expect(rule.padstackID == HorizontalProjectArchive.horizonPoolTentedCircularVia)
        #expect(try HorizontalProject.load(from: url).board?.rules.viaRules.first?.id == rule.id, "the same rule on every load")

        let via = try #require(board.routeVia(netID: gnd))
        #expect(via.fromRules, "from rules, not custom")
        #expect(via.padstackID == HorizontalProjectArchive.horizonPoolTentedCircularVia)
        #expect(via.diameter == 500_000)
        #expect(via.holeDiameter == 200_000)

        // Opening it writes nothing; its next save, of anything, writes the rule.
        var archive = try HorizontalProjectArchive.completeProject(from: url)
        #expect(try viaRules(in: archive) == nil)
        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
        let written = try #require(try viaRules(in: archive))
        #expect(Array(written.keys) == [rule.id])
        let entry = try #require(written[rule.id] as? [String: Any])
        #expect((entry["padstack"] as? String) == HorizontalProjectArchive.horizonPoolTentedCircularVia)
        #expect((entry["enabled"] as? Bool) == true)
        #expect((entry["order"] as? Int) == 0)
        let match = try #require(entry["match"] as? [String: Any])
        #expect((match["mode"] as? String) == "all")
        #expect((match["net"] as? String) == HorizontalProjectArchive.nullUUID)
        #expect((match["net_class"] as? String) == HorizontalProjectArchive.nullUUID)
        #expect((match["net_name_regex"] as? String) == "")
        let parameters = try #require(entry["parameter_set"] as? [String: Any])
        #expect((parameters["via_diameter"] as? Int) == 500_000)
        #expect((parameters["hole_diameter"] as? Int) == 200_000)

        // Read back, the rule is the file's, and saving again leaves it be.
        var reloaded = try HorizontalProject.loadSnapshot(of: archive)
        reloaded.rebaseURLs(onto: project)
        let read = try #require(reloaded.board)
        #expect(read.rules.statesViaRules)
        #expect(read.rules.viaRules.map(\.id) == [rule.id])
        try HorizontalProjectJSONApplicator.apply(board: read, in: reloaded, to: &archive)
        #expect(try viaRules(in: archive)?.count == 1)
    }

    /// A board whose via rules were all removed in the Rules editor states an
    /// empty set, and it stays empty: no rule comes back on load or on save.
    @Test func testABoardWhoseViaRulesWereAllRemovedKeepsNone() throws {
        let url = try oldTemplateProject(rules: ["via": [String: Any]()])
        let project = try HorizontalProject.load(from: url)
        let board = try #require(project.board)
        #expect(board.rules.statesViaRules)
        #expect(board.rules.viaRules.isEmpty)
        #expect(board.routeVia(netID: gnd) == nil)
        var archive = try HorizontalProjectArchive.completeProject(from: url)
        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
        #expect(try viaRules(in: archive)?.count == 0)
    }

    /// The Rules editor starts a new via rule with the board's default via,
    /// as Horizon's starts one with the pool's, where it was left blank.
    @Test func testTheRulesEditorStartsANewViaRuleWithTheDefaultVia() throws {
        let board = try #require(HorizontalProject.load(from: try oldTemplateProject()).board)
        let rule = HorizontalBoardRuleKind.via.defaultRule(context: HorizontalBoardRuleContext(board: board, netClasses: []), order: 0)
        #expect((rule["padstack"] as? String) == HorizontalProjectArchive.horizonPoolTentedCircularVia)
    }

    @Test func testRulesSharingAnOrderAreTakenByID() {
        let rules: [String: Any] = ["b": rule(order: 0, padstack: "b-via"), "a": rule(order: 0, padstack: "a-via")]
        #expect(routeVia(net: gnd, rules: rules)?.padstackID == "a-via", "whatever order the file's map comes back in")
    }

    // MARK: - Laid by a click

    private let padCenter = HorizontalPoint(x: 10_000_000, y: 10_000_000)
    private let groundVia = HorizontalBoardViaTemplate(
        padstackID: "gnd-via", diameter: 800_000, holeDiameter: 400_000, fromRules: true,
        parameterSet: ["via_diameter": 800_000, "hole_diameter": 400_000])

    /// A two-layer board with nothing on it but what a route lays.
    private func emptyBoard() -> HorizontalBoard {
        HorizontalBoard(
            url: URL(fileURLWithPath: "/tmp/route-via.hprj"), uuid: "b", name: "route-via",
            grid: .boardDefault,
            colors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil),
            stackupLayers: [
                HorizontalBoardStackupLayer(layer: 0, copperThickness: 35_000, substrateThickness: 1_500_000),
                HorizontalBoardStackupLayer(layer: -100, copperThickness: 35_000, substrateThickness: 0),
            ],
            userLayers: [], junctions: [:], junctionNetIDs: [:], netDetails: [:],
            tracks: [], netTies: [], lines: [], arcs: [], connectionLines: [], airwires: [],
            polygons: [], planes: [], keepouts: [], dimensions: [], decals: [], holes: [],
            vias: [], viaHoles: [], packages: [], packagePads: [], packageHoles: [],
            packagePolygons: [], packageLines: [], packageArcs: [], packageTexts: [], texts: [],
            boardPanels: [], physicalBounds: .empty, bounds: .empty
        )
    }

    /// The head of a route started on a ground test pad, as the first click
    /// leaves it, with `v` pressed.
    private func headOnThePad(placesVia: Bool = true) -> BoardTrackRouteHead {
        BoardTrackRouteHead(
            anchor: padCenter, anchorJunctionID: nil, anchorOnPad: true, netID: gnd,
            width: 200_000, layer: HorizontalBoardLayers.topCopper, placesVia: placesVia)
    }

    private func legs(from: HorizontalPoint, to: HorizontalPoint) -> [BoardTrackSegmentSpec] {
        BoardTrackRouting.route(from: from, to: to, horizontalFirst: true, cornerStyle: .ninety)
    }

    private func touches(_ tracks: [HorizontalSegment], _ point: HorizontalPoint) -> Bool {
        tracks.contains { $0.from == point || $0.to == point }
    }

    /// The case that went wrong: a route from a pad with `v` pressed got its
    /// via in the pad, at once, before the route went anywhere.
    @Test func testTheArmedViaGoesWhereTheClickTakesTheRouteNotInThePadItStartedOn() throws {
        var board = emptyBoard()
        let target = HorizontalPoint(x: 15_000_000, y: 12_000_000)
        let laid = BoardTrackRouting.lay(
            legs(from: padCenter, to: target), to: target, endsOnPad: false, via: groundVia,
            from: headOnThePad(), on: &board)

        #expect(laid.vias == 1)
        #expect(laid.segments == 2, "the two legs of a 90° route")
        let via = try #require(board.vias.first)
        #expect(via.position == target, "at the end of what the click laid")
        #expect(!(board.vias.contains { $0.position == padCenter }), "and none in the pad")
        #expect(via.padstackID == "gnd-via")
        #expect(via.size == 800_000)
        #expect(via.holeSize == 400_000)
        #expect(via.fromRules)
        #expect(via.netID == gnd)
        #expect(via.netSetID == nil, "on its tracks' net, as Horizon's router leaves a via, not pinned on it")
        #expect(via.connectedLayers == [HorizontalBoardLayers.topCopper, HorizontalBoardLayers.bottomCopper])
        #expect(board.viaHoles.map(\.position) == [target])
        #expect(board.viaHoles.first?.diameter == 400_000)

        #expect(board.tracks.allSatisfy { $0.layer == HorizontalBoardLayers.topCopper && $0.netID == gnd })
        #expect(touches(board.tracks, padCenter), "the route leaves the pad")
        #expect(touches(board.tracks, target), "and reaches the via")
        #expect(!board.junctions.values.contains(padCenter), "the pad takes the route with no junction on it")

        #expect(laid.head.anchor == target, "the route goes on from the via")
        #expect(laid.head.layer == HorizontalBoardLayers.bottomCopper, "on the far side")
        #expect(!laid.head.placesVia, "the via is dropped, not armed for the next click too")
        #expect(!laid.head.anchorOnPad)
        let junction = try #require(laid.head.anchorJunctionID)
        #expect(board.junctions[junction] == target, "from the via's junction")
        #expect(board.junctionNetIDs[junction] == gnd)

        // The next click lays on the bottom from the via, and drops no via.
        let next = HorizontalPoint(x: 15_000_000, y: 18_000_000)
        let more = BoardTrackRouting.lay(
            legs(from: target, to: next), to: next, endsOnPad: false, via: groundVia, from: laid.head, on: &board)
        #expect(more.vias == 0)
        #expect(board.vias.count == 1)
        let bottom = board.tracks.filter { $0.layer == HorizontalBoardLayers.bottomCopper }
        #expect(touches(bottom, target), "the bottom leg leaves the via")
        #expect(touches(bottom, next))
        #expect(board.junctions.values.filter { $0 == target }.count == 1, "the via and both legs share one junction")
    }

    /// A click on the end of the route itself, with a via armed, drops it
    /// there: on the track or via the route began from.
    @Test func testAClickOnTheEndOfTheRouteDropsTheArmedViaThere() throws {
        var board = emptyBoard()
        let trackEnd = HorizontalPoint(x: 4_000_000, y: 4_000_000)
        board.junctions["end"] = trackEnd
        board.junctionNetIDs["end"] = gnd
        var head = headOnThePad()
        head.anchor = trackEnd
        head.anchorJunctionID = "end"
        head.anchorOnPad = false

        let laid = BoardTrackRouting.lay([], to: trackEnd, endsOnPad: false, via: groundVia, from: head, on: &board)
        #expect(laid.segments == 0)
        #expect(laid.vias == 1)
        #expect(board.vias.first?.position == trackEnd)
        #expect(laid.head.anchorJunctionID == "end", "on the junction already there")
        #expect(board.junctions.count == 1)
        #expect(laid.head.layer == HorizontalBoardLayers.bottomCopper)
    }

    /// No via goes in a pad: not in the one the route starts on, nor in one a
    /// click ends it on. And with no via to drop, the armed one stays armed.
    @Test func testNoViaGoesInAPadAndNoneIsDroppedWithoutAShape() throws {
        var board = emptyBoard()
        for endsOnPad in [true, false] {
            let onPad = BoardTrackRouting.lay([], to: padCenter, endsOnPad: endsOnPad, via: groundVia, from: headOnThePad(), on: &board)
            #expect(onPad.vias + onPad.segments == 0)
            #expect(onPad.head == headOnThePad(), "still armed, on the pad")
            #expect(board.vias.isEmpty && board.junctions.isEmpty)
        }

        let otherPad = HorizontalPoint(x: 20_000_000, y: 10_000_000)
        let ended = BoardTrackRouting.lay(
            legs(from: padCenter, to: otherPad), to: otherPad, endsOnPad: true, via: groundVia, from: headOnThePad(), on: &board)
        #expect(ended.vias == 0)
        #expect(board.vias.isEmpty, "the pad it ends on takes the route")
        #expect(ended.head.layer == HorizontalBoardLayers.topCopper)

        var unshaped = emptyBoard()
        let target = HorizontalPoint(x: 15_000_000, y: 10_000_000)
        let laid = BoardTrackRouting.lay(
            legs(from: padCenter, to: target), to: target, endsOnPad: false, via: nil, from: headOnThePad(), on: &unshaped)
        #expect(laid.vias == 0)
        #expect(laid.head.placesVia)
        #expect(laid.head.layer == HorizontalBoardLayers.topCopper)
    }

    /// Without `v`, a click lays the route as it always has.
    @Test func testWithoutAViaArmedAClickOnlyLaysTheRoute() {
        var board = emptyBoard()
        let target = HorizontalPoint(x: 15_000_000, y: 12_000_000)
        let laid = BoardTrackRouting.lay(
            legs(from: padCenter, to: target), to: target, endsOnPad: false, via: groundVia,
            from: headOnThePad(placesVia: false), on: &board)
        #expect(laid.vias == 0)
        #expect(board.vias.isEmpty)
        #expect(laid.segments == 2)
        #expect(laid.head.anchor == target)
        #expect(laid.head.layer == HorizontalBoardLayers.topCopper)
        #expect(laid.head.anchorJunctionID != nil)
    }

    // MARK: - Written

    /// A new board's via rule, and the via a route drops from it, through the
    /// writer the canvas saves with. The writer used to give every new via
    /// the board's via template's padstack and skip writing any when the
    /// board had none, as a new board has not.
    @Test func testARouteViaIsWrittenWithItsRulesPadstackAndKeepsTakingItFromTheRules() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-route-via-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Untitled.horizontal")
        let defaultVia = "1c4d3f0a-8e7b-4a6e-9c3d-2b1a0f9e8d7c"
        try HorizontalProjectArchive.newProject(pool: HorizontalProjectPoolTemplate(defaultViaUUID: defaultVia), blankBoard: true).write(to: url)
        var archive = try HorizontalProjectArchive.completeProject(from: url)
        let project = try HorizontalProject.load(from: url)

        var board = try #require(project.board)
        #expect(board.vias.isEmpty)
        #expect(board.viaTemplate == nil, "no via to copy a shape from, which is the case that got no via")
        let via = try #require(board.routeVia(netID: nil), "the new board's via rule gives one")
        #expect(via.padstackID == defaultVia)
        #expect(via.fromRules)

        // What the canvas drops: the via, at a junction of its own.
        let position = HorizontalPoint(x: 5_000_000, y: 3_000_000)
        board.junctions["route-junction"] = position
        board.vias.append(HorizontalMarker(
            id: "route-via", position: position, size: via.diameter, holeSize: via.holeDiameter, layer: nil,
            connectedLayers: [HorizontalBoardLayers.topCopper, HorizontalBoardLayers.bottomCopper],
            padstackID: via.padstackID, fromRules: via.fromRules, parameterSet: via.parameterSet
        ))
        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)

        let data = try #require(archive.regularFileData(relativePath: "board.json"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let entry = try #require((json["vias"] as? [String: Any])?["route-via"] as? [String: Any])
        #expect((entry["padstack"] as? String) == defaultVia)
        #expect((entry["source"] as? String) == "rules")
        #expect((entry["from_rules"] as? Bool) == true)
        let parameters = try #require(entry["parameter_set"] as? [String: Any])
        #expect((parameters["via_diameter"] as? Int) == 500_000)
        #expect((parameters["hole_diameter"] as? Int) == 200_000)

        let reloaded = try HorizontalProject.loadSnapshot(of: archive)
        let read = try #require(reloaded.board?.vias.first { $0.id == "route-via" })
        #expect(read.position == position)
        #expect(read.padstackID == defaultVia)
        #expect(read.fromRules)
        #expect(read.size == 500_000)
    }
}
