import Foundation
import Testing
@testable import HorizontalNative

/// Guards the byte-faithful on-disk round-trip for board planes (Phase 6 plane
/// editor). Horizon serializes a plane as `{ net, polygon, priority, from_rules,
/// settings{...} }` (board/plane.cpp `Plane::serialize` + `PlaneSettings::serialize`
/// + `ThermalSettings::serialize` inlined). These tests pin the exact key set,
/// value types, enum spellings, and that the applicator's output parses back into
/// an identical `HorizontalPlaneSettings` (loader↔applicator parity).
@Suite struct HorizontalPlanePersistenceTests {

    private func settings(from json: JSONDictionary) -> HorizontalPlaneSettings {
        HorizontalPlaneSettings(json: json)
    }

    // MARK: - PlaneSettings schema

    @Test func testPlaneSettingsJSONEmitsExactHorizonSchema() {
        let json = HorizontalProjectJSONApplicator.planeSettingsJSON(.default, existing: nil)
        // Every key Horizon's PlaneSettings::serialize + ThermalSettings::serialize writes.
        let requiredKeys: Set<String> = [
            "min_width", "keep_orphans", "style",
            "connect_style", "thermal_gap_width", "thermal_spoke_width", "n_spokes", "angle",
            "text_style", "fill_style",
            "hatch_border_width", "hatch_line_spacing", "hatch_line_width",
        ]
        #expect(Set(json.keys) == requiredKeys, "settings keys must match Horizon exactly")

        // Spot-check value types/spellings against the C++ struct defaults.
        #expect((json["min_width"] as? Int) == 200_000)
        #expect((json["keep_orphans"] as? Bool) == false)
        #expect((json["style"] as? String) == "round")
        #expect((json["connect_style"] as? String) == "solid")
        #expect((json["thermal_gap_width"] as? Int) == 200_000) // struct default (0.2mm)
        #expect((json["thermal_spoke_width"] as? Int) == 200_000)
        #expect((json["n_spokes"] as? Int) == 4)
        #expect((json["angle"] as? Int) == 0)
        #expect((json["text_style"] as? String) == "expand")
        #expect((json["fill_style"] as? String) == "solid")
    }

    @Test func testPlaneSettingsEnumSpellingsRoundTrip() {
        // Build settings with every non-default enum, serialize, and confirm the
        // exact Horizon strings, then parse back to the same enum values.
        let source: JSONDictionary = [
            "min_width": 150_000,
            "keep_orphans": true,
            "style": "miter",
            "connect_style": "from_plane",
            "thermal_gap_width": 120_000,
            "thermal_spoke_width": 250_000,
            "n_spokes": 8,
            "angle": 45,
            "text_style": "bbox",
            "fill_style": "hatch",
            "hatch_border_width": 600_000,
            "hatch_line_spacing": 700_000,
            "hatch_line_width": 300_000,
        ]
        let parsed = settings(from: source)
        let json = HorizontalProjectJSONApplicator.planeSettingsJSON(parsed, existing: nil)

        #expect((json["style"] as? String) == "miter")
        #expect((json["connect_style"] as? String) == "from_plane")
        #expect((json["text_style"] as? String) == "bbox")
        #expect((json["fill_style"] as? String) == "hatch")
        #expect((json["n_spokes"] as? Int) == 8)
        #expect((json["angle"] as? Int) == 45)
        #expect((json["keep_orphans"] as? Bool) == true)

        // Loader↔applicator parity: re-parsing the emitted JSON yields the same struct.
        #expect(settings(from: json) == parsed)
    }

    @Test func testPlaneSettingsJSONPreservesUnknownKeys() {
        let existing: JSONDictionary = ["future_horizon_key": 7, "style": "square"]
        let json = HorizontalProjectJSONApplicator.planeSettingsJSON(.default, existing: existing)
        #expect((json["future_horizon_key"] as? Int) == 7, "unknown keys must survive a save")
        #expect((json["style"] as? String) == "round", "modeled keys are overwritten from the struct")
    }

    // MARK: - Plane entry schema

    private func plane(net: String?, polygon: String, priority: Int = 0, fromRules: Bool = true) -> HorizontalPlane {
        HorizontalPlane(
            id: "plane-1",
            netID: net,
            polygonID: polygon,
            layer: 0,
            priority: priority,
            fillStyle: "solid",
            minWidth: 0,
            keepOrphans: false,
            fragments: [],
            fallbackPolygon: nil,
            fromRules: fromRules
        )
    }

    @Test func testNewPlaneEntryHasFullHorizonSchema() {
        let entry = HorizontalProjectJSONApplicator.planeJSONEntry(
            plane(net: "gnd-uuid", polygon: "poly-uuid", priority: 3, fromRules: false),
            existing: nil
        )
        #expect((entry["net"] as? String) == "gnd-uuid")
        #expect((entry["polygon"] as? String) == "poly-uuid")
        #expect((entry["priority"] as? Int) == 3)
        #expect((entry["from_rules"] as? Bool) == false)
        #expect((entry["settings"] as? JSONDictionary) != nil)
        #expect(entry["fragments"] == nil, "fragments belong in the plane cache, never board.json")
    }

    @Test func testExistingPlaneEntryKeepsNetCasingWhenUnchanged() {
        // netID is normalized (lowercased) at load; an unchanged net must keep its
        // original on-disk casing rather than being rewritten lowercase.
        let existing: JSONDictionary = ["net": "ABCD-EF", "polygon": "poly", "extra": true]
        let entry = HorizontalProjectJSONApplicator.planeJSONEntry(
            plane(net: "abcd-ef", polygon: "poly"),
            existing: existing
        )
        #expect((entry["net"] as? String) == "ABCD-EF", "unchanged net preserves original casing")
        #expect((entry["extra"] as? Bool) == true, "unknown top-level keys survive")
    }

    @Test func testChangedNetIsRewritten() {
        let existing: JSONDictionary = ["net": "old-net", "polygon": "poly"]
        let entry = HorizontalProjectJSONApplicator.planeJSONEntry(
            plane(net: "new-net", polygon: "poly"),
            existing: existing
        )
        #expect((entry["net"] as? String) == "new-net")
    }
}
