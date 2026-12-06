import Foundation
import Testing
@testable import HorizontalNative

/// The route inspector's model: the track width rules as Horizon looks them
/// up, where a route's width comes from, the clearances a track keeps and the
/// rule each comes from, the edits that change the rules, and the exact
/// distances to what a route passes.
@Suite struct HorizontalRouteRulesTests {
    private let top = HorizontalBoardLayers.topCopper
    private let bottom = HorizontalBoardLayers.bottomCopper
    private let null = "00000000-0000-0000-0000-000000000000"
    private let power = "11111111-1111-1111-1111-111111111111"

    private var netDetails: [String: HorizontalNetDetails] {
        [
            "vcc": HorizontalNetDetails(id: "vcc", name: "VCC", netClassID: power, netClassName: "Power"),
            "gnd": HorizontalNetDetails(id: "gnd", name: "GND", netClassID: nil, netClassName: nil),
            "sig": HorizontalNetDetails(id: "sig", name: "SIG", netClassID: nil, netClassName: nil),
        ]
    }

    private func match(_ mode: String, netClass: String? = nil, net: String? = nil) -> JSONDictionary {
        ["mode": mode, "net": net ?? null, "net_class": netClass ?? null, "net_name_regex": ""]
    }

    private func widths(_ def: Int, min: Int = 100_000, max: Int = 10_000_000) -> JSONDictionary {
        ["min": min, "max": max, "def": def]
    }

    private var trackWidthRules: JSONDictionary {
        [
            "track_width": [
                "power": ["enabled": true, "order": 0, "match": match("net_class", netClass: power),
                          "widths": ["0": widths(500_000, min: 300_000, max: 2_000_000)]],
                "all": ["enabled": true, "order": 1, "match": match("all"),
                        "widths": ["0": widths(150_000), "-100": widths(250_000)]],
                "off": ["enabled": false, "order": -1, "match": match("all"), "widths": ["0": widths(900_000)]],
            ] as JSONDictionary
        ]
    }

    // MARK: - Track width rules

    @Test func testTrackWidthIsTheFirstEnabledRuleThatTakesTheNet() throws {
        let rules = HorizontalBoardRules(rules: trackWidthRules, netDetails: netDetails)
        #expect(rules.trackWidthRules.map(\.id) == ["off", "power", "all"])

        let power = try #require(rules.trackWidth(net: "vcc", layer: top))
        #expect(power.rule.id == "power")
        #expect(power.widths == HorizontalRuleTrackWidth.Widths(min: 300_000, max: 2_000_000, def: 500_000))

        #expect(rules.trackWidth(net: "gnd", layer: top)?.widths.def == 150_000)
        #expect(rules.trackWidth(net: "gnd", layer: bottom)?.widths.def == 250_000)
        // A route with no net yet: only a rule taking every net does.
        #expect(rules.trackWidth(net: nil, layer: top)?.rule.id == "all")
        // A layer the rule leaves out has Horizon's default widths
        // (BoardRules::update_for_board).
        #expect(rules.trackWidth(net: "vcc", layer: bottom)?.widths == .horizonDefault)
        #expect(HorizontalBoardRules(rules: nil, netDetails: netDetails).trackWidth(net: "gnd", layer: top) == nil)
    }

    @Test func testRulesThatShareAnOrderGoByID() {
        let json: JSONDictionary = [
            "clearance_copper": [
                "b": ["enabled": true, "order": 0, "layer": 10000, "match_1": match("all"), "match_2": match("all"),
                      "clearances": [["types": ["track", "track"], "clearance": 200_000]]],
                "a": ["enabled": true, "order": 0, "layer": 10000, "match_1": match("all"), "match_2": match("all"),
                      "clearances": [["types": ["track", "track"], "clearance": 300_000]]],
            ] as JSONDictionary
        ]
        let rules = HorizontalBoardRules(rules: json, netDetails: [:])
        #expect(rules.clearanceCopper(net1: "x", net2: "y", layer: top).id == "a")
        #expect(rules.clearanceCopper(net1: "x", net2: "y", layer: top).clearance(.track, .track) == 300_000)
        // No rule: the fallback, which has no id.
        #expect(HorizontalBoardRules.empty.clearanceCopper(net1: nil, net2: nil, layer: top).id == "")
    }

    // MARK: - Where the width comes from

    @Test func testARouteOnAPadTakesTheRulesAndOnATrackTheTracks() {
        let rules = HorizontalBoardRules(rules: trackWidthRules, netDetails: netDetails)
        let track = HorizontalSegment(
            id: "t", from: .zero, to: HorizontalPoint(x: 1_000_000, y: 0), width: 330_000, layer: top, netID: "vcc")
        var ruledTrack = track
        ruledTrack.widthFromRules = true

        // On a pad, the rules', a custom width or not.
        #expect(
            HorizontalRouteWidth.start(explicit: 420_000, onPad: true, startTrack: nil, net: "vcc", layer: top,
                                       rules: rules, tracks: [track])
            == .init(width: 500_000, source: .rule(id: "power")))
        // On a track, the track's; on one whose width is the rules', theirs.
        #expect(
            HorizontalRouteWidth.start(explicit: 420_000, startTrack: track, net: "vcc", layer: top, rules: rules, tracks: [track])
            == .init(width: 330_000, source: .track(id: "t")))
        #expect(
            HorizontalRouteWidth.start(explicit: nil, startTrack: ruledTrack, net: "vcc", layer: top, rules: rules, tracks: [track])
            == .init(width: 500_000, source: .rule(id: "power")))
        // Anywhere else a custom width, then the rules'.
        #expect(
            HorizontalRouteWidth.start(explicit: 420_000, startTrack: nil, net: "vcc", layer: top, rules: rules, tracks: [track])
            == .init(width: 420_000, source: .custom))
        #expect(
            HorizontalRouteWidth.start(explicit: nil, startTrack: nil, net: "vcc", layer: top, rules: rules, tracks: [track])
            == .init(width: 500_000, source: .rule(id: "power")))
        // Without rules: what most of the net's tracks have, then nothing to go on.
        #expect(
            HorizontalRouteWidth.fromRules(net: "vcc", layer: top, rules: .empty, tracks: [track])
            == .init(width: 330_000, source: .existingTracks))
        #expect(
            HorizontalRouteWidth.fromRules(net: "vcc", layer: top, rules: .empty, tracks: [])
            == .init(width: 200_000, source: .fallback))

        #expect(!HorizontalRouteWidthSource.custom.followsRules)
        #expect(!HorizontalRouteWidthSource.track(id: "t").followsRules)
        #expect(HorizontalRouteWidthSource.rule(id: "power").followsRules)
        #expect(HorizontalRouteWidthSource.existingTracks.followsRules)
    }

    // MARK: - Clearances

    private var clearanceRules: JSONDictionary {
        [
            "clearance_copper": [
                "hv": ["enabled": true, "order": 0, "layer": 10000,
                       "match_1": match("net", net: "vcc"), "match_2": match("all"),
                       "clearances": [["types": ["track", "track"], "clearance": 500_000],
                                      ["types": ["pad", "track"], "clearance": 600_000]]],
                "default": ["enabled": true, "order": 1, "layer": 10000,
                            "match_1": match("all"), "match_2": match("all"),
                            "clearances": [["types": ["track", "track"], "clearance": 150_000],
                                           ["types": ["track", "pad"], "clearance": 200_000],
                                           ["types": ["track", "via"], "clearance": 175_000]]],
            ] as JSONDictionary,
            "clearance_copper_other": [
                "edge": ["enabled": true, "order": 0, "layer": 10000, "match": match("all"),
                         "clearances": [["types": ["track", "board_edge"], "clearance": 300_000]]],
            ] as JSONDictionary,
        ]
    }

    @Test func testSpacingListsTheRuleMostOtherNetsGetAndTheOthers() throws {
        let rules = HorizontalBoardRules(rules: clearanceRules, netDetails: netDetails)
        let names = HorizontalRouteRuleNames(netDetails: netDetails, netClasses: [])
        let spacing = HorizontalRouteSpacing.make(
            net: "gnd", layer: top, rules: rules, otherNets: ["sig", "vcc", nil],
            keepoutClasses: [], names: names)

        #expect(spacing.copperRule.id == "default")
        #expect(spacing.copperRule.brief == "All / All · Any layer")
        func row(_ id: String) throws -> HorizontalRouteSpacing.Row {
            try #require(spacing.rows.first { $0.id == id }, Comment(rawValue: id))
        }
        #expect(try row("copper/track").clearance == 150_000)
        #expect(try row("copper/pad").clearance == 200_000)
        #expect(try row("copper/via").clearance == 175_000)
        // What the rule leaves out is RuleClearanceCopper's 0.1 mm.
        #expect(try row("copper/plane").clearance == 100_000)
        #expect(try row("other/board_edge").clearance == 300_000)
        #expect(try row("other/board_edge").rule.id == "edge")

        // VCC gets the HV rule with GND, and says so.
        let other = try #require(spacing.otherCopperRules.first)
        #expect(other.rule.id == "hv")
        #expect(other.rule.brief == "Net VCC / All · Any layer")
        #expect(other.netCount == 1)
        #expect(other.widest == 600_000)

        let empty = HorizontalRouteSpacing.make(
            net: "gnd", layer: top, rules: .empty, otherNets: ["sig"], keepoutClasses: ["shield"], names: names)
        #expect(empty.copperRule.id == nil)
        #expect(empty.otherRule.id == nil)
        #expect(empty.rows.last?.table == .keepout("shield"))
        #expect(empty.rows.last?.clearance == 0)
    }

    // MARK: - Editing the rules

    @Test func testEditingATrackWidthRuleWidensItsRangeToTakeTheDefault() throws {
        let edited = try #require(HorizontalRouteRuleEditing.applying(
            .trackWidth(ruleID: "power", layer: top, widths: .init(min: 300_000, max: 2_000_000, def: 2_500_000)),
            to: trackWidthRules, copperLayers: [top, bottom]))
        let rules = HorizontalBoardRules(rules: edited, netDetails: netDetails)
        #expect(rules.trackWidth(net: "vcc", layer: top)?.widths
                == HorizontalRuleTrackWidth.Widths(min: 300_000, max: 2_500_000, def: 2_500_000))
        // The other layers and rules are as they were.
        #expect(rules.trackWidth(net: "gnd", layer: bottom)?.widths.def == 250_000)

        // The same widths again change nothing; a rule that isn't there neither.
        #expect(HorizontalRouteRuleEditing.applying(
            .trackWidth(ruleID: "power", layer: top, widths: .init(min: 300_000, max: 2_000_000, def: 500_000)),
            to: trackWidthRules, copperLayers: [top]) == nil)
        #expect(HorizontalRouteRuleEditing.applying(
            .trackWidth(ruleID: "nope", layer: top, widths: .horizonDefault), to: trackWidthRules, copperLayers: [top]) == nil)
    }

    @Test func testAddingATrackWidthRuleGivesEveryNetTheWidth() throws {
        let edited = try #require(HorizontalRouteRuleEditing.applying(
            .addTrackWidthRule(layer: bottom, width: 450_000), to: [:], copperLayers: [top, bottom],
            newRuleID: { "new" }))
        let rules = HorizontalBoardRules(rules: edited, netDetails: netDetails)
        let rule = try #require(rules.trackWidthRules.first)
        #expect(rule.id == "new")
        #expect(rule.match.mode == .all)
        #expect(rules.trackWidth(net: "sig", layer: bottom)?.widths.def == 450_000)
        #expect(rules.trackWidth(net: "sig", layer: top)?.widths == .horizonDefault)
        #expect(Set(rule.widths.keys) == [top, bottom])
        // After the rules already there.
        let after = try #require(HorizontalRouteRuleEditing.applying(
            .addTrackWidthRule(layer: top, width: 300_000), to: trackWidthRules, copperLayers: [top], newRuleID: { "new" }))
        #expect((after.dictionary("track_width")?.dictionary("new"))?.int("order") == 2)
    }

    @Test func testEditingAClearanceFindsItsEntryEitherWayRound() throws {
        let edited = try #require(HorizontalRouteRuleEditing.applying(
            .copperClearance(ruleID: "hv", .track, .pad, 650_000), to: clearanceRules, copperLayers: [top]))
        let entries = try #require(edited.dictionary("clearance_copper")?.dictionary("hv")?["clearances"] as? [JSONDictionary])
        // The file's ["pad", "track"] entry, changed in place.
        #expect(entries.count == 2)
        #expect(entries.first { ($0["types"] as? [String]) == ["pad", "track"] }?.int("clearance") == 650_000)

        let added = try #require(HorizontalRouteRuleEditing.applying(
            .copperClearance(ruleID: "default", .track, .plane, 250_000), to: clearanceRules, copperLayers: [top]))
        let rules = HorizontalBoardRules(rules: added, netDetails: netDetails)
        #expect(rules.clearanceCopper(net1: "gnd", net2: "sig", layer: top).clearance(.plane, .track) == 250_000)
        #expect(rules.clearanceCopper(net1: "gnd", net2: "sig", layer: top).clearance(.track, .track) == 150_000)

        #expect(HorizontalRouteRuleEditing.applying(
            .copperClearance(ruleID: "default", .via, .track, 175_000), to: clearanceRules, copperLayers: [top]) == nil,
       "an entry that already has the value")

        let other = try #require(HorizontalRouteRuleEditing.applying(
            .copperOtherClearance(ruleID: "edge", copper: .track, nonCopper: .holeNPTH, 220_000),
            to: clearanceRules, copperLayers: [top]))
        let otherRule = HorizontalBoardRules(rules: other, netDetails: [:]).clearanceCopperOther(net: "gnd", layer: top)
        #expect(otherRule.clearance(copper: .track, nonCopper: .holeNPTH) == 220_000)
        #expect(otherRule.clearance(copper: .track, nonCopper: .boardEdge) == 300_000)
    }

    @Test func testAClearanceWithNoRuleGetsACatchAllRule() throws {
        let edited = try #require(HorizontalRouteRuleEditing.applying(
            .copperClearance(ruleID: nil, .track, .via, 180_000), to: [:], copperLayers: [top], newRuleID: { "made" }))
        let rule = HorizontalBoardRules(rules: edited, netDetails: [:]).clearanceCopper(net1: "a", net2: "b", layer: bottom)
        #expect(rule.id == "made")
        #expect(rule.clearance(.via, .track) == 180_000)
        #expect(rule.clearance(.track, .track) == 100_000)
        // A rule Horizontal adds keeps 0.025 mm beyond, where Horizon's
        // fallback, and a file that leaves it out, keep 0.05 mm.
        #expect(rule.routingOffset == 25_000)

        let other = try #require(HorizontalRouteRuleEditing.applying(
            .copperOtherClearance(ruleID: nil, copper: .track, nonCopper: .boardEdge, 300_000), to: [:],
            copperLayers: [top], newRuleID: { "o" }))
        let otherRule = HorizontalBoardRules(rules: other, netDetails: [:]).clearanceCopperOther(net: "a", layer: top)
        #expect(otherRule.id == "o")
        #expect(otherRule.clearance(copper: .track, nonCopper: .boardEdge) == 300_000)
        #expect(otherRule.routingOffset == 25_000)

        let keepout = try #require(HorizontalRouteRuleEditing.applying(
            .keepoutClearance(ruleID: nil, keepoutClass: "shield", copper: .track, 400_000), to: [:],
            copperLayers: [top], newRuleID: { "k" }))
        let keepoutRule = HorizontalBoardRules(rules: keepout, netDetails: [:])
            .clearanceCopperKeepout(net: "a", keepoutClass: "shield")
        #expect(keepoutRule.id == "k")
        #expect(keepoutRule.clearance(.track) == 400_000)
        #expect(keepoutRule.routingOffset == 25_000)
        #expect(HorizontalBoardRules(rules: keepout, netDetails: [:])
            .clearanceCopperKeepout(net: "a", keepoutClass: "other").id == "", "the rule takes keepouts of its class")
    }

    @Test func testEditingAViaRulesSizeKeepsItsOtherParameters() throws {
        let stated: JSONDictionary = ["via": ["v": [
            "enabled": true, "order": 0, "match": match("all"), "padstack": "ps",
            "parameter_set": ["via_diameter": 500_000, "hole_diameter": 200_000, "via_solder_mask_expansion": 50_000]
        ] as JSONDictionary] as JSONDictionary]
        let rule = try #require(HorizontalBoardRules(rules: stated, netDetails: [:]).via(net: "gnd"))
        let edited = try #require(HorizontalRouteRuleEditing.applying(
            .viaParameters(rule: rule, diameter: 600_000, holeDiameter: 300_000), to: stated, copperLayers: [top]))
        let parameters = try #require(edited.dictionary("via")?.dictionary("v")?.dictionary("parameter_set"))
        #expect(parameters.int("via_diameter") == 600_000)
        #expect(parameters.int("hole_diameter") == 300_000)
        #expect(parameters.int("via_solder_mask_expansion") == 50_000)
        #expect(edited.dictionary("via")?.dictionary("v")?.string("padstack") == "ps")
        #expect(HorizontalRouteRuleEditing.applying(
            .viaParameters(rule: rule, diameter: 500_000, holeDiameter: 200_000), to: stated, copperLayers: [top]) == nil)

        // The via rule a board stating none is given at load isn't in its
        // file: the edit writes it, at the new size.
        let given = HorizontalRuleVia.horizonDefault(boardID: "board", padstackID: "ps")
        let written = try #require(HorizontalRouteRuleEditing.applying(
            .viaParameters(rule: given, diameter: 450_000, holeDiameter: 200_000), to: [:], copperLayers: [top]))
        let reread = try #require(HorizontalBoardRules(rules: written, netDetails: [:]).via(net: nil))
        #expect(reread.id == given.id)
        #expect(reread.padstackID == "ps")
        #expect(reread.parameterSet["via_diameter"] == 450_000)

        let added = try #require(HorizontalRouteRuleEditing.applying(
            .addViaRule(padstackID: "ps", diameter: 500_000, holeDiameter: 250_000), to: [:], copperLayers: [top],
            newRuleID: { "new" }))
        let addedRule = try #require(HorizontalBoardRules(rules: added, netDetails: [:]).via(net: "sig"))
        #expect(addedRule.id == "new")
        #expect(addedRule.parameterSet["hole_diameter"] == 250_000)
    }

    @MainActor
    @Test func testTheInspectorSaysWhereTheViaComesFrom() {
        var board = HorizontalGerberExportFixture.board()
        board.netDetails = netDetails
        board.takeRules(trackWidthRules)
        let model = HorizontalRouteInspectorModel()
        func input(via: HorizontalBoardViaTemplate?, custom: Bool) -> HorizontalRouteInspectorInput {
            HorizontalRouteInspectorInput(
                board: board, netClasses: [], layer: top, netID: "gnd", width: 150_000,
                widthSource: .rule(id: "all"), hasStarted: true, isRouterMode: false, route: [],
                connecting: [], via: via, viaArmed: false, customVia: custom, rulesRevision: 0)
        }
        let ruled = board.routeVia(netID: "gnd")
        let fromRules = model.makeState(input(via: ruled, custom: false)).via
        #expect(fromRules.rule?.id == board.rules.viaRules.first?.id)
        #expect(fromRules.ruleBrief == "All")
        #expect(fromRules.diameter == 500_000)
        #expect(!fromRules.isCustom)

        var own = ruled
        own?.diameter = 650_000
        let custom = model.makeState(input(via: own, custom: true)).via
        #expect(custom.isCustom)
        #expect(custom.diameter == 650_000)
        #expect(custom.ruleDiameter == 500_000, "what the rules would give")

        let none = model.makeState(input(via: nil, custom: false)).via
        #expect(!none.canDrop)
        #expect(none.defaultPadstackID == board.defaultViaPadstackID)
    }

    /// A width or via size typed in the inspector is a custom one, never a
    /// change to the rules, even typed while it shows the rules' values; Define
    /// Rule then makes the custom value the rule's.
    @MainActor
    @Test func testATypedWidthOrViaIsCustomAndDefineRuleMakesItTheRules() throws {
        var board = HorizontalGerberExportFixture.board()
        board.netDetails = netDetails
        board.takeRules(trackWidthRules)
        let model = HorizontalRouteInspectorModel()
        func state(net: String = "vcc", width: Double, source: HorizontalRouteWidthSource,
                   rules: HorizontalBoard? = nil) -> HorizontalRouteInspectorState {
            model.makeState(HorizontalRouteInspectorInput(
                board: rules ?? board, netClasses: [], layer: top, netID: net, width: width,
                widthSource: source, hasStarted: true, isRouterMode: false, route: [],
                connecting: [], via: board.routeVia(netID: net), viaArmed: false, customVia: false, rulesRevision: 0))
        }

        // Shown the rules' width, a typed one is custom; the one shown changes nothing.
        let ruled = state(width: 500_000, source: .rule(id: "power"))
        #expect(ruled.command(typingWidth: 600_000) == .useCustomWidth(600_000))
        #expect(ruled.command(typingWidth: 500_000) == nil)
        #expect(ruled.command(typingWidth: 0) == nil)
        #expect(ruled.defineWidthRule == nil, "the width is already the rules'")

        // A custom width: Define Rule makes it the default of the rule that
        // takes the net on the layer, which then gives it.
        let custom = state(width: 2_500_000, source: .custom)
        let define = try #require(custom.defineWidthRule)
        #expect(define == .trackWidth(ruleID: "power", layer: top,
                                           widths: .init(min: 300_000, max: 2_000_000, def: 2_500_000)))
        let defined = try #require(HorizontalRouteRuleEditing.applying(define, to: trackWidthRules, copperLayers: [top, bottom]))
        let rules = HorizontalBoardRules(rules: defined, netDetails: netDetails)
        #expect(HorizontalRouteWidth.fromRules(net: "vcc", layer: top, rules: rules, tracks: [])
                == .init(width: 2_500_000, source: .rule(id: "power")))
        #expect(rules.trackWidth(net: "vcc", layer: top)?.widths.max == 2_500_000, "the range takes it")
        // The width of the track the route continues is defined the same way.
        #expect(state(width: 330_000, source: .track(id: "t")).defineWidthRule
                == .trackWidth(ruleID: "power", layer: top, widths: .init(min: 300_000, max: 2_000_000, def: 330_000)))
        // With no rule taking the net, Define Rule adds one taking every net.
        var unruled = board
        unruled.takeRules([:])
        #expect(state(width: 420_000, source: .custom, rules: unruled).defineWidthRule
                == .addTrackWidthRule(layer: top, width: 420_000))

        // The via: a typed size is the via's own, whether it showed the rules' or not.
        var via = ruled.via
        #expect(!via.isCustom)
        let diameter = try #require(via.diameter)
        let hole = try #require(via.holeDiameter)
        #expect(via.command(diameter: 700_000, holeDiameter: hole) == .useCustomVia(diameter: 700_000, holeDiameter: hole))
        #expect(via.command(diameter: diameter, holeDiameter: hole) == nil)
        #expect(via.defineRule == nil, "the via is already the rules'")
        via.isCustom = true
        via.diameter = 700_000
        let rule = try #require(via.rule)
        #expect(via.defineRule == .viaParameters(rule: rule, diameter: 700_000, holeDiameter: hole))
        let viaDefined = try #require(HorizontalRouteRuleEditing.applying(
            try unwrap(via.defineRule), to: trackWidthRules, copperLayers: [top]))
        #expect((HorizontalBoardRules(rules: viaDefined, netDetails: netDetails).via(net: "vcc")?
            .parameterSet["via_diameter"]) == 700_000)
        via.rule = nil
        #expect(via.defineRule == .addViaRule(padstackID: via.defaultPadstackID, diameter: 700_000, holeDiameter: hole))
    }

    /// A route started on a pad or a track drops the custom width and via;
    /// anywhere else they hold.
    @MainActor
    @Test func testARouteStartedOnAPadOrATrackClearsTheCustomWidthAndVia() {
        let settings = HorizontalBoardToolSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        settings.setExplicitTrackWidth(420_000)
        settings.setVia(diameter: 650_000, holeDiameter: 300_000)
        settings.startRoute(onPadOrTrack: false)
        #expect(settings.explicitTrackWidth == 420_000)
        #expect(settings.viaDiameter == 650_000)
        #expect(settings.viaHoleDiameter == 300_000)

        settings.startRoute(onPadOrTrack: true)
        #expect(settings.explicitTrackWidth == nil)
        #expect(settings.viaDiameter == nil)
        #expect(settings.viaHoleDiameter == nil)
    }

    @Test func testABoardTakesItsRulesWithoutAReload() {
        var board = HorizontalGerberExportFixture.board()
        board.netDetails = netDetails
        board.takeRules(trackWidthRules)
        #expect(board.rules.trackWidth(net: "vcc", layer: top)?.rule.id == "power")
        // A board whose rules state no via rule gets Horizon's, as it does at load.
        #expect(board.rules.viaRules.count == 1)
        var other = HorizontalGerberExportFixture.board()
        other.takeRules(of: board)
        #expect(other.rules == board.rules)
    }

    // MARK: - Nearest

    private func probe(_ items: [HorizontalRouteClearanceProbe.Item]) -> HorizontalRouteClearanceProbe {
        HorizontalRouteClearanceProbe(items: items, cellSize: 500_000)
    }

    private func item(
        _ kind: HorizontalRouteClearanceProbe.Kind, _ id: String, net: String? = nil,
        layer: Int? = nil, shape: HorizontalRouteClearanceProbe.Shape, points: [HorizontalPoint]
    ) -> HorizontalRouteClearanceProbe.Item {
        HorizontalRouteClearanceProbe.Item(
            kind: kind, id: id, netID: net, label: id,
            layerMin: layer ?? bottom, layerMax: layer ?? top,
            box: HorizontalRouteClearanceProbe.bounds(points, growth: 500_000), shape: shape)
    }

    @Test func testNearestMeasuresCopperToCopperWithTheClearanceItNeeds() throws {
        let mm = 1_000_000.0
        func p(_ x: Double, _ y: Double) -> HorizontalPoint { HorizontalPoint(x: x * mm, y: y * mm) }
        // A track 1 mm above the route's centreline, 0.2 mm wide.
        let track = item(.track, "track", net: "sig", layer: top,
                         shape: .path([p(0, 1), p(5, 1)], halfWidth: 0.1 * mm), points: [p(0, 1), p(5, 1)])
        let square = [p(2, -1.5), p(3, -1.5), p(3, -0.5), p(2, -0.5)]
        let pad = item(.pad, "pad", net: "vcc", layer: top, shape: .polygon(square), points: square)
        let via = item(.via, "via", net: "gnd", shape: .disc(p(6, 0), radius: 0.25 * mm), points: [p(6, 0)])
        let ownNet = item(.track, "own", net: "gnd", layer: top,
                          shape: .path([p(0, 0.2), p(5, 0.2)], halfWidth: 0.1 * mm), points: [p(0, 0.2), p(5, 0.2)])
        let bottomTrack = item(.track, "below", net: "sig", layer: bottom,
                               shape: .path([p(0, 0), p(5, 0)], halfWidth: 0.1 * mm), points: [p(0, 0), p(5, 0)])
        let start = item(.pad, "start", net: nil, layer: top,
                         shape: .polygon([p(-0.5, -0.5), p(0.5, -0.5), p(0.5, 0.5), p(-0.5, 0.5)]), points: [p(0, 0)])
        let edge = item(.boardEdge, "edge", shape: .path([p(-10, -3), p(10, -3)], halfWidth: 0), points: [p(-10, -3), p(10, -3)])

        let measured = probe([track, pad, via, ownNet, bottomTrack, start, edge]).nearest(
            route: [[p(0, 0), p(5, 0)]], width: 0.2 * mm, layer: top, net: "gnd",
            connecting: [p(0, 0)], radius: 2 * mm
        ) { item in
            switch item.kind {
            case .pad: (0.6 * mm, 0, "pads")
            case .boardEdge: (0.3 * mm, 0, "edge")
            default: (0.15 * mm, 0, "copper")
            }
        }
        let byID = Dictionary(uniqueKeysWithValues: measured.map { ($0.objectID, $0) })
        // 1 mm between centrelines less two half widths.
        try expectEqual(#require(byID["track"]).gap, 0.8 * mm, accuracy: 1)
        // To the pad's edge, 0.5 mm off the centreline, less the route's half width.
        try expectEqual(#require(byID["pad"]).gap, 0.4 * mm, accuracy: 1)
        try expectEqual(#require(byID["pad"]).margin, -0.2 * mm, accuracy: 1)
        // The route ends 1 mm from the via's centre; its own net's via is
        // passed over, as is its own net's track and what it starts on.
        #expect(byID["via"] == nil)
        #expect(byID["own"] == nil)
        #expect(byID["start"] == nil)
        #expect(byID["below"] == nil, "the bottom layer's track")
        #expect(byID["edge"] == nil, "2.9 mm off, beyond the 2 mm looked at")
        // Least margin first.
        #expect(measured.first?.objectID == "pad")
    }

    @Test func testNearestKeepsTheLeastMarginOfEachKindAndTouchingCountsAsZero() throws {
        let mm = 1_000_000.0
        func p(_ x: Double, _ y: Double) -> HorizontalPoint { HorizontalPoint(x: x * mm, y: y * mm) }
        let near = item(.track, "near", net: "a", layer: top,
                        shape: .path([p(0, 0.5), p(5, 0.5)], halfWidth: 0.05 * mm), points: [p(0, 0.5), p(5, 0.5)])
        let tight = item(.track, "tight", net: "b", layer: top,
                         shape: .path([p(0, -0.7), p(5, -0.7)], halfWidth: 0.05 * mm), points: [p(0, -0.7), p(5, -0.7)])
        let crossing = item(.via, "crossing", net: "c", shape: .disc(p(2, 0), radius: 0.2 * mm), points: [p(2, 0)])
        let measured = probe([near, tight, crossing]).nearest(
            route: [[p(0, 0), p(5, 0)]], width: 0.1 * mm, layer: top, net: "x", connecting: [], radius: 2 * mm
        ) { item in
            (item.id == "tight" ? 1.0 * mm : 0.1 * mm, 0, "rule")
        }
        // "near" is closer, but "tight" asks for more than it has.
        let tracks = measured.filter { $0.kind == .track }
        #expect(tracks.map(\.objectID) == ["tight"])
        let via = try #require(measured.first { $0.kind == .via })
        #expect(via.gap <= 0)
        #expect(measured.first?.objectID == "tight")
    }

    @Test func testCopperInsideTheRoutingOffsetIsLegalButFlagged() throws {
        let mm = 1_000_000.0
        func p(_ x: Double, _ y: Double) -> HorizontalPoint { HorizontalPoint(x: x * mm, y: y * mm) }
        // 0.2 mm apart, copper to copper: the rules ask 0.15, the router 0.15 + 0.1.
        let track = item(.track, "t", net: "a", layer: top,
                         shape: .path([p(0, 0.3), p(5, 0.3)], halfWidth: 0.05 * mm), points: [p(0, 0.3), p(5, 0.3)])
        let measured = try #require(probe([track]).nearest(
            route: [[p(0, 0), p(5, 0)]], width: 0.1 * mm, layer: top, net: "x", connecting: [], radius: 2 * mm
        ) { _ in (0.15 * mm, 0.1 * mm, "rule") }.first)
        expectEqual(measured.gap, 0.2 * mm, accuracy: 1)
        #expect(measured.margin > 0)
        #expect(measured.isInsideRoutingOffset)
    }

    @Test func testTheRulesReadTheirRoutingOffsetAndTheRouterKeepsIt() throws {
        var json = clearanceRules
        var copper = try #require(json["clearance_copper"] as? JSONDictionary)
        var rule = try #require(copper["default"] as? JSONDictionary)
        rule["routing_offset"] = 80_000
        copper["default"] = rule
        json["clearance_copper"] = copper
        let rules = HorizontalBoardRules(rules: json, netDetails: netDetails)
        #expect(rules.clearanceCopper(net1: "gnd", net2: "sig", layer: top).routingOffset == 80_000)
        // Left out of the file: RuleClearanceCopper's 0.05 mm, the fallback's too.
        #expect(rules.clearanceCopperOther(net: "gnd", layer: top).routingOffset == 50_000)
        #expect(HorizontalBoardRules.empty.clearanceCopper(net1: nil, net2: nil, layer: top).routingOffset == 50_000)

        let codes = [0: "gnd", 1: "sig"]
        let check = HorizontalRouterClearances(rules: rules, netIDForCode: codes)
        let router = HorizontalRouterClearances(rules: rules, netIDForCode: codes, includesRoutingOffset: true)
        #expect(check.clearance(.track, net: 0, .track, net: 1, on: top) == 150_000, "the rules check's number")
        #expect(router.clearance(.track, net: 0, .track, net: 1, on: top) == 230_000, "plus the routing offset")
        #expect(router.clearance(.track, net: 0, .boardEdge, net: -1, on: top) == 350_000)
        #expect(router.clearance(.track, net: 0, .track, net: 0, on: top) == 0, "its own net still touches")
        #expect(router.clearance(.track, net: 0, .keepout("shield"), net: -1, on: top) == 0,
                "no keepout rule: Horizon's router keeps nothing")

        let names = HorizontalRouteRuleNames(netDetails: netDetails, netClasses: [])
        let spacing = HorizontalRouteSpacing.make(
            net: "gnd", layer: top, rules: rules, otherNets: ["sig"], keepoutClasses: [], names: names)
        #expect(spacing.copperRule.routingOffset == 80_000)
        #expect(spacing.otherRule.routingOffset == 50_000)

        let edited = try #require(HorizontalRouteRuleEditing.applying(
            .routingOffset(table: .copperOther, ruleID: "edge", 20_000), to: json, copperLayers: [top]))
        #expect(HorizontalBoardRules(rules: edited, netDetails: [:]).clearanceCopperOther(net: "gnd", layer: top).routingOffset
                == 20_000)
        let made = try #require(HorizontalRouteRuleEditing.applying(
            .routingOffset(table: .copper, ruleID: nil, 0), to: [:], copperLayers: [top], newRuleID: { "made" }))
        let madeRule = HorizontalBoardRules(rules: made, netDetails: [:]).clearanceCopper(net1: "a", net2: "b", layer: top)
        #expect(madeRule.id == "made")
        #expect(madeRule.routingOffset == 0)
        #expect(madeRule.clearance(.track, .track) == 100_000, "the fallback's clearances")
    }

    @Test func testTheProbeFindsABoardsPadsByOwnerAndThroughHolePadsByTheirHole() {
        var board = HorizontalGerberExportFixture.board()
        board.packages = [HorizontalPlacement(id: "PKG", position: .zero, angle: 0, mirrored: false, label: "R3")]
        board.packagePads = [HorizontalPolygon(
            id: "PKG/pad/P1/shape/s/layer/0",
            polygonVertices: [HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: 1, y: 0), HorizontalPoint(x: 1, y: 1)]
                .map { HorizontalPolygonVertex(position: $0) },
            layer: top, netID: "VCC", metadata: ["Pad": "2"])]
        board.packageHoles = [HorizontalHole(id: "PKG/pad/P1/hole/h", position: .zero, diameter: 300_000, plated: true)]
        let items = HorizontalRouteClearanceProbe.items(of: board)
        let pad = items.first { $0.id.hasPrefix("PKG/pad") }
        #expect(pad?.kind == .padThroughHole)
        #expect(pad?.label == "Pad R3.2")
        #expect(pad?.netID == "vcc")
        #expect(!(items.contains { $0.kind == .hole }), "a plated hole is its pad's")
    }
}
