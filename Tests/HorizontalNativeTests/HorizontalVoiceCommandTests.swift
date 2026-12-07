import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// Voice control without a microphone: how a name said out loud turns into
/// one of the design's objects, how a sentence turns into a command, and what
/// running the command does to a registered document. The one test that needs
/// the speech model is opt-in.
@Suite(.serialized(on: .dispatchSessions, .liveDocuments)) struct HorizontalVoiceCommandTests {
    private let design = [
        HorizontalDesignObject(kind: .component, name: "R18", detail: "1 kΩ"),
        HorizontalDesignObject(kind: .component, name: "R180", detail: "10 kΩ"),
        HorizontalDesignObject(kind: .component, name: "U1", detail: "OPA2188"),
        HorizontalDesignObject(kind: .net, name: "GND", detail: "default"),
        HorizontalDesignObject(kind: .net, name: "GND_ANALOG", detail: "default"),
        HorizontalDesignObject(kind: .net, name: "3V3", detail: "power"),
    ]

    /// A design where the same number belongs to more than one kind of part,
    /// and where a net's name starts with a word that is also a kind.
    private let parts = [
        HorizontalDesignObject(kind: .component, name: "C123", detail: "100 nF"),
        HorizontalDesignObject(kind: .component, name: "C124", detail: "100 nF"),
        HorizontalDesignObject(kind: .component, name: "R123", detail: "1 kΩ"),
        HorizontalDesignObject(kind: .component, name: "R12", detail: "10 kΩ"),
        HorizontalDesignObject(kind: .component, name: "TP5", detail: ""),
        HorizontalDesignObject(kind: .component, name: "U3", detail: "STM32"),
        HorizontalDesignObject(kind: .net, name: "GND", detail: "default"),
        HorizontalDesignObject(kind: .net, name: "LED Red", detail: "default"),
        HorizontalDesignObject(kind: .net, name: "RESET", detail: "default"),
        HorizontalDesignObject(kind: .net, name: "+3.3V_DIG", detail: "power"),
        HorizontalDesignObject(kind: .net, name: "+3.3V_PLL", detail: "power"),
    ]

    private func names(_ query: String) -> [String] {
        HorizontalSpokenMatcher.matches(query, in: design).map(\.name)
    }

    private func within(_ family: HorizontalObjectFamily, _ answer: String) -> [String] {
        HorizontalSpokenMatcher.matches(answer, family: family, in: parts).map(\.name)
    }

    private func said(_ query: String) -> [String] {
        HorizontalSpokenMatcher.matches(query, in: parts).map(\.name)
    }

    // MARK: - Names

    /// Speech-to-text does not agree with itself about a reference designator,
    /// so the shapes it produces all have to land on the same component.
    @MainActor @Test func testAReferenceDesignatorIsFoundHoweverItWasSaid() {
        #expect(names("R18") == ["R18"])
        #expect(names("r18") == ["R18"])
        #expect(names("R 18") == ["R18"])
        #expect(names("  r 1 8 ") == ["R18"])
        #expect(names("R18") == ["R18"], "an exact match is not widened to R180")
        #expect(Set(names("R1")) == ["R18", "R180"], "an inexact one offers both")
    }

    /// Net names carry separators nobody says out loud.
    @MainActor @Test func testNetNamesMatchWithoutTheirSeparators() {
        #expect(names("GND") == ["GND"], "the exact net, not both grounds")
        #expect(Set(names("gndanalog")) == ["GND_ANALOG"])
        #expect(names("gnd_") == ["GND"])
        #expect(Set(names("nd")) == ["GND", "GND_ANALOG"])
        #expect(names("3v3") == ["3V3"])
        #expect(names("").count == design.count)
        #expect(names("C99") == [])
    }

    /// "Highlight capacitor 123": the number is read within the kind, so R123
    /// is not offered alongside C123 — unless the kind is the wide one.
    @MainActor @Test func testANumberIsReadWithinTheKindThatWasAsked() {
        #expect(within(.capacitor, "123") == ["C123"])
        #expect(within(.resistor, "123") == ["R123"])
        #expect(within(.resistor, "12") == ["R12"], "the whole number, not a prefix of one")
        #expect(Set(within(.component, "123")) == ["C123", "R123"])
        #expect(within(.capacitor, "5") == [], "there is no capacitor 5, and TP5 is not one")
        #expect(within(.testPoint, "5") == ["TP5"])
        #expect(within(.net, "123") == [], "a net is named, not numbered")
    }

    /// What the answer says wins over the kind that was asked.
    @MainActor @Test func testWhatTheAnswerSaysWinsOverTheKindThatWasAsked() {
        #expect(within(.resistor, "C 123") == ["C123"])
        #expect(within(.component, "capacitor 123") == ["C123"])
        #expect(within(.capacitor, "capacitor 123") == ["C123"])
        #expect(within(.net, "ground") == ["GND"])
        #expect(within(.net, "LED red") == ["LED Red"])
        #expect(within(.net, "reset") == ["RESET"], "\"res\" is a kind only as a whole word")
        #expect(Set(within(.capacitor, "")) == ["C123", "C124"], "no answer at all offers the kind's whole list")
    }

    /// A kind said in words, with nothing else to go on.
    @MainActor @Test func testAKindSaidInWordsIsUnderstood() {
        #expect(said("capacitor 123") == ["C123"])
        #expect(said("cap123") == ["C123"], "the kind and the number run together")
        #expect(said("test point 5") == ["TP5"])
        #expect(said("chip 3") == ["U3"])
        #expect(Set(said("capacitors")) == ["C123", "C124"], "just the kind offers all of it")
        #expect(Set(said("123")) == ["C123", "R123"], "a bare number is a component's number first")
        #expect(said("ground") == ["GND"])
        #expect(said("LED Red") == ["LED Red"])
        #expect(Set(said("3.3 volts")) == ["+3.3V_DIG", "+3.3V_PLL"])
        #expect(said("3.3 volts PLL") == ["+3.3V_PLL"])
    }

    /// Net names as people say them, against net names as designs write
    /// them. Both sides go through the same reduction, so each pair here only
    /// has to land on the same string.
    @MainActor @Test func testANetNameIsMatchedTheWayItIsSaid() {
        func same(_ said: String, _ written: String, _ note: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
            #expect(HorizontalSpokenMatcher.spoken(said) == HorizontalSpokenMatcher.spoken(written), Comment(rawValue: note), sourceLocation: sourceLocation)
        }
        same("3.3 volts", "3V3", "a rail said with its decimal is the rail written without")
        same("3.3V", "3V3")
        same("3 point 3 volts", "3V3", "dictation writes digits; the decimal may still come as a word")
        same("5 volts", "5.0V")
        same("plus 5 volts", "+5V")
        same("plus 5 volts", "P5V", "the P of a rail's name is its sign")
        same("minus 5 volts A", "N5VA")
        same("negative 17 volts", "N17V")
        same("P 2.5 V A", "P2.5VA")
        same("1.8 volts FPGA", "1V8_FPGA")
        same("1.8", "1V8", "even without the unit")
        same("ground", "GND")
        same("analog ground", "AGND")
        same("digital ground", "DGND")
        same("relay ground coil plus", "Relay Ground Coil +", "a sign said on its own is a word")
        same("relay ground coil minus", "Relay Ground Coil -")
        same("BBI minus", "BBI-")
        same("USB D plus", "USB_D+")
        same("minus fil", "-FIL", "a sign in front of a word is a word too")
        same("LED red", "LED-Red", "but a dash between words is nothing")
        same("DAC chip select", "DAC_CS")
        same("UC reset", "UC_RST")
        same("DAC reset", "DAC_RESET", "the written-out word and its abbreviation are one")
        same("relay ground enable", "Relay Ground Enable")
        same("serial transmit", "Serial TX")
        same("ADC input", "ADC Input")
        same("ADC MCLK 16 megahertz", "ADC MCLK 16 MHz")
        same("clock 1 megahertz", "Clock 1 MHz")
        #expect(HorizontalSpokenMatcher.spoken("3V3") != HorizontalSpokenMatcher.spoken("3V"), "different rails stay different")
        #expect(HorizontalSpokenMatcher.spoken("P5V") != HorizontalSpokenMatcher.spoken("N5V"))
        #expect(HorizontalSpokenMatcher.spoken("Relay Ground Coil +") != HorizontalSpokenMatcher.spoken("Relay Ground Coil -"))
    }

    /// The reference-designator conventions the kinds stand for, from a tally
    /// of the pools: disjoint, so a number is one kind's or another's.
    @MainActor @Test func testTheKindsCoverTheUsualPrefixesAndDoNotOverlap() {
        #expect(HorizontalObjectFamily.capacitor.covers(refdes: "C7"))
        #expect(!HorizontalObjectFamily.capacitor.covers(refdes: "CN7"), "CN is a connector")
        #expect(HorizontalObjectFamily.connector.covers(refdes: "CN7"))
        #expect(HorizontalObjectFamily.integratedCircuit.covers(refdes: "U12"))
        #expect(HorizontalObjectFamily.component.covers(refdes: "MP3"), "the wide kind takes any prefix")
        #expect(HorizontalObjectFamily.mechanical.covers(refdes: "MP3"))
        #expect(HorizontalObjectFamily.switch.covers(refdes: "S2"), "the horizon pool files switches under S")
        #expect(HorizontalObjectFamily.crystal.covers(refdes: "X1"), "…and oscillators under X")
        #expect(HorizontalObjectFamily.fiducial.covers(refdes: "A1"), "…and fiducials under A")
        #expect(HorizontalObjectFamily.resistor.covers(refdes: "RV2"), "a trimmer is a resistor here")
        #expect(!HorizontalObjectFamily.net.covers(refdes: "R1"))
        for family in HorizontalObjectFamily.allCases where family != .component && family != .net {
            for prefix in family.prefixes {
                let owners = HorizontalObjectFamily.allCases.filter { $0.prefixes.contains(prefix) }
                #expect(owners == [family], "prefix \(prefix) belongs to one kind")
            }
        }
        #expect(HorizontalSpokenMatcher.prefix(of: "TP12") == "TP")
        #expect(HorizontalSpokenMatcher.number(of: "TP12") == "12")
        #expect(HorizontalSpokenMatcher.number(of: "SHIELD") == "")
    }

    // MARK: - Sentences

    private var vocabulary: HorizontalVoiceVocabulary {
        HorizontalVoiceVocabulary(objects: parts, sheetNames: ["Interface", "Microcontroller", "Isolated Power"])
    }

    private func parse(_ sentence: String) -> HorizontalVoiceCommand {
        HorizontalVoiceCommandParser.parse(sentence, vocabulary: vocabulary)
    }

    private func object(_ name: String) -> HorizontalDesignObject {
        parts.first { $0.name == name }!
    }

    /// The verbs, each in the shapes speech produces for it.
    @MainActor @Test func testASentenceNamesAVerbAndAThing() {
        #expect(parse("Highlight C123.") == .highlight([object("C123")]))
        #expect(parse("highlight c 123") == .highlight([object("C123")]))
        #expect(parse("Highlight capacitor 123 in Horizontal") == .highlight([object("C123")]))
        #expect(parse("Show me the reset net") == .highlight([object("RESET")]), "the wide kind said after the name")
        #expect(parse("please highlight ground") == .highlight([object("GND")]))
        #expect(parse("light up test point 5") == .highlight([object("TP5")]))
        #expect(parse("Spotlight C123") == .highlight([object("C123")]), "the menu's name for it")
        #expect(parse("spotlighting ground") == .highlight([object("GND")]))
        #expect(parse("select R12") == .select([object("R12")]))
        #expect(parse("Zoom to U3") == .zoom([object("U3")], pane: nil))
        #expect(parse("go to C124 on the board") == .zoom([object("C124")], pane: .board))
        #expect(parse("find the LED red net in the schematic") == .zoom([object("LED Red")], pane: .schematic))
        #expect(parse("where is R12?") == .zoom([object("R12")], pane: nil))
        #expect(parse("clear the highlight") == .clearHighlight)
        #expect(parse("clear the spotlight") == .clearHighlight)
        #expect(parse("clear") == .clearHighlight)
        #expect(parse("unhighlight") == .clearHighlight)
        #expect(parse("clear the selection") == .clearSelection)
        #expect(parse("deselect") == .clearSelection)
        #expect(parse("undo") == .undo)
        #expect(parse("Undo that") == .undo)
        #expect(parse("redo") == .redo)
    }

    /// A kind alone highlights all of it; a number two kinds share is a
    /// question back; a name nobody has is said back with the kind.
    @MainActor @Test func testSeveralThingsAreHandledHonestly() {
        #expect(parse("highlight the capacitors") == .highlight([object("C123"), object("C124")]))
        #expect(parse("select all capacitors") == .select([object("C123"), object("C124")]))
        #expect(parse("highlight 123") == .ambiguous([object("C123"), object("R123")], said: "123"))
        #expect(parse("zoom to the capacitors") == .zoom([object("C123"), object("C124")], pane: nil), "several are framed together")
        #expect(parse("highlight capacitor 7") == .nothingNamed(said: "7", family: .capacitor))
        #expect(parse("highlight the ground net") == .highlight([object("GND")]), "a wide kind after the name scopes it")
        #expect(parse("highlight the nets") == .highlight(parts.filter { $0.kind == .net }), "a wide kind alone is all of it")
        #expect(parse("highlight the flux capacitor") == .nothingNamed(said: "flux capacitor", family: nil))
        #expect(parse("highlight") == .unrecognized, "no thing yet — the rest may still be coming")
        #expect(parse("what time is it") == .unrecognized)
        #expect(parse("") == .unrecognized)
    }

    /// A name buried in transcription noise is still found, as long as it is
    /// in there exactly: the longest run of words that names something wins,
    /// and a run that names several is still a question back.
    @MainActor @Test func testANameIsFoundInsideANoisySentence() {
        #expect(parse("zoom to xyz C 123") == .zoom([object("C123")], pane: nil))
        #expect(parse("highlight um R 12 okay") == .highlight([object("R12")]))
        #expect(parse("select the blah capacitor 124") == .select([object("C124")]))
        #expect(parse("zoom to the thing near test point 5 on the board") == .zoom([object("TP5")], pane: .board))
        #expect(parse("highlight xyz 123") == .ambiguous([object("C123"), object("R123")], said: "xyz 123"))
        #expect(parse("highlight xyz abc") == .nothingNamed(said: "xyz abc", family: nil), "noise alone is still nothing")
    }

    /// Transcription bends a verb — "highlights", "highlighting", "selected"
    /// — and drops a word of its own between the verb and the name. Both are
    /// read as what was meant.
    @MainActor @Test func testAVerbIsReadInAnyInflectionAndPastAFillerWord() {
        #expect(parse("highlights C123") == .highlight([object("C123")]))
        #expect(parse("Highlighting C123") == .highlight([object("C123")]))
        #expect(parse("highlighted C123") == .highlight([object("C123")]))
        #expect(parse("selects R12") == .select([object("R12")]))
        #expect(parse("selecting the capacitors") == .select([object("C123"), object("C124")]))
        #expect(parse("zooms to U3") == .zoom([object("U3")], pane: nil))
        #expect(parse("zooming in") == .zoomBy(2, pane: nil))
        #expect(parse("zoomed out") == .zoomBy(0.5, pane: nil))
        #expect(parse("shows the board") == .showPanes([.board]))
        #expect(parse("showing sheet 2") == .showSheet(.number(2)))
        #expect(parse("finds R12") == .zoom([object("R12")], pane: nil))
        #expect(parse("found R12") == .zoom([object("R12")], pane: nil))
        #expect(parse("goes to TP5") == .zoom([object("TP5")], pane: nil))
        #expect(parse("went to TP5") == .zoom([object("TP5")], pane: nil))
        #expect(parse("lights up test point 5") == .highlight([object("TP5")]))
        #expect(parse("lit up test point 5") == .highlight([object("TP5")]))
        #expect(parse("hides the 3D view") == .hidePanes([.threeD]))
        #expect(parse("clears the highlight") == .clearHighlight)

        #expect(parse("highlight what C123") == .highlight([object("C123")]))
        #expect(parse("highlight what? C123") == .highlight([object("C123")]))
        #expect(parse("highlights what C123") == .highlight([object("C123")]))
        #expect(parse("highlight um what C123") == .highlight([object("C123")]))
        #expect(parse("select uh R12") == .select([object("R12")]))
        #expect(parse("zoom to like U3") == .zoom([object("U3")], pane: nil))
        #expect(parse("highlight what connects C123 and R12") == .among(.highlight, [object("C123"), object("R12")]), "a question is still a question")
        #expect(parse("highlight what") == .unrecognized, "a verb and a filler: the name may still be coming")
        #expect(parse("highlights") == .unrecognized)
    }

    /// The conversation remembers. After a thing is named, a bare verb or a
    /// pronoun means it; a bare name means the last verb; and with nothing
    /// remembered, "zoom" fits the whole view and "it" is a question back.
    @MainActor @Test func testABareVerbOrAPronounMeansTheLastThingNamed() {
        var remembered = vocabulary
        remembered.previousSubject = [object("C123")]
        remembered.previousVerb = .highlight
        func parse(_ sentence: String) -> HorizontalVoiceCommand {
            HorizontalVoiceCommandParser.parse(sentence, vocabulary: remembered)
        }
        #expect(parse("zoom") == .zoom([object("C123")], pane: nil))
        #expect(parse("zoom to fit") == .zoom([object("C123")], pane: nil))
        #expect(parse("zoom to it") == .zoom([object("C123")], pane: nil))
        #expect(parse("zoom to it on the board") == .zoom([object("C123")], pane: .board))
        #expect(parse("zoom in on it") == .zoom([object("C123")], pane: nil))
        #expect(parse("fit") == .zoom([object("C123")], pane: nil))
        #expect(parse("highlight it") == .highlight([object("C123")]))
        #expect(parse("select that") == .select([object("C123")]))
        #expect(parse("select") == .select([object("C123")]), "a bare verb takes the last thing")
        #expect(parse("R12") == .highlight([object("R12")]), "a bare name takes the last verb")
        #expect(parse("capacitor 124") == .highlight([object("C124")]))
        #expect(parse("123") == .ambiguous([object("C123"), object("R123")], said: "123"))
        #expect(parse("zoom to everything") == .zoomBy(0, pane: nil), "the whole view, whatever was named")
        #expect(parse("zoom to the whole board") == .zoomBy(0, pane: .board))
        #expect(parse("zoom in") == .zoomBy(2, pane: nil), "a step is still a step")

        remembered.previousSubject = [object("C123"), object("C124")]
        #expect(parse("zoom") == .zoom([object("C123"), object("C124")], pane: nil), "several remembered are framed together")
        #expect(parse("highlight them") == .highlight([object("C123"), object("C124")]))
        #expect(parse("highlight the nets connecting them") == .among(.highlight, [object("C123"), object("C124")]))
        #expect(parse("highlight nets between them") == .among(.highlight, [object("C123"), object("C124")]))
        #expect(parse("select what connects them") == .among(.select, [object("C123"), object("C124")]))
        #expect(self.parse("highlight the nets between them") == .noSubject(.highlight), "nothing remembered")

        #expect(self.parse("zoom") == .zoomBy(0, pane: nil), "nothing remembered: fit the view")
        #expect(self.parse("zoom to fit") == .zoomBy(0, pane: nil))
        #expect(self.parse("zoom to it") == .noSubject(.zoom))
        #expect(self.parse("highlight it") == .noSubject(.highlight))
        #expect(self.parse("R12") == .unrecognized, "no verb yet: a name alone waits")
    }

    /// "The nets between C48 and C50" is what the two share; "C48 and C50"
    /// is both of them.
    @MainActor @Test func testTwoThingsCanBeNamedTogether() {
        #expect(parse("highlight the nets between C123 and R123") == .among(.highlight, [object("C123"), object("R123")]))
        #expect(parse("highlight the net between capacitor 123 and R 123") == .among(.highlight, [object("C123"), object("R123")]))
        #expect(parse("highlight what connects C123 and R12") == .among(.highlight, [object("C123"), object("R12")]))
        #expect(parse("select the connections from C123 to R12") == .among(.select, [object("C123"), object("R12")]))
        #expect(parse("zoom to the net between C123 and TP5") == .among(.zoom, [object("C123"), object("TP5")]))
        #expect(parse("highlight the nets between C123 and C9") == .nothingNamed(said: "c9", family: nil), "a side nobody has is said back")
        #expect(parse("highlight C123 and R12") == .highlight([object("C123"), object("R12")]))
        #expect(parse("select C123, R12 and TP5") == .select([object("C123"), object("R12"), object("TP5")]))
        #expect(parse("highlight the capacitors and R12") == .highlight([object("C123"), object("C124"), object("R12")]))
        #expect(parse("zoom to C123 and R12") == .zoom([object("C123"), object("R12")], pane: nil), "framed together")
        #expect(parse("zoom to C123, R12, and TP5") == .zoom([object("C123"), object("R12"), object("TP5")], pane: nil))
        #expect(parse("highlight the nets between C123, R123 and TP5") == .among(.highlight, [object("C123"), object("R123"), object("TP5")]))
        #expect(parse("highlight the nets among C123 and R12") == .among(.highlight, [object("C123"), object("R12")]))
    }

    /// Board layer views by name. "The bottom layer" is that side's layers;
    /// "the bottom", "the board bottom", "bottom view" is the side itself,
    /// seen from below — so it mirrors — and a mode alone takes the side that
    /// is up.
    @MainActor @Test func testLayerViewsAreAskedForByName() {
        #expect(parse("show the top layer") == .showLayers(.topPlacement))
        #expect(parse("show the bottom layer") == .showLayers(.bottomPlacement))
        #expect(parse("show the top silkscreen") == .showLayers(.topSilkscreen))
        #expect(parse("show top routing") == .showLayers(.topRouting))
        #expect(parse("show the bottom copper") == .showLayers(.bottomRouting))
        #expect(parse("show all layers") == .showLayers(.all))
        #expect(parse("show every layer") == .showLayers(.all))
        #expect(parse("copper only") == .showLayers(.copperOnly))
        #expect(parse("show the clean view") == .showLayers(.clean))
        #expect(parse("show the board") == .showPanes([.board]), "a pane is not a layer")

        #expect(parse("show the top") == .showLayers(.topView), "after a show verb the side alone is the side's view")
        #expect(parse("show the bottom") == .showLayers(.bottomView))
        #expect(parse("show the board bottom") == .showLayers(.bottomView))
        #expect(parse("show the bottom of the board") == .showLayers(.bottomView))
        #expect(parse("show top side") == .showLayers(.topView))
        #expect(parse("view from the bottom") == .showLayers(.bottomView))
        #expect(parse("flip the board") == .showLayers(.flipView))
        #expect(parse("show silkscreen") == .showLayers(.silkscreen), "the side that is up decides")
        #expect(parse("show the routing") == .showLayers(.routing))
        #expect(parse("show placement") == .showLayers(.placement))
        #expect(parse("highlight top") == .nothingNamed(said: "top", family: nil), "elsewhere a side is a name")
    }

    /// "Zoom in" and "zoom out" are the view, not a thing; a pane after "on"
    /// picks which, and a thing after "on" is zoom-to.
    @MainActor @Test func testZoomStepsAreTheViewNotAThing() {
        #expect(parse("zoom in") == .zoomBy(2, pane: nil))
        #expect(parse("zoom out") == .zoomBy(0.5, pane: nil))
        #expect(parse("zoom in a lot") == .zoomBy(4, pane: nil))
        #expect(parse("zoom way out") == .zoomBy(0.25, pane: nil))
        #expect(parse("zoom in a little") == .zoomBy(1.4, pane: nil))
        #expect(parse("zoom in on the board") == .zoomBy(2, pane: .board))
        #expect(parse("zoom out of the 3D view") == .zoomBy(0.5, pane: .threeD))
        #expect(parse("closer") == .zoomBy(2, pane: nil))
        #expect(parse("zoom in on C123") == .zoom([object("C123")], pane: nil))
    }

    /// The presets know their side, whether they mirror, and how a side-less
    /// one resolves against the side that is up.
    @MainActor @Test func testLayerPresetsResolveAgainstTheSideThatIsUp() {
        #expect(HorizontalBoardLayerPreset.silkscreen.resolved(for: .bottom) == .bottomSilkscreen)
        #expect(HorizontalBoardLayerPreset.routing.resolved(for: .top) == .topRouting)
        #expect(HorizontalBoardLayerPreset.placement.resolved(for: .bottom) == .bottomPlacement)
        #expect(HorizontalBoardLayerPreset.flipView.resolved(for: .top) == .bottomView)
        #expect(HorizontalBoardLayerPreset.flipView.resolved(for: .bottom) == .topView)
        #expect(HorizontalBoardLayerPreset.topPlacement.resolved(for: .bottom) == .topPlacement, "a sided preset keeps its side")
        #expect(HorizontalBoardLayerPreset.bottomView.mirrorsView == true)
        #expect(HorizontalBoardLayerPreset.topView.mirrorsView == false)
        #expect(HorizontalBoardLayerPreset.bottomPlacement.mirrorsView == nil, "a layer view leaves the mirror alone")
        #expect(HorizontalBoardLayerPreset.bottomSilkscreen.side == .bottom)
        #expect(HorizontalBoardLayerPreset.all.side == nil)

        var options = BoardDisplayOptions()
        #expect(options.visibleSide == nil, "everything showing belongs to no side")
        options.applyLayerPreset(.topPlacement)
        #expect(options.visibleSide == .top)
        options.applyLayerPreset(.bottomSilkscreen)
        #expect(options.visibleSide == .bottom)
        options.applyLayerPreset(.all)
        #expect(options.visibleSide == nil)
    }

    /// A viewport seen from below runs x the other way and frames the same
    /// point to the same place on screen either way round.
    @MainActor @Test func testAMirroredViewportRunsTheOtherWay() {
        let bounds = HorizontalRect(points: [HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: 100, y: 50)])
        let size = CGSize(width: 400, height: 200)
        let none = HorizontalCanvasInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
        let plain = HorizontalCanvasTransform(bounds: bounds, size: size, fitInsets: none)
        let mirrored = HorizontalCanvasTransform(bounds: bounds, size: size, fitInsets: none, mirrored: true)
        let left = HorizontalPoint(x: 10, y: 25)
        expectEqual(plain.point(left).x, 40, accuracy: 0.001)
        expectEqual(mirrored.point(left).x, 360, accuracy: 0.001, "the left edge of the board is on the right")
        expectEqual(mirrored.point(left).y, plain.point(left).y, accuracy: 0.001, "y is untouched")
        let back = mirrored.worldPoint(mirrored.point(left))
        expectEqual(back.x, left.x, accuracy: 0.001)
        expectEqual(back.y, left.y, accuracy: 0.001)

        let target = HorizontalRect(points: [HorizontalPoint(x: 70, y: 10), HorizontalPoint(x: 90, y: 20)])
        let framed = CanvasViewport.framing(target, in: mirrored)
        #expect(framed.mirrored, "framing keeps the side")
        let after = HorizontalCanvasTransform(bounds: bounds, size: size, fitInsets: none, zoom: framed.zoom, pan: framed.pan, mirrored: true)
        expectEqual(after.point(target.center).x, 200, accuracy: 0.01, "the target is centred")
        expectEqual(after.point(target.center).y, 100, accuracy: 0.01)
    }

    /// Panes: each, in combination, and hidden.
    @MainActor @Test func testPanesAreShownAndHidden() {
        #expect(parse("show the board") == .showPanes([.board]))
        #expect(parse("Show me the schematic.") == .showPanes([.schematic]))
        #expect(parse("show 3D") == .showPanes([.threeD]))
        #expect(parse("show the 3D board") == .showPanes([.threeD]))
        #expect(parse("show three d") == .showPanes([.threeD]))
        #expect(parse("open the schematic and the board") == .showPanes([.schematic, .board]))
        #expect(parse("show both") == .showPanes([.schematic, .board]))
        #expect(parse("show everything") == .showPanes([.schematic, .board, .threeD]))
        #expect(parse("switch to the parts list") == .showPanes([.parts]))
        #expect(parse("board") == .showPanes([.board]), "a pane on its own is a request to see it")
        #expect(parse("hide the 3D view") == .hidePanes([.threeD]))
        #expect(parse("close the board") == .hidePanes([.board]))
        #expect(parse("show me C123") == .highlight([object("C123")]), "a thing after \"show me\" is a highlight")
    }

    /// Sheets by number, by name, and relative to the one showing.
    @MainActor @Test func testSheetsAreAskedForInEveryWay() {
        #expect(parse("show sheet 3") == .showSheet(.number(3)))
        #expect(parse("go to sheet three") == .showSheet(.number(3)))
        #expect(parse("sheet 2") == .showSheet(.number(2)))
        #expect(parse("open the isolated power sheet") == .showSheet(.named("isolated power")))
        #expect(parse("show sheet microcontroller") == .showSheet(.named("microcontroller")))
        #expect(parse("next sheet") == .showSheet(.next))
        #expect(parse("go to the next page") == .showSheet(.next))
        #expect(parse("previous sheet") == .showSheet(.previous))
        #expect(parse("show the last sheet") == .showSheet(.last))
        #expect(parse("first sheet") == .showSheet(.first))
    }

    // MARK: - Running

    /// A registered document with a net and two sheets, wired the way the
    /// workspaces wire theirs for the verbs voice control uses.
    @MainActor
    private func liveDocument() throws -> (target: HorizontalCommandTarget.Target, selection: () -> HorizontalLiveSelection, shownSheets: () -> [String], layerPresets: () -> [HorizontalBoardLayerPreset], cleanup: () -> Void) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-voice-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newProject(blankBoard: true).write(to: url)
        let project = try HorizontalProject.load(from: url)
        let archive = try HorizontalProjectArchive.snapshot(from: url)
        let document = HorizontalLiveDocument(url: url, title: "Untitled", project: project, archive: archive)
        var current = project
        var currentArchive = archive
        var revision = 0
        var selection = HorizontalLiveSelection(panes: ["schematic"])
        var shownSheets: [String] = []
        var currentSheet: String? = nil
        document.currentProject = { current }
        document.archive = { currentArchive }
        document.revision = { String(revision) }
        document.selection = { selection }
        document.setHighlight = { nets, components in
            selection.highlightedNetIDs = nets
            selection.highlightedComponentIDs = components
        }
        document.setSelection = { nets, components in
            selection.netIDs = nets
            selection.componentIDs = components
        }
        document.setPanes = { panes in selection.panes = panes.map(\.rawValue).sorted() }
        document.showSheet = { _, sheetID in
            shownSheets.append(sheetID)
            currentSheet = sheetID
        }
        document.currentSheet = { currentSheet }
        var layerPresets: [HorizontalBoardLayerPreset] = []
        document.setLayerPreset = { layerPresets.append($0) }
        document.zoomBy = { pane, factor in layerPresets.append(factor > 1 ? .topView : .bottomView) }
        document.applyArchive = { edited, _ in
            currentArchive = edited
            current = try HorizontalDispatchSession.project(
                from: HorizontalDispatchSnapshot(archive: edited, baseURL: project.baseURL), url: project.url
            )
            revision += 1
        }
        let session = HorizontalDispatchSession.shared
        let handle = session.registerLive(document)
        let target = try #require(HorizontalCommandTarget.target(handle: handle))
        // A new project has nothing to name; give it a net through the channel.
        let expected = try session.perform { try $0.entry(handle: handle).revision }
        let added = HorizontalDispatch.call([
            "jsonrpc": "2.0", "id": 1, "method": "apply",
            "params": ["handle": handle, "expected_revision": expected, "operation_id": UUID().uuidString,
                       "ops": [["op": "ensure_net", "name": "VCC"]]] as JSONDictionary
        ] as JSONDictionary)
        #expect(added["error"] == nil, "\(added)")
        return (target, { selection }, { shownSheets }, { layerPresets }, {
            session.unregisterLive(handle: handle)
            try? FileManager.default.removeItem(at: root)
        })
    }

    /// Each command against the document, and what it reports.
    @MainActor
    @Test func testCommandsActOnTheLiveDocumentAndReportBack() throws {
        let live = try liveDocument()
        defer { live.cleanup() }
        let target = live.target
        let vcc = HorizontalDesignObject(kind: .net, name: "VCC")
        #expect(HorizontalCommandTarget.nameableObjects(in: target).map(\.name) == ["VCC"])

        #expect(HorizontalVoiceCommandRunner.run(.highlight([vcc]), in: target) == "Highlighted VCC.")
        #expect(live.selection().highlightedNetIDs.count == 1)
        #expect(HorizontalVoiceCommandRunner.run(.clearHighlight, in: target) == "Highlight cleared.")
        #expect(live.selection().highlightedNetIDs.isEmpty)
        #expect(HorizontalVoiceCommandRunner.run(.select([vcc]), in: target) == "Selected VCC.")
        #expect(live.selection().netIDs.count == 1)
        #expect(HorizontalVoiceCommandRunner.run(.clearSelection, in: target) == "Selection cleared.")
        #expect(HorizontalVoiceCommandRunner.run(.showPanes([.board, .threeD]), in: target) == "Showing the board and the 3d board.")
        #expect(live.selection().panes == ["board", "threeD"])
        #expect(HorizontalVoiceCommandRunner.run(.hidePanes([.threeD]), in: target) == "Hid the 3d board.")
        #expect(live.selection().panes == ["board"])
        #expect(HorizontalVoiceCommandRunner.run(.hidePanes([.board]), in: target)
                == "That would hide every pane. Say which one to show instead.")
        #expect(HorizontalVoiceCommandRunner.run(.hidePanes([.schematic]), in: target) == "The schematic is not showing.")

        // Nothing here is placed anywhere, so framing is refused with the
        // dispatch method's own message.
        #expect(HorizontalVoiceCommandRunner.run(.zoom([vcc], pane: nil), in: target).contains("VCC"))
        #expect(HorizontalVoiceCommandRunner.run(.showLayers(.topPlacement), in: target) == "Showing the top layer.")
        #expect(live.layerPresets() == [.topPlacement])
        #expect(HorizontalVoiceCommandRunner.run(.showLayers(.all), in: target) == "Showing all layers.")
        #expect(live.layerPresets() == [.topPlacement, .all])
        #expect(HorizontalVoiceCommandRunner.run(.showLayers(.silkscreen), in: target) == "Showing the silkscreen.")
        #expect(HorizontalVoiceCommandRunner.run(.showLayers(.flipView), in: target) == "Turned the board over.")
        #expect(HorizontalVoiceCommandRunner.run(.zoomBy(2, pane: nil), in: target) == "Zoomed in.")
        #expect(HorizontalVoiceCommandRunner.run(.zoomBy(0.5, pane: .board), in: target) == "Zoomed out.")
        #expect(live.layerPresets() == [.topPlacement, .all, .silkscreen, .flipView, .topView, .bottomView],
                "the zoom steps reached the document's hook (recorded as views here)")
        #expect(HorizontalVoiceCommandRunner.run(.nothingNamed(said: "7", family: .capacitor), in: target)
                == "There is no capacitor 7 in Untitled.")
        #expect(HorizontalVoiceCommandRunner.run(.nothingNamed(said: "flux", family: nil), in: target)
                == "Nothing in Untitled is called flux.")
        #expect(HorizontalVoiceCommandRunner.run(.ambiguous([vcc, vcc], said: "123"), in: target)
                == "123 could be VCC, VCC. Say the kind, or the whole name.")
        #expect(HorizontalVoiceCommandRunner.run(.undo, in: target) == "There is nothing to undo.",
                "a test document has no undo stack; the refusal is the channel's")
    }

    /// Sheets through the new dispatch verb: by number, by name, and relative
    /// to the one showing.
    @MainActor
    @Test func testSheetsAreShownThroughTheChannel() throws {
        let live = try liveDocument()
        defer { live.cleanup() }
        let target = live.target
        let sheets = HorizontalCommandTarget.sheets(in: target)
        #expect(sheets.count == 1, "a new project has one sheet")
        let first = sheets[0]

        #expect(HorizontalVoiceCommandRunner.run(.showSheet(.number(1)), in: target)
                == (first.name.isEmpty ? "Sheet 1." : "Sheet 1, \(first.name)."))
        #expect(live.shownSheets() == [first.id])
        #expect(HorizontalVoiceCommandRunner.run(.showSheet(.number(9)), in: target) == "There is no sheet 9 in Untitled.")
        #expect(HorizontalVoiceCommandRunner.run(.showSheet(.next), in: target) == "This is the last sheet.")
        #expect(HorizontalVoiceCommandRunner.run(.showSheet(.previous), in: target) == "This is the first sheet.")
        #expect(HorizontalVoiceCommandRunner.run(.showSheet(.last), in: target)
                == (first.name.isEmpty ? "Sheet 1." : "Sheet 1, \(first.name)."))
        if !first.name.isEmpty {
            #expect(HorizontalVoiceCommandRunner.run(.showSheet(.named(first.name)), in: target) == "Sheet 1, \(first.name).")
        }
        #expect(HorizontalVoiceCommandRunner.run(.showSheet(.named("nowhere")), in: target)
                == "There is no sheet called nowhere in Untitled.")

        // The verb itself, as an agent would call it.
        let direct = HorizontalDispatch.call([
            "jsonrpc": "2.0", "id": 2, "method": "show_sheet", "params": ["handle": target.handle, "sheet": 1] as JSONDictionary
        ] as JSONDictionary)
        #expect(((direct["result"] as? JSONDictionary)?["id"] as? String) == first.id)
        let none = HorizontalDispatch.call([
            "jsonrpc": "2.0", "id": 3, "method": "show_sheet", "params": ["handle": target.handle] as JSONDictionary
        ] as JSONDictionary)
        #expect(none["error"] != nil, "a sheet has to be named")
    }

    /// The controller: a settled utterance becomes a command and a message,
    /// and a fragment too short to be a command waits for the rest.
    @MainActor
    @Test func testTheControllerRunsWhatItHearsAndWaitsForFragments() throws {
        let live = try liveDocument()
        defer { live.cleanup() }
        let control = HorizontalVoiceControl()
        control.target = { live.target }

        control.run("highlight")
        #expect(control.message == nil, "a bare verb is kept for what follows")
        control.run("VCC")
        #expect(control.message == "“highlight VCC” — Highlighted VCC.")
        #expect(live.selection().highlightedNetIDs.count == 1)

        control.run("show the board")
        #expect(control.message == "“show the board” — Showing the board.")
        control.run("select it")
        #expect(control.message == "“select it” — Selected VCC.", "the last thing named is remembered across sentences")
        control.run("zoom")
        #expect(control.message?.contains("VCC") == true, "a bare verb means it too: \(control.message ?? "")")
        control.run("what is the weather like today")
        #expect(control.message == "“what is the weather like today” — Not a command I know. Try “highlight C12”, “zoom to ground”, “show the board” or “sheet 2”.")

        // A verb that settled with only a filler after it — "highlight what"
        // — and a bent verb are both halves of a command, and wait for the
        // name.
        control.run("highlight what")
        #expect(control.message == "“what is the weather like today” — Not a command I know. Try “highlight C12”, “zoom to ground”, “show the board” or “sheet 2”.", "nothing new said yet")
        control.run("VCC")
        #expect(control.message == "“highlight what VCC” — Highlighted VCC.")
        control.run("Highlight, um, what")
        control.run("VCC")
        #expect(control.message == "“Highlight, um, what VCC” — Highlighted VCC.")
        control.run("highlights")
        #expect(control.message == "“highlights” — Highlighted VCC.", "a bare verb, bent or not, still takes the last thing")

        // With nothing named yet, a bent bare verb is half a sentence too.
        let fresh = HorizontalVoiceControl()
        fresh.target = { live.target }
        fresh.run("highlights")
        #expect(fresh.message == nil)
        fresh.run("VCC")
        #expect(fresh.message == "“highlights VCC” — Highlighted VCC.")
        fresh.run("select what")
        fresh.run("show the board")
        #expect(fresh.message == "“show the board” — Showing the board.", "a whole command is not spoiled by the fragment before it")
    }

    /// The whole path from sound to command, spoken by `say`. Needs the
    /// on-device speech model, so it runs only when asked for.
    @Test(.enabled(if: TestEnvironment.string("HORIZONTAL_SPEECH_TESTS") == "1", "set HORIZONTAL_SPEECH_TESTS=1 to transcribe a synthesized sentence")) func testASpokenSentenceIsTranscribedAndRead() async throws {
        guard ProcessInfo.processInfo.environment["HORIZONTAL_SPEECH_TESTS"] == "1" else {
            try Test.cancel("set HORIZONTAL_SPEECH_TESTS=1 to transcribe a synthesized sentence")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("horizontal-voice-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", file.path, "highlight capacitor 123"]
        try say.run()
        say.waitUntilExit()
        let heard = try await HorizontalSpeechListener.transcribe(fileAt: file, contextualStrings: parts.map(\.name), installingModel: true)
        #expect(!heard.isEmpty)
        #expect(parse(heard) == .highlight([object("C123")]), "heard: \(heard)")
    }
}
