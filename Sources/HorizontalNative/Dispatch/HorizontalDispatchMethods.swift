import Foundation
import HorizontalProjectIO

struct HorizontalDispatchMethod: Sendable {
    typealias Handler = @Sendable (HorizontalDispatchSession, JSONDictionary) throws -> Any

    var name: String
    var summary: String
    var params: [String: String]
    var handler: Handler
}

/// The method table. Every method takes a JSON object of parameters and
/// returns a JSON value; the ones that act on a project take `handle` from
/// `open_project`.
enum HorizontalDispatchMethods {
    static func handler(named name: String) -> HorizontalDispatchMethod.Handler? {
        byName[name]?.handler
    }

    private static let byName: [String: HorizontalDispatchMethod] = Dictionary(
        uniqueKeysWithValues: all.map { ($0.name, $0) }
    )

    static let all: [HorizontalDispatchMethod] = [
        .init(name: "version", summary: "Dispatch API version and host.", params: [:], handler: { _, _ in version() }),
        .init(name: "methods", summary: "List every method with its parameters.", params: [:], handler: { _, _ in
            HorizontalDispatchMethods.all.map { ["name": $0.name, "summary": $0.summary, "params": $0.params] }
        }),
        .init(
            name: "open_project",
            summary: "Open a .hprj or .horizontal project and return a handle plus a summary. Opening the same path again returns the existing handle.",
            params: ["path": "Project file (.hprj) or package (.horizontal) path."],
            handler: openProject
        ),
        .init(
            name: "new_project",
            summary: "Create a project from the new-document template as a .horizontal package and open it.",
            params: ["path": "Where to write the package; must end in .horizontal.", "name": "Project name (optional).",
                     "blank_board": "Start the board with no outline, planes or nets, for a design that brings its own (optional, default false)."],
            handler: newProject
        ),
        .init(
            name: "save",
            summary: "Write an open document to its file, the way the Save command does. An edit through the live channel is one undoable step in the app and nothing more until this runs. A disk context is already written, and says so.",
            params: ["handle": "Project handle."],
            handler: save
        ),
        .init(
            name: "undo",
            summary: "Take back the last step on an open document's undo stack — the same stack the app's Edit menu drives, so an edit made here and one made by hand undo alike. Live documents only: a disk edit is a committed transaction, not a step.",
            params: ["handle": "Project handle.", "redo": "Put back what was undone instead (default false)."],
            handler: undo
        ),
        .init(name: "close_project", summary: "Close an open project.", params: ["handle": "Project handle."], handler: closeProject),
        .init(name: "reload_project", summary: "Re-read an open project from disk.", params: ["handle": "Project handle."], handler: reloadProject),
        .init(name: "list_projects", summary: "The projects currently open in this session.", params: [:], handler: { session, _ in
            session.openEntries.map { projectSummary($0) }
        }),
        .init(name: "project_info", summary: "Summary of an open project: blocks, sheets, counts, diagnostics.", params: ["handle": "Project handle."], handler: { session, params in
            projectSummary(try session.entry(for: params))
        }),
        .init(name: "project_files", summary: "The files that make up the project on disk.", params: ["handle": "Project handle."], handler: projectFiles),
        .init(name: "list_sheets", summary: "Schematic sheets in page order, each with the frame its title block is drawn with (uuid and name, null for none). set_sheet_frame changes it.", params: ["handle": "Project handle."], handler: { session, params in
            try session.entry(for: params).index.sheets.map(sheetJSON)
        }),
        .init(
            name: "list_components",
            summary: "Every component with part, value, and placement summary.",
            params: ["handle": "Project handle.", "sheet": "Optional sheet index.", "sheet_id": "Sheet UUID.", "name": "Sheet name.", "block_id": "Block UUID to disambiguate a sheet."],
            handler: listComponents
        ),
        .init(
            name: "get_component",
            summary: "One component in full: pins with their nets, symbol placements (each with its custom_value and drawn_value, what its $VALUE text draws), board placement.",
            params: ["handle": "Project handle.", "refdes": "Reference designator, e.g. U1.", "id": "Component uuid (alternative to refdes).",
                     "include_pads": "Also list its pads on the board as list_pads gives them: where each is, its size, mask opening, holes and the vias in it (default false)."],
            handler: getComponent
        ),
        .init(name: "list_nets", summary: "Every net with class, flags, pin count, routed length, and its diff pair partner if it has one.", params: ["handle": "Project handle."], handler: { session, params in
            let entry = try session.entry(for: params)
            return entry.index.sortedNets.map { netJSON($0, entry: entry, full: false) }
        }),
        .init(
            name: "get_net",
            summary: "One net in full: its pins, board routing counts and routed length, and its diff pair partner if it has one.",
            params: ["handle": "Project handle.", "name": "Net name.", "id": "Net uuid (alternative to name)."],
            handler: getNet
        ),
        .init(
            name: "netlist",
            summary: "The whole netlist: every net with its pins, plus unconnected pins.",
            params: ["handle": "Project handle.", "include_unconnected": "Include pins with no net (default false).",
                     "compact": "Each pin as REFDES.PIN — with the gate's suffix where a part repeats a pin name, U3A.IN+ — and each net with only its id, name, pins and what isn't the default: on Board A, 22 KB where the full one is 348 KB (default false)."],
            handler: netlist
        ),
        .init(
            name: "bom",
            summary: "Bill of materials grouped by part, the way the BOM exporter groups it. Parts flagged exclude_bom, on themselves or on the part they derive from, are left out as Horizon leaves them out, and so are components with no part; excluded and without_part name those components.",
            params: ["handle": "Project handle.", "include_no_populate": "Include do-not-populate parts (default true)."],
            handler: bom
        ),
        .init(
            name: "list_parts",
            summary: "Parts the project can use. By default only the project pool — the self-contained cache beside the project; scope \"pools\" or \"all\" also lists the base pools it draws from, which have to be imported before use. Parts flagged base_part, there to derive others from, are left out as Horizon's part browser leaves them out; search_pool finds them.",
            params: ["handle": "Project handle.", "scope": "project (default), pools, or all."],
            handler: listParts
        ),
        .init(
            name: "search_pool",
            summary: "Search every pool the project draws from — its own pool, the pools that pool includes, and the discovered base pools — for parts, entities, symbols, packages, padstacks, units, frames and decals. A part row gives its package and package_id, a derived part's taken from its base. Each row names what it uses: a symbol its unit_id and unit, an entity its unit_ids, a derived part its base_id, a package its padstack_ids, a part its entity_id and package_id; uses and used_by follow those links either way. Items outside the project pool need import_pool_part before a component can use them.",
            params: ["handle": "Project handle.", "query": "Case-insensitive substring of name, description, manufacturer, tags, uuid or a part's value (optional). Spacing and µ/u are ignored, and a quantity such as 2.2uF, 2u2 or 10k also matches parts whose value, description or parametric data state the same amount.",
                     "kind": "One of \(HorizontalPoolItemCategory.allCases.map(\.rawValue).joined(separator: ", ")) (optional).",
                     "package": "Only parts in this package, by its name in any case (C0402) or its uuid (optional). get_component gives a component's package.",
                     "uses": "Only the items that name this one, by uuid or 8+ leading digits (optional): a unit's symbols and entities, an entity's parts, a part's derived parts, a package's parts, a padstack's packages. With kind symbol and a unit, the symbols that draw it; kind entity and a symbol's unit_id, the entities it can draw.",
                     "used_by": "Only the items this one names, by uuid or 8+ leading digits (optional): a symbol's unit, an entity's units, a part's base part, entity and package, a package's padstacks. missing_links names any no searched pool holds.",
                     "pool_path": "Directory of one pool to search (optional). A pool the project already draws from narrows the search; any other pool directory is searched as well, which is how a worker process reaches a pool registered only in the app.",
                     "limit": "Maximum items to return; default 50, maximum 500."],
            handler: HorizontalDispatchPool.search
        ),
        .init(
            name: "get_pool_item",
            summary: "One pool item's own JSON — the bytes pool_write takes back. A project-pool item is read through the project, so an unsaved change to it is what comes back.",
            params: ["handle": "Project handle.", "uuid": "The item's uuid, from search_pool.",
                     "kind": "Item kind, when one uuid is used by more than one (optional).",
                     "pool_path": "Directory of the pool to read from (optional)."],
            handler: HorizontalDispatchPool.getItem
        ),
        .init(
            name: "import_pool_part",
            summary: "Copy a part and everything it needs — entity, units, symbols, package, padstacks and 3D models — from a base pool into the project pool cache, the way placing it from the library does, so ensure_component can name it. One transaction; a live document takes it as one undoable step.",
            params: ["handle": "Project handle.", "part": "Pool part uuid, or MPN when it is unambiguous.",
                     "pool_path": "Directory of the pool to take it from (optional; needed when the pool is not discovered).",
                     "expected_revision": "The revision this edit was planned against.", "operation_id": "Caller-chosen id for this mutation.",
                     "dry_run": "Report the files it would add without writing (default false)."],
            handler: HorizontalDispatchPool.importPart
        ),
        .init(
            name: "list_part_updates",
            summary: "Compare project parts and their dependencies with their recorded source libraries. Reports changes (each with its file's size before and after), local edits, unavailable sources, included pools that couldn't be found, affected references, and a review digest without changing the project.",
            params: ["handle": "Project handle.", "pool_path": "Source pool directory when it is not registered (optional).",
                     "include_contents": "Give each change's whole file text before and after (default false)."],
            handler: HorizontalDispatchPool.listUpdates
        ),
        .init(
            name: "update_project_parts",
            summary: "Explicitly update selected project parts and shared dependencies. Blocks pin/pad remapping changes. Uses the same planner as Parts review; one transaction and one live undo step.",
            params: ["handle": "Project handle.", "parts": "Array of project part UUIDs from list_part_updates.",
                     "pool_path": "Source pool directory (optional).", "review_digest": "Digest returned by list_part_updates (recommended).",
                     "allow_project_changes": "Explicitly authorize replacing local edits and unverified legacy copies (default false).",
                     "expected_revision": "The project revision this edit was planned against.",
                     "operation_id": "Caller-chosen mutation ID.", "plan_digest": "Digest returned by a dry run (optional).",
                     "dry_run": "Preview without changing files (default false)."],
            handler: HorizontalDispatchPool.updateParts
        ),
        .init(
            name: "clean_up_project_pool",
            summary: "Remove items in the project pool's cache that nothing in the design reaches, as Horizon's Clean up Pool Cache does: parts no component uses with their entities, units, symbols, packages and 3D models, and frames, decals and padstacks nothing names. A dry run lists them, and after them the project's own unused items (project_local: true), which no library holds: those go only when remove names them. One transaction and one live undo step.",
            params: ["handle": "Project handle.",
                     "remove": "Ids of the unused items to remove, from a dry run's items (optional; default every cached copy and none of the project's own).",
                     "review_digest": "Digest a dry run returned (recommended).",
                     "expected_revision": "The project revision this edit was planned against.",
                     "operation_id": "Caller-chosen mutation ID.", "plan_digest": "Digest returned by a dry run (optional).",
                     "dry_run": "List what would be removed without changing files (default false)."],
            handler: HorizontalDispatchPool.cleanUp
        ),
        .init(
            name: "list_symbols",
            summary: "Symbol instances on the schematic sheets: which component and gate each draws, where, and the instance id place_symbol and draw_net_line refer to.",
            params: ["handle": "Project handle.", "sheet": "Optional sheet index.", "sheet_id": "Sheet UUID.", "name": "Sheet name.", "block_id": "Block UUID to disambiguate a sheet."],
            handler: listSymbols
        ),
        .init(
            name: "list_junctions",
            summary: "Schematic junctions with stable ids, positions, nets, and sheet identities for wire endpoints.",
            params: ["handle": "Project handle.", "net": "Optional net name or id.", "sheet": "Sheet index.",
                     "sheet_id": "Sheet UUID.", "name": "Sheet name.", "block_id": "Block UUID."],
            handler: listJunctions
        ),
        .init(
            name: "list_net_lines",
            summary: "The wires drawn on the schematic sheets, with the ids and endpoints they connect. An endpoint is a symbol pin, a junction, a bus ripper or a block port; the pin ones name the component and gate.",
            params: ["handle": "Project handle.", "net": "Only wires on this net, by name or id (optional).",
                     "sheet": "Optional sheet index.", "sheet_id": "Sheet UUID.", "name": "Sheet name.", "block_id": "Block UUID to disambiguate a sheet."],
            handler: listNetLines
        ),
        .init(
            name: "find_dangling",
            summary: "Drawing that connects nothing, sheet by sheet: wiring islands that reach no pin, port or bus ripper (whatever net their labels or power symbols name), dead-end runs of wire traced back to where they branch, and wires whose ends name nothing. Each stub lists every wire and junction prune_sheet with stubs would remove, and what it hangs from; prune_sheet with unanchored and stubs removes what this finds.",
            params: ["handle": "Project handle.", "sheet": "Optional sheet index.", "sheet_id": "Sheet UUID.", "name": "Sheet name.", "block_id": "Block UUID to disambiguate a sheet."],
            handler: findDangling
        ),
        .init(
            name: "find_overlaps",
            summary: "Places a sheet looks connected and is not: a wire passing over a pin it does not end on, a junction sitting on a pin with no wire to it, junctions on one spot that no wire joins, and a wire ending part way along another with no junction there.",
            params: ["handle": "Project handle.", "sheet": "Optional sheet index.", "sheet_id": "Sheet UUID.", "name": "Sheet name.", "block_id": "Block UUID to disambiguate a sheet."],
            handler: findOverlaps
        ),
        .init(
            name: "list_block_instances",
            summary: "The blocks this block uses: each instance, the block it stands for, its reference designator, which ports are wired, and where its symbol is drawn.",
            params: ["handle": "Project handle.", "block": "The block whose instances to list, by uuid or name (optional; default the top block)."],
            handler: listBlockInstances
        ),
        .init(
            name: "list_net_labels",
            summary: "Net labels on the schematic sheets: which net each names, where it sits, and the id remove_net_label takes.",
            params: ["handle": "Project handle.", "net": "Only labels for this net, by name or id (optional).",
                     "sheet": "Optional sheet index.", "sheet_id": "Sheet UUID.", "name": "Sheet name.", "block_id": "Block UUID to disambiguate a sheet."],
            handler: { session, params in try listSheetMarks(session, params, key: "net_labels", netKey: "last_net") }
        ),
        .init(
            name: "list_power_symbols",
            summary: "Power symbols on the schematic sheets, with the net each marks and the id remove_power_symbol takes. The symbol's shape comes from the net's power_symbol_style.",
            params: ["handle": "Project handle.", "net": "Only symbols for this net, by name or id (optional).",
                     "sheet": "Optional sheet index.", "sheet_id": "Sheet UUID.", "name": "Sheet name.", "block_id": "Block UUID to disambiguate a sheet."],
            handler: { session, params in try listSheetMarks(session, params, key: "power_symbols", netKey: "net") }
        ),
        .init(
            name: "list_planes",
            summary: "Copper pours on the board: the net each carries, its layer, priority, and whether it has been filled. A plane defined but never poured shows its outline and no copper. net_missing marks a plane on a net the block doesn't have: Horizon leaves it out when it opens the board, the loader does too, and remove_plane takes it out of the file.",
            params: ["handle": "Project handle.", "net": "Only planes on this net, by name or id (optional)."],
            handler: listPlanes
        ),
        .init(
            name: "list_polygons",
            summary: "Board polygons, with the layer each is on and the id the polygon ops take. Layer 100 is the board outline. A polygon a plane pours into names that plane.",
            params: ["handle": "Project handle.", "layer": "Only polygons on this layer (optional)."],
            handler: listPolygons
        ),
        .init(
            name: "autoroute",
            summary: "Try to route a net's airwires automatically, on one layer. Each airwire is searched for a clear 45° path around everything already on the layer; nothing is moved and no via is placed, so on a dense board some airwires have no such path. What it does complete is checked clear before it is written; what it cannot is reported, with what blocked it, and left as an airwire for place_track.",
            params: ["handle": "Project handle.", "net": "Net name or id to route.",
                     "layer": "Copper layer number (optional; default 0, the top).",
                     "width_mm": "Track width (optional; the first track_width rule by order that takes the net, on the layer, else required).",
                     "max_routes": "Stop after this many airwires; default 20, maximum 200.",
                     "expected_revision": "The revision this was planned against.",
                     "operation_id": "Caller-chosen id for this mutation.", "dry_run": "Report without writing (default false).", "check": "With dry_run, run the board checks on the board this would leave: \"delta\" or \"full\", as apply's.", "pour": "With check, pour the planes again first (default false).", "check_ignore": "With check, kinds of finding to leave out of introduced, as apply's.",
                     "sync": "Route the same in the block instances laid out like the one routed (default true)."],
            handler: autoroute
        ),
        .init(
            name: "list_board_texts",
            summary: "Free text on the board layers, with the ids remove_board_text takes and place_board_text takes to move or change one. Each says where it draws: box_mm, the box its strokes fill, and runs, the way it runs from its position (a mirrored text on the bottom runs left). The reference designators Horizon smashed out of packages are left out unless smashed is passed or a text or component search asks for them: on a populated board they are most of its texts, and each belongs to its package. A text that draws something other than what it stores (\"$RD\", \"$project_title\") says what in drawn.",
            params: ["handle": "Project handle.", "layer": "Only texts on this layer (optional).",
                     "smashed": "Also list texts smashed out of packages, marked from_smash with the package that carries them and the refdes of its part (default: only when searching with text or component; false keeps them out of a text search).",
                     "component": "Only the texts smashed out of this component's package, by refdes or id (optional; implies smashed).",
                     "text": "Only texts containing this, as stored or as drawn, ignoring case, smashed ones included unless smashed is false (optional).",
                     "package_texts": "Also list the texts packages draw themselves, which no board text stands for until the package is smashed: marked smashed false, with the package and refdes, an id of package/text/id that no op takes, and where they draw (default: when smashed ones are listed)."],
            handler: listBoardTexts
        ),
        .init(
            name: "export_settings",
            summary: "The export settings Horizon EDA keeps in the project, by kind: gerber, odb, pick_and_place, board_step, board_pdf, bom and schematic_pdf, each as the file stores it, or null where it has none. Horizontal's own export names its files after the project file and does not read these; set_export_settings changes them.",
            params: ["handle": "Project handle.", "kind": "Only this kind (optional)."],
            handler: exportSettings
        ),
        .init(
            name: "list_dimensions",
            summary: "Dimensions on the board: the two points each measures between, its mode, and the distance it reports.",
            params: ["handle": "Project handle."],
            handler: listDimensions
        ),
        .init(
            name: "list_buses",
            summary: "Buses in this block, their members and the net each member carries, plus where each bus is labelled and ripped on the sheets.",
            params: ["handle": "Project handle."],
            handler: listBuses
        ),
        .init(
            name: "list_net_ties",
            summary: "Net ties in this block: which two nets each joins on the board while keeping them apart in the schematic, and where each is drawn.",
            params: ["handle": "Project handle."],
            handler: listNetTies
        ),
        .init(
            name: "list_holes",
            summary: "Holes through the board: where each is, how big, whether it is plated onto a net, and the padstack giving it its shape.",
            params: ["handle": "Project handle."],
            handler: listHoles
        ),
        .init(
            name: "list_keepouts",
            summary: "Areas copper may not enter, with the polygon bounding each and whether it applies to one layer or all of them.",
            params: ["handle": "Project handle."],
            handler: listKeepouts
        ),
        .init(
            name: "pour_planes",
            summary: "Fill every plane on the board, the way Update All Planes does. Planes are defined by place_plane and stay empty until this runs; it recomputes them all from the board as it now stands.",
            params: ["handle": "Project handle.", "expected_revision": "The revision this was planned against.",
                     "operation_id": "Caller-chosen id for this mutation.", "dry_run": "Report without writing (default false)."],
            handler: pourPlanes
        ),
        .init(
            name: "list_tracks",
            summary: "Copper tracks on the board, with the net, layer, width, whether it is locked and what each end lands on. Boards carry thousands, so filter by net, layer or component; the result says whether it was truncated.",
            params: ["handle": "Project handle.", "net": "Only tracks on this net, by name or id (optional).",
                     "layer": "Only tracks on this layer number (optional).", "limit": "Maximum tracks to return; default 200, maximum 5000.",
                     "component": "Only tracks with an end on this component's pads, by refdes or id (optional).",
                     "pads": "With component, only these of its pads, by name or uuid (optional).",
                     "connected": "With component, every track joined to its pads through junctions and vias, out to the next pad, rather than only those ending on them (default false).",
                     "region": "Only tracks whose copper reaches into {min_x_mm, min_y_mm, max_x_mm, max_y_mm} (optional)."],
            handler: listTracks
        ),
        .init(
            name: "list_vias",
            summary: "Vias on the board, with the net, position, the layers each spans, whether it is locked and the padstack or via definition it takes its shape from. One taking its shape from the via rules with no parameters to show for it is marked unresolved.",
            params: ["handle": "Project handle.", "net": "Only vias on this net, by name or id (optional).",
                     "limit": "Maximum vias to return; default 200, maximum 5000.",
                     "component": "Only vias under this component's package — inside its courtyard, else its pads' bounds — by refdes or id (optional).",
                     "region": "Only vias whose copper reaches into {min_x_mm, min_y_mm, max_x_mm, max_y_mm} (optional)."],
            handler: listVias
        ),
        .init(
            name: "list_pads",
            summary: "Pads of the packages on the board, as the board draws them: where each is (at_mm), the box its copper fills, its padstack's size and turn, the copper layers it is on, its net, its solder mask opening (which is what the silkscreen rule measures to), its holes and the vias standing in it. Filter by component, net, layer or region; the result says whether it was truncated.",
            params: ["handle": "Project handle.", "component": "Only this component's pads, by refdes or id (optional).",
                     "pads": "With component, only these pads, by name or uuid (optional).",
                     "net": "Only pads on this net, by name or id (optional).",
                     "layer": "Only pads with copper on this layer number (optional).",
                     "region": "Only pads whose copper reaches into {min_x_mm, min_y_mm, max_x_mm, max_y_mm} (optional).",
                     "outline": "Also give each copper shape and mask opening as a polygon, outline_mm, arcs as the checks tessellate them (default false).",
                     "limit": "Maximum pads to return; default 200, maximum 5000."],
            handler: HorizontalDispatchBoardGeometry.listPads
        ),
        .init(
            name: "items_near",
            summary: "What is on the board near a point, or in a box: tracks, net ties, vias, pads, planes' fills, unplated holes, keepouts and the board's edge, each with its id, net, the copper layers it is on and, for a point, how far its copper is from it and where it comes nearest. The shapes are the ones check measures.",
            params: ["handle": "Project handle.", "at": "{x_mm, y_mm}: the point to look round. This or region.",
                     "radius_mm": "With at, how far to look (optional; default 1).",
                     "region": "{min_x_mm, min_y_mm, max_x_mm, max_y_mm}: everything reaching into this box, instead of at.",
                     "layers": "Only what is on these layer numbers (optional; default every copper layer).",
                     "silkscreen": "Also list silkscreen lines, arcs and texts (default false).",
                     "limit": "Maximum items to return, nearest first; default 200, maximum 5000."],
            handler: HorizontalDispatchBoardGeometry.itemsNear
        ),
        .init(
            name: "probe_clearance",
            summary: "Would this via, track or part fit here? Tests candidate shapes against the board as it is, without building ops or changing anything: each comes back ok or not, with the tightest gap on each layer and the item that sets it, and every gap the rules would refuse. A through via is tested on every layer it reaches, pads on the far side included. One call carries many candidates.",
            params: ["handle": "Project handle.",
                     "candidates": "Array of {\"via\": {x_mm, y_mm, net, definition | diameter_mm, hole_mm}}, {\"track\": {layer, net, width_mm, points_mm: [[x, y], …]}} or {\"component\": {refdes, x_mm, y_mm, angle_deg, bottom}}: the part's pads and holes where they would be, the tracks bound to them stretched, and its silkscreen against the mask openings.",
                     "margin_mm": "Added to what the rules ask (optional; default 0).",
                     "ignore": "Ids of tracks, vias or pads to treat as gone, for a rip-up question (optional).",
                     "planes": "Also measure against the planes' fills as last poured (default false: a pour gives way to new copper)."],
            handler: HorizontalDispatchProbe.probeClearance
        ),
        .init(
            name: "find_via_sites",
            summary: "Where near a point can a via of a net go? Tests a grid of positions round it, each on every copper layer the via reaches, and returns the legal ones nearest first, each with its tightest gap and limiting item on every layer, and the connected areas of legal positions with their size. A position that would overlap a via of the net already there is not one, and existing_vias lists those. When none is legal it names the nearest miss and what blocks it.",
            params: ["handle": "Project handle.", "net": "The net the via would carry, by name or id.",
                     "near": "{x_mm, y_mm}: where to look round.", "radius_mm": "How far to look (optional; default 1).",
                     "grid_mm": "The pitch of the positions tested (optional; default 0.025).",
                     "definition": "A board via definition to take the size and span from, by name or uuid (optional).",
                     "diameter_mm": "The via's diameter, where no definition or via rule gives it (optional).",
                     "hole_mm": "Its drill (optional).",
                     "margin_mm": "Added to what the rules ask (optional; default 0).",
                     "link": "{layer, to, width_mm, bends}: keep only sites a track of that width can join to the anchor `to` ({junction}, {component, pad}, {via} or {x_mm, y_mm}) on that layer, straight (bends 0) or with one 45° corner (bends 1, the default) (optional).",
                     "ignore": "Ids of tracks, vias or pads to treat as gone (optional).",
                     "planes": "Also keep clear of the planes' fills as last poured (default false).",
                     "via_in_pad": "Also list positions that stand in a pad of the net (default false: they are counted in in_pad_sites, since a via in a pad needs a board made with filled vias).",
                     "limit": "Maximum sites to return, nearest first; default 50, maximum 2000."],
            handler: HorizontalDispatchProbe.findViaSites
        ),
        .init(
            name: "find_path",
            summary: "Is there a legal path for this connection on these layers, and if not, what blocks it? Searches a fine grid against the board's exact shapes with the clearance the rules ask of each, on one layer or several joined by vias, and commits nothing. A path comes back as a polyline per layer with its length, bends, tightest gap and the ops that draw it — a via of the net already standing on it is used as it is (through_vias) and no new one overlaps one; no path comes back as blocked_by, the items bounding what the search could reach from each end.",
            params: ["handle": "Project handle.",
                     "from": "Where it starts: {component, pad}, {junction}, {via} or {x_mm, y_mm}.",
                     "to": "Array of ends, any of which will do: the same forms, or {via_site: {x_mm, y_mm}}.",
                     "net": "Net name or id (optional; taken from the ends when one names it).",
                     "layers": "The copper layer numbers the path may use (optional; default the layer the start is on).",
                     "width_mm": "Track width (optional when a track_width rule takes the net).",
                     "margin_mm": "Added to what the rules ask (optional; default 0).",
                     "via": "A via definition, by name, for changing layers, or \"rules\" for the via rule's (optional; without it the path stays on one layer).",
                     "via_in_pad": "Let a via the path places stand in a pad of the net (default false: a layer change is made clear of the pads, and a via of the net that already stands in one is still gone through).",
                     "avoid": "Array of {layer?, box_mm: [min_x, min_y, max_x, max_y]} the path keeps out of (optional).",
                     "ignore": "Ids of tracks, vias or pads to treat as gone, for a rip-up question (optional).",
                     "grid_mm": "The search grid's pitch (optional; default 0.025 where the ends are near, and the finest of 0.05, 0.1 or 0.2 that suits the distance where they are far — the reply's grid_mm says which).",
                     "window_mm": "How far beyond the ends' box the search may go (optional; default 2).",
                     "planes": "Also keep clear of the planes' fills as last poured (default false)."],
            handler: HorizontalDispatchFindPath.findPath
        ),
        .init(
            name: "channel_capacity",
            summary: "How many tracks fit through a gap? Along a line drawn across a corridor, for each layer: the gaps between obstacles, the stretch of the line a track's centre may lie on in each, how many tracks of the width fit side by side there, and what bounds it.",
            params: ["handle": "Project handle.",
                     "cut": "{from_mm: [x, y], to_mm: [x, y]}: the line across the corridor. This or between.",
                     "between": "Two item ids — tracks, vias, pads by their package/pad/id — to measure between, from the nearest point of one to the other's, instead of cut.",
                     "layers": "The copper layer numbers to measure on (optional; default every one, or with between those the two share).",
                     "width_mm": "The width of the tracks to fit.",
                     "net": "The net of those tracks, which its own copper does not obstruct (optional).",
                     "spacing_mm": "What tracks side by side keep between them (optional; default the rules' track to track clearance).",
                     "margin_mm": "Added to what the rules ask (optional; default 0).",
                     "ignore": "Ids of tracks, vias or pads to treat as gone (optional).",
                     "planes": "Also keep clear of the planes' fills as last poured (default false)."],
            handler: HorizontalDispatchChannels.channelCapacity
        ),
        .init(
            name: "escape_analysis",
            summary: "Can these nets leave this part, on which layers, and which pairs must cross? Without routing anything: the gates in the perimeter of a component's pad field (or of a region) on each layer with what each holds, the gates each net reaches, whether every net can have a gate at once or which gates are too few, and, for nets given targets, the pairs that cannot share a layer and a layer for each net that keeps them apart.",
            params: ["handle": "Project handle.", "component": "The part whose pad field to leave, by refdes or id. This, or region with starts.",
                     "region": "{min_x_mm, min_y_mm, max_x_mm, max_y_mm} to leave instead of a component's pad field.",
                     "starts": "With region: {net: where it enters or begins}, each {component, pad}, {junction}, {via} or {x_mm, y_mm}.",
                     "nets": "The nets to analyse, by name or id (optional with component; default its nets that still have airwires).",
                     "targets": "{net: where it has to end}, in the same forms: the crossing test is run for nets that have one (optional).",
                     "layers": "The copper layer numbers to consider (optional; default every one).",
                     "width_mm": "The width of the tracks that leave.",
                     "via": "A via definition, by name, or \"rules\": where it fits in a pad, the pad's net can start on the layers it reaches (optional).",
                     "ring_mm": "With component, how far outside its pads the perimeter is drawn (optional; default 0.3).",
                     "grid_mm": "The pitch of the flood and of the crossing test's searches (optional; default 0.05).",
                     "window_mm": "How far beyond its ends a crossing test's search may go (optional; default 2).",
                     "margin_mm": "Added to what the rules ask (optional; default 0).",
                     "ignore": "Ids of tracks, vias or pads to treat as gone (optional)."],
            handler: HorizontalDispatchChannels.escapeAnalysis
        ),
        .init(
            name: "find_stubs",
            summary: "Copper that goes nowhere: dead-end runs of track with their length and what each end touches (by junction, and by the copper the end lies in, since a run on no shared junction can still be carrying its net), vias that copper of their net meets on fewer than two layers, and tracks lying wholly inside one pad. check warns of the runs with dead_end true as Track ends on nothing, but one that ends where a connection line starts.",
            params: ["handle": "Project handle.", "net": "Only this net's, by name or id (optional).",
                     "region": "Only what reaches into {min_x_mm, min_y_mm, max_x_mm, max_y_mm} (optional).",
                     "limit": "Maximum of each list to return; default 200, maximum 5000."],
            handler: HorizontalDispatchStubs.findStubs
        ),
        .init(
            name: "list_texts",
            summary: "Free text on the schematic sheets, with the ids remove_text takes and place_text takes to move or change one. Each says which drawn symbol it sits nearest (near_symbol), so a note left behind by a removed part shows up far from everything. Texts smashed out of symbols are left out unless smashed is passed or a text or component search asks for them.",
            params: ["handle": "Project handle.", "sheet": "Optional sheet index.", "sheet_id": "Sheet UUID.", "name": "Sheet name.", "block_id": "Block UUID to disambiguate a sheet.",
                     "smashed": "Also list texts smashed out of symbols, marked from_smash with the symbol that carries them and the refdes of its part (default: only when searching with text or component; false keeps them out of a text search).",
                     "component": "Only the texts smashed out of this component's symbols, by refdes or id (optional; implies smashed).",
                     "text": "Only texts containing this, as stored or as drawn, ignoring case, smashed ones included unless smashed is false (optional)."],
            handler: listTexts
        ),
        .init(
            name: "board_rules",
            summary: "The board's design rules as data, with the net classes they select and the stackup they apply to. Clearances, track widths, via and plane rules — what a route has to respect, and what check validates.",
            params: ["handle": "Project handle.", "kind": "Only rules of this kind, e.g. track_width or clearance_copper (optional)."],
            handler: boardRules
        ),
        .init(name: "board_info", summary: "Board size, stackup, layers, and object counts.", params: ["handle": "Project handle."], handler: boardInfo),
        .init(
            name: "recompute_connectivity",
            summary: "Re-derive track and via nets from pad connectivity and regenerate the rats' nest, as the editor does after an edit. In memory only; returns before/after counts.",
            params: ["handle": "Project handle."],
            handler: recomputeConnectivity
        ),
        .init(
            name: "check",
            summary: "Run the checks Horizontal has: load diagnostics, rules validation, annotation, single-pin nets, unplaced parts, unrouted connections, copper joining two nets, Horizon's copper clearance checks (copper of two nets, or copper and an unplated hole or the board edge, closer than the clearance rules allow: both objects, the layers, distance_mm, clearance_mm, the rule, and x_mm and y_mm), and the warnings the schematic canvas draws on every sheet of every block (Label missing, Pin connected to net, Power sym missing and the rest), each with its sheet, position in mm, what the canvas says and the net or part it is about. More than three findings with one title come back as one message naming them all.",
            params: ["handle": "Project handle.",
                     "full": "List every finding as its own message instead of grouping repeats (default false)."],
            handler: { session, params in
                HorizontalDispatchChecks.run(entry: try session.entry(for: params), full: params.bool("full") ?? false)
            }
        ),
        .init(
            name: "pool_write",
            summary: "Write pool items (unit, entity, symbol, part, package, padstack) into the project pool and reload. One the project pool has is written over where it is; a copy of an attached pool's item goes in the cache; one no pool has is the project's own, saved where the app saves a new item (parts/<mpn>.json, packages/<name>/package.json) and listed as Project-only. Items already present with the same bytes are skipped. A live document takes them as one undoable step.",
            params: ["handle": "Project handle.",
                     "items": "Array of pool item objects, each with \"type\" and \"uuid\"; or {\"from\": <uuid>, \"patch\": {…}, \"uuid\"?: <new uuid>}, the item from merged with the patch (RFC 7396: null removes a key), written over it or, under a new uuid, beside it. Optional on a commit naming its dry run's plan_digest.",
                     "dry_run": "Report the files it would write without writing (default false)."],
            handler: poolWrite
        ),
        .init(
            name: "list_ops",
            summary: "The edit operations `apply` accepts, with their parameters.",
            params: [:],
            handler: { _, _ in
                HorizontalEditOperationKind.allCases.map { ["op": $0.rawValue, "summary": $0.summary, "params": $0.params] }
            }
        ),
        .init(
            name: "apply",
            summary: "Apply edit operations to the project files and reload. Components and nets may be named by refdes or net name. Writes only the files that changed; dry_run reports without writing.",
            params: [
                "handle": "Project handle.",
                "ops": "Array of operations, each {\"op\": name, ...params}; see list_ops. A commit may leave them out and name its dry run by plan_digest alone, while the revision is the one it was planned at.",
                "block": "Block uuid or name to edit (optional; default the top block). A sub-block has no board, so board operations are refused for one.",
                "pool_items": "Pool items to install in the same transaction.",
                "dry_run": "Validate and report without writing (default false).",
                "check": "With dry_run, also run the board checks on the board the batch would leave and say what it changes: \"delta\" for the findings it introduces and resolves, \"full\" for every finding of that board as well. The reply's check also counts airwires before and after and lists the tracks a moved part stretched.",
                "pour": "With check, pour the planes again first, on the board as it is and as the batch would leave it, so clearance to fills and the silkscreen rule are measured against copper that is there (default false: the fills stay as last poured, the reply says planes are stale, and a finding against a fill is counted in set_aside.stale_fills rather than listed, since a pour takes the fill out of the way).",
                "check_ignore": "With check, kinds of finding to leave out of introduced and ok, counted in set_aside instead: \"silkscreen\", or a rule kind as board_rules lists them (clearance_copper_keepout, track_width, …), or short, plane_over_pad and track_stub. For a routing pass on a board whose silkscreen is not done, or one that leaves a route to be finished by the next.",
                "sync": "Make the batch's edits of a block instance's parts and copper in the instances laid out like it too (default true); the reply's synced says what that did."
            ],
            handler: applyOperations
        ),
        .init(
            name: "sync_block_layout",
            summary: "Copy Layout to Other Instances: lay out other instances of a block as one instance is, each where it is, their own copper given way to its copied; copper that isn't theirs stays. Afterwards edits of one reach the others.",
            params: ["handle": "Project handle.",
                     "source": "The instance whose layout to copy, by name (I1, or I1/S1 nested) or instance path.",
                     "targets": "The instances to lay out (optional; default every other instance of its block).",
                     "expected_revision": "The revision this was planned against.",
                     "operation_id": "Caller-chosen id for this mutation.", "dry_run": "Report without writing (default false)."],
            handler: syncBlockLayout
        ),
        .init(
            name: "live_state",
            summary: "Documents open in Horizontal and their selection and highlight, with handles. Only answered by the app's live channel.",
            params: [:],
            handler: liveState
        ),
        .init(
            name: "select",
            summary: "Select components and nets in the app (by refdes and net name); empty lists clear. Live channel only.",
            params: ["handle": "Live project handle.", "components": "Reference designators.", "nets": "Net names."],
            handler: { session, params in try liveSelection(session, params, highlight: false) }
        ),
        .init(
            name: "highlight",
            summary: "Highlight components and nets in the app's canvases; empty lists clear the highlight. Live channel only.",
            params: ["handle": "Live project handle.", "components": "Reference designators.", "nets": "Net names."],
            handler: { session, params in try liveSelection(session, params, highlight: true) }
        ),
        .init(
            name: "show_panes",
            summary: "Show these panes in the app's window and hide the rest. Live channel only.",
            params: ["handle": "Live project handle.",
                     "panes": "Pane names to show: schematic, board, threeD, parts, library."],
            handler: showPanes
        ),
        .init(
            name: "show_sheet",
            summary: "Show a schematic sheet in the app's schematic pane. Live channel only.",
            params: ["handle": "Live project handle.", "sheet": "Sheet index.", "sheet_id": "Sheet UUID.",
                     "name": "Sheet name.", "block_id": "Block UUID to disambiguate a sheet."],
            handler: showSheet
        ),
        .init(
            name: "show_layers",
            summary: "Show a board layer view: top or bottom placement, silkscreen or routing, all layers, copper only, or the clean view. Live channel only.",
            params: ["handle": "Live project handle.",
                     "preset": "One of " + HorizontalBoardLayerPreset.allCases.map(\.rawValue).joined(separator: ", ") + "."],
            handler: showLayers
        ),
        .init(
            name: "zoom",
            summary: "Zoom a pane's view in or out about its centre. Live channel only.",
            params: ["handle": "Live project handle.", "factor": "How much closer: 2 is twice as close, 0.5 twice as far, 0 fits everything. Default 2.",
                     "pane": "board, schematic or threeD; omitted, the pane the user is working in."],
            handler: zoomBy
        ),
        .init(
            name: "export",
            summary: "Run the app's exporters. Sections: schematic_pdf, bom, gerber, odb, pick_and_place, board_step, board_drawing, board_dxf. The reply's checks counts what check finds in the design exported (ok, counts by level), and note says so when there are errors or warnings; the files are written either way.",
            params: [
                "handle": "Project handle.",
                "sections": "Array of section names.",
                "target_directory": "Output directory; absolute, or relative to the project's parent. Defaults to the app's export folder next to the project.",
                "options": "Optional overrides, e.g. {\"bom\": {\"include_no_populate\": false}, \"board_step\": {\"include_3d_models\": false}, \"board_drawing\": {\"mirrored\": true, \"reverse_layers\": true, \"hole_diameter_mm\": 0.4}}."
            ],
            handler: export
        ),
        .init(
            name: "render_sheet",
            summary: "Render a schematic sheet to PNG, whole or a region of it.",
            params: [
                "handle": "Project handle.",
                "sheet": "Sheet index (default: first sheet).",
                "name": "Sheet name (alternative to sheet).",
                "sheet_id": "Sheet id (alternative to sheet).",
                "block_id": "Block UUID to disambiguate a sheet.",
                "instance": "For a sub-block's sheet, the instance whose page to draw: its refdes path (ADC1, or I1/I2) or uuid. Default the first; a block no instance uses is drawn as it holds it.",
                "region": "Optional {min_x_mm, min_y_mm, max_x_mm, max_y_mm} to render only that part of the sheet.",
                "dpi": "Resolution (default 150).",
                "max_pixels": "Cap on the longer side (default 4096).",
                "output_path": "Write the PNG here instead of returning it base64-encoded."
            ],
            handler: renderSheet
        ),
        .init(
            name: "render_board",
            summary: "Render the board drawing to PNG, whole or a region of it.",
            params: [
                "handle": "Project handle.",
                "layers": "Names or numeric strings from board_info.drawing_layers. Mutually exclusive with layer_ids; empty uses defaults.",
                "layer_ids": "Integer IDs from board_info.drawing_layers. Mutually exclusive with layers; empty uses defaults.",
                "mirrored": "View from the bottom (default false).",
                "region": "Optional {min_x_mm, min_y_mm, max_x_mm, max_y_mm} to render only that part of the board.",
                "grid_mm": "Draw a grid at this pitch with its lines labelled in board millimetres along the left and bottom edges; the pitch is widened by 2, 5, 10… to keep it to about forty lines (optional).",
                "highlight": "Ids of tracks, vias, pads (package/pad/id), planes or holes to pick out in magenta (optional).",
                "overlay": "Shapes that are not on the board, drawn in orange: {via: {x_mm, y_mm, diameter_mm}}, {track: {points_mm, width_mm}} or {box_mm: [min_x, min_y, max_x, max_y]} (optional).",
                "dpi": "Resolution (default 150).",
                "max_pixels": "Cap on the longer side (default 4096).",
                "output_path": "Write the PNG here instead of returning it base64-encoded."
            ],
            handler: renderBoard
        ),
        .init(
            name: "zoom_to",
            summary: "Frame a component or net in the app's board or schematic pane. Live channel only.",
            params: [
                "handle": "Live project handle.",
                "refdes": "Component to frame. Or \"components\": several, framed together.",
                "components": "Reference designators to frame together.",
                "nets": "Net names to frame together.",
                "net": "Net to frame (alternative to refdes).",
                "pane": "board or schematic to frame in; omitted, the board when the component is placed there, else the schematic. \"all\" frames it in every pane that is showing and can show it, the 3D view included, or in the default pane when none can.",
                "margin_mm": "Space around the target (default 3)."
            ],
            handler: zoomTo
        ),
        .init(
            name: "render_viewport",
            summary: "Render what a pane of the app currently shows, in the exporter's drawing style, with the board's airwires drawn over it: the ones the board canvas draws, compared net by net with the ones check reports. Live channel only.",
            params: [
                "handle": "Live project handle.",
                "pane": "board or schematic (default board).",
                "airwires": "Draw the airwires on a board render (default: as the pane's Connections switch does). The reply's airwires says whose they are either way.",
                "region": "Optional {min_x_mm, min_y_mm, max_x_mm, max_y_mm}: only that part of what the pane shows, drawn as large as the whole view would be, so in more detail.",
                "dpi": "Resolution of the exporter's page (default 150); the reply's px_per_mm says what it came to on the design.",
                "max_pixels": "Cap on the longer side (default 4096).",
                "output_path": "Write the PNG here instead of returning it base64-encoded."
            ],
            handler: renderViewport
        ),
        .init(
            name: "list_groups",
            summary: "Horizon groups (instances of a sub-circuit) with their members by tag and whether each is placed on the board.",
            params: ["handle": "Project handle."],
            handler: listGroups
        ),
        .init(name: "analysis_snapshot", summary: "Immutable electrical input with schematic evidence and file hashes.", params: ["handle": "Project handle."], handler: analysisSnapshot),
        .init(name: "freeze_project", summary: "Pin a read-only snapshot for repeated analysis and renders. Close it when finished.", params: ["handle": "Project handle."], handler: { session, params in projectSummary(try session.freeze(session.entry(for: params))) }),
        .init(name: "transaction_status", summary: "Look up a mutation receipt without replaying it: committed, not_committed (with the error), or unknown when this document never saw it.", params: ["handle": "Project handle.", "operation_id": "Mutation identifier.", "detail": "compact for ids and counts rather than the full receipt (optional)."], handler: transactionStatus)
    ]

    // MARK: - Handlers

    @Sendable private static func analysisSnapshot(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        guard let snapshot = entry.snapshot else { throw HorizontalDispatchError.failed("No snapshot.") }
        let components = try entry.index.sortedComponents.map { component -> Any in
            var json = try getComponent(session, ["handle": entry.handle, "id": component.id]) as! JSONDictionary
            let block = entry.project.blocks.first { $0.uuid == component.blockID }
            json["evidence"] = ["file": block?.blockFilename as Any,
                                "json_pointer": "/components/\(component.id)",
                                "snapshot_id": snapshot.id, "symbols": json["symbols"] ?? []]
            return json
        }
        let hashes = Dictionary(uniqueKeysWithValues: snapshot.files.map { path in
            (path, HorizontalProjectTransaction.digest(snapshot.archive.regularFileData(relativePath: path) ?? Data()))
        })
        return ["schema_version": 1, "meta": entry.metadata, "project": projectSummary(entry),
                "components": components, "nets": entry.index.sortedNets.map { netJSON($0, entry: entry, full: true) },
                "file_hashes": hashes, "hierarchy_supported": entry.project.blocks.count <= 1,
                "symbolic_links": snapshot.archive.symbolicLinkCount] as JSONDictionary
    }

    @Sendable private static func transactionStatus(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        guard let id = params.string("operation_id"), !id.isEmpty else { throw HorizontalDispatchError.invalidParams("operation_id is required.") }
        // A live channel and a worker both answer one request at a time, so a
        // mutation sent before this has finished by now: committed, failed, or
        // never received at all.
        if entry.live != nil {
            if let receipt = entry.receipts[id] { return HorizontalDispatchMutation.shaped(receipt, params) }
            return entry.failedOperations[id] ?? ["operation_id": id, "status": "unknown", "instance_id": entry.instanceID,
                                                  "note": "This document never received that operation, or was reopened since."]
        }
        if let transaction = try HorizontalProjectTransaction.existing(projectURL: entry.url) {
            try transaction.recover()
            if let data = try transaction.receipt(operationID: id) {
                return HorizontalDispatchMutation.shaped(try JSONHelper.loadDictionary(from: data), params)
            }
        }
        return entry.failedOperations[id] ?? ["operation_id": id, "status": "unknown"]
    }

    private static func version() -> Any {
        var result: JSONDictionary = ["api": HorizontalDispatch.apiVersion, "module": "HorizontalNative", "capabilities": ["source_snapshots", "revision_checked_edits", "transactions", "electrical_snapshot", "typed_errors"], "instance_id": HorizontalDispatchSession.shared.serverID]
        if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
            result["host_version"] = version
        }
        // What this build understands, so a client holding an older or newer
        // schema can tell before an edit is refused for it.
        result["ops"] = HorizontalEditOperationKind.allCases.count
        result["ops_digest"] = HorizontalEditOperationKind.vocabularyDigest
        let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments.first ?? "")
        if let modified = (try? executable.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
            var build: JSONDictionary = ["executable": executable.lastPathComponent, "path": executable.path,
                                         "modified": ISO8601DateFormatter().string(from: modified)]
            // Which app answered: an installed copy and an Xcode build share a
            // name and a bundle id, so only the path tells them apart.
            if Bundle.main.bundleURL.pathExtension == "app" {
                build["bundle"] = Bundle.main.bundleURL.path
            }
            if let version = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
                build["bundle_version"] = version
            }
            result["build"] = build
        }
        if let identifier = Bundle.main.bundleIdentifier {
            result["host"] = identifier
        }
        return result
    }

    @Sendable private static func openProject(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        guard let path = params.string("path"), !path.isEmpty else {
            throw HorizontalDispatchError.invalidParams("Missing \"path\".")
        }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw HorizontalDispatchError.notFound("Nothing at \(url.path).")
        }
        if let live = session.liveEntry(for: url) {
            return projectSummary(live)
        }
        return projectSummary(try session.open(url: url))
    }

    @Sendable private static func newProject(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        guard let path = params.string("path"), !path.isEmpty else {
            throw HorizontalDispatchError.invalidParams("Missing \"path\".")
        }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard url.pathExtension.caseInsensitiveCompare("horizontal") == .orderedSame else {
            throw HorizontalDispatchError.invalidParams("A new project is a .horizontal package; \(url.lastPathComponent) is not.")
        }
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw HorizontalDispatchError.invalidParams("\(url.path) already exists.")
        }
        let name = params.string("name") ?? url.deletingPathExtension().lastPathComponent
        try HorizontalProjectArchive.newPouredProject(named: name, blankBoard: params.bool("blank_board") ?? false).write(to: url)
        return projectSummary(try session.open(url: url))
    }

    @Sendable private static func poolWrite(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let items = params["items"] as? [Any] ?? []
        guard !items.isEmpty || HorizontalDispatchMutation.committingByDigestAlone(params, payload: "items") else {
            throw HorizontalDispatchError.invalidParams(
                "Pass \"items\", a non-empty array of pool item objects, or commit a dry run by its plan_digest alone.")
        }
        let checked = try poolItems(items, entry: entry)
        defer {
            HorizontalPoolLibrary.invalidateCache()
            HorizontalPoolPadstacks.invalidateCaches()
        }
        let byDigestAlone = HorizontalDispatchMutation.committingByDigestAlone(params, payload: "items")
        return try HorizontalDispatchMutation.execute(session: session, entry: entry, params: params, byDigestAlone: byDigestAlone) { store in
            let targets = try poolTargets(checked, entry: entry, store: store)
            let written = try writePoolItems(targets, to: store)
            return ["written": written, "skipped": targets.count - written.count, "applied": written.count,
                    "undo_name": "Write Pool Items"]
        }
    }

    /// A pool item `pool_write` or `apply`'s `pool_items` was given, checked,
    /// with a `from` item's patch applied.
    private struct PoolItemWrite {
        var category: HorizontalPoolItemCategory
        var uuid: String
        var json: JSONDictionary
        var model: HorizontalPoolItemModel
    }

    private static func poolItems(_ items: [Any], entry: HorizontalDispatchProjectEntry) throws -> [PoolItemWrite] {
        guard entry.project.poolDirectory != nil else {
            throw HorizontalDispatchError.failed("The project has no pool directory.")
        }
        var checked = [PoolItemWrite]()
        for (index, raw) in items.enumerated() {
            guard var json = raw as? JSONDictionary else {
                throw HorizontalDispatchError.invalidParams("Item \(index) is not an object.")
            }
            // An item named by another and a merge patch: the base's JSON,
            // patched, under the base's uuid to change it or a new one to
            // derive from it. A part with one gate fewer is a few lines.
            if let base = json.string("from")?.lowercased() {
                let unknown = Set(json.keys).subtracting(["from", "uuid", "patch", "type"])
                guard unknown.isEmpty else {
                    throw HorizontalDispatchError.invalidParams(
                        "Item \(index) names a base with \"from\", so it takes only uuid, patch and type, not \(unknown.sorted().joined(separator: ", ")).")
                }
                guard json["patch"] == nil || json["patch"] is JSONDictionary else {
                    throw HorizontalDispatchError.invalidParams("Item \(index)'s patch must be an object, merged into the base as RFC 7396 merges.")
                }
                let kinds = json.string("type").flatMap(HorizontalPoolItemCategory.init(rawValue:)).map { [$0] } ?? HorizontalPoolItemCategory.allCases
                let found = try HorizontalDispatchPool.item(base, kinds: kinds, entry: entry)
                var patched = HorizontalDispatchPool.mergePatch(found.json, json["patch"] ?? JSONDictionary()) as? JSONDictionary ?? found.json
                patched["uuid"] = json.string("uuid")?.lowercased() ?? found.item.uuid
                json = patched
            }
            guard let type = json.string("type"), let category = HorizontalPoolItemCategory(rawValue: type) else {
                throw HorizontalDispatchError.invalidParams("Item \(index) has no pool item \"type\".")
            }
            guard let uuid = json.string("uuid")?.lowercased(), UUID(uuidString: uuid) != nil else {
                throw HorizontalDispatchError.invalidParams("Item \(index) has no \"uuid\".")
            }
            let model: HorizontalPoolItemModel
            do { model = try HorizontalPoolItemModel.load(category: category, json: json) }
            catch { throw HorizontalDispatchError.invalidParams("Invalid pool item \(index): \(error.localizedDescription)") }
            guard !checked.contains(where: { $0.category == category && $0.uuid == uuid }) else {
                throw HorizontalDispatchError.invalidParams("Duplicate pool item target \(uuid).")
            }
            checked.append(PoolItemWrite(category: category, uuid: uuid, json: json, model: model))
        }
        return checked
    }

    /// Where each item goes in the project pool as `store` holds it (field
    /// finding 151). One the project pool has is written over where it is,
    /// and a copy of an attached pool's item goes in the cache, where an
    /// import would put it. One no pool has is the project's own, so it goes
    /// where the app saves a new item, `parts/<mpn>.json` or
    /// `packages/<name>/package.json`, a symbol beside its unit's path. In the
    /// cache it read as a copy whose source is missing; here it is Project-only.
    private static func poolTargets(_ items: [PoolItemWrite], entry: HorizontalDispatchProjectEntry,
                                    store: HorizontalArchiveFileStore) throws -> [(URL, Data)] {
        guard !items.isEmpty else { return [] }
        guard let poolDirectory = entry.project.poolDirectory else {
            throw HorizontalDispatchError.failed("The project has no pool directory.")
        }
        let poolURL = entry.project.baseURL.appendingPathComponent(poolDirectory)
        let prefix = poolDirectory.hasSuffix("/") ? poolDirectory : poolDirectory + "/"
        let paths = store.archive.regularFilePaths.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        // Every path a new item must keep clear of, lowercased, since a Mac
        // disk takes "parts/DAC.json" and "parts/dac.json" for one file.
        var occupied = Set(paths.map { $0.lowercased() })
        // The project pool's items by kind and uuid. A uuid in the cache and
        // out of it is the cache's, as the part loaders read it first.
        var existing = [String: String]()
        for path in paths.sorted() where path.hasSuffix(".json") && !path.hasPrefix("3d_models/") && !path.hasPrefix(".") {
            let isCached = path.split(separator: "/").dropFirst().first == "cache"
            guard let data = store.archive.regularFileData(relativePath: prefix + path),
                  let json = try? JSONHelper.loadDictionary(from: data),
                  let uuid = json.string("uuid")?.lowercased() else { continue }
            // An older padstack file gives its padstack type as its type.
            let inPadstacks = path.hasPrefix("padstacks/") || path.split(separator: "/").dropFirst(2).first == "padstacks"
            guard let category = json.string("type").flatMap(HorizontalPoolItemCategory.init(rawValue:)) ?? (inPadstacks ? .padstack : nil) else { continue }
            let key = HorizontalPoolLibraryItem.key(category, uuid)
            if existing[key] == nil || (isCached && existing[key]?.contains("/cache/") == false) { existing[key] = path }
        }
        // What the attached pools hold, read only when an item is new here.
        var attached: Set<String>?
        func inAttachedPool(_ key: String) throws -> Bool {
            if attached == nil {
                let own = HorizontalPoolLibrary.canonicalURL(poolURL).path
                attached = Set(try HorizontalDispatchPool.poolURLs(for: entry).flatMap { url -> [String] in
                    guard HorizontalPoolLibrary.canonicalURL(url).path != own, HorizontalPoolLibrary.accessError(for: url) == nil else { return [] }
                    return HorizontalPoolLibrary.items(inPool: url, poolName: HorizontalPoolRegistryStore.poolInfo(at: url).name).map(\.itemKey)
                })
            }
            return attached?.contains(key) == true
        }
        func available(_ path: String) -> String {
            let isPackage = path.hasSuffix("/package.json")
            func taken(_ candidate: String) -> Bool {
                let lowered = candidate.lowercased()
                guard isPackage else { return occupied.contains(lowered) }
                let directory = String(lowered.dropLast("package.json".count))
                return occupied.contains { $0.hasPrefix(directory) }
            }
            var candidate = path
            var counter = 2
            while taken(candidate) {
                candidate = isPackage
                    ? String(path.dropLast("/package.json".count)) + "-\(counter)/package.json"
                    : String(path.dropLast(".json".count)) + "-\(counter).json"
                counter += 1
            }
            return candidate
        }

        var placed = [String: String]()
        // Symbols last, so one can sit beside a unit written in the same batch.
        for item in items.filter({ $0.category != .symbol }) + items.filter({ $0.category == .symbol }) {
            let key = HorizontalPoolLibraryItem.key(item.category, item.uuid)
            let kind = HorizontalPoolItemFactory.directoryName(for: item.category)
            let path: String
            if let current = existing[key] {
                path = current
            } else if try inAttachedPool(key) {
                path = item.category == .package ? "\(kind)/cache/\(item.uuid)/package.json" : "\(kind)/cache/\(item.uuid).json"
            } else if item.category == .symbol,
                      let unitPath = item.json.string("unit").map({ HorizontalPoolLibraryItem.key(.unit, $0) }).flatMap({ placed[$0] ?? existing[$0] }),
                      !unitPath.contains("/cache/") {
                // units/<dir>/<name>.json draws as symbols/<dir>/<name>.json,
                // as `suggestedURL` mirrors it.
                path = available("\(kind)/" + unitPath.split(separator: "/").dropFirst().joined(separator: "/"))
            } else {
                let suggested = HorizontalPoolItemFactory.suggestedURL(for: item.model, in: poolURL)
                path = available(String(suggested.path.dropFirst(poolURL.path.count + 1)))
            }
            placed[key] = path
            occupied.insert(path.lowercased())
        }
        return try items.map { item in
            let path = placed[HorizontalPoolLibraryItem.key(item.category, item.uuid)]!
            return (poolURL.appendingPathComponent(path), try HorizontalHorizonJSONWriter.data(item.json))
        }
    }

    private static func writePoolItems(_ targets: [(URL, Data)], to store: HorizontalProjectFileStore) throws -> [String] {
        var written = [String]()
        for (url, data) in targets {
            if let existing = try store.read(url), existing == data {
                continue
            }
            if store is HorizontalDiskFileStore {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            try store.write(data, to: url)
            written.append(url.path)
        }
        return written
    }

    @Sendable private static func save(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        guard !entry.frozen else {
            throw HorizontalDispatchError(code: .readOnly, message: "A pinned snapshot has no document to save.")
        }
        guard let live = entry.live else {
            // Nothing to do rather than an error: a disk edit committed its
            // files as part of the transaction that made it. Named distinctly
            // from the live answer, so "nothing was saved" can never be read as
            // "the document was saved".
            return ["saved": false, "source": "disk", "path": entry.url.path,
                    "note": "This is a disk context: its edits were written when they committed. "
                        + "A document open in the app is a different context — open it with source \"live\" to save that."]
        }
        guard Thread.isMainThread else {
            throw HorizontalDispatchError.failed("Saving a document requires the app channel.")
        }
        let edited: Bool = try MainActor.assumeIsolated {
            guard !live.isReadOnly() else {
                throw HorizontalDispatchError(code: .readOnly, message: "The document is read-only.")
            }
            // A document the document system writes was saved before this
            // ran, by the channel, which can wait for it where this cannot.
            if let ahead = live.savedAhead {
                live.savedAhead = nil
                if let error = ahead.error { throw error }
                return ahead.wasEdited
            }
            let edited = live.isEdited()
            try live.save()
            return edited
        }
        // Trusting the document's edited flag is what let a save report success
        // over a stale file: the flag was false because the edit had gone onto
        // an undo manager the document system never saw. So the answer is
        // checked against the file rather than asserted — what is on disk must
        // be what the document holds.
        let onDisk = try HorizontalDispatchSnapshot.capture(url: entry.url)
        let matches = onDisk.id == entry.snapshot?.id
        guard matches else {
            throw HorizontalDispatchError(
                code: .applicationError,
                message: "The document was asked to save and the file still does not match it. "
                    + "Nothing here can force it; save in Horizontal, or report this.",
                details: ["document_snapshot": entry.snapshot?.id ?? "", "file_snapshot": onDisk.id]
            )
        }
        // The document autosaves, so by the time this runs its files often
        // hold everything already. The file matching the document is what was
        // asked for, so that is "saved"; whether this call wrote is "wrote".
        var result: JSONDictionary = ["saved": true, "wrote": edited, "had_unsaved_changes": edited, "source": "live",
                                      "path": entry.url.path, "verified": true,
                                      "snapshot_id": onDisk.id, "revision": entry.revision]
        // Always there, empty when the folder was looked at and held none, so
        // "none" can be told from a reply that never checked.
        let leftovers = safeSaveLeftovers(of: entry.url)
        result["leftovers"] = leftovers
        if !leftovers.isEmpty {
            result["note"] = "A safe save left these beside the project file. AppKit removes its own, and nothing here "
                + "deletes them; same_as_file says whether each holds what the file now does."
        }
        return result
    }

    /// The temporary files a sandboxed safe save names `<file>.sb-<hex>-<chars>`
    /// beside the file it replaces. AppKit writes and removes them; Board A's
    /// 17:04 save on 2026-10-03 left one, byte-identical to its project file,
    /// and nothing said so. One that outlives a save is reported rather than
    /// deleted, since it may be the copy that was moved aside.
    static func safeSaveLeftovers(of url: URL) -> [JSONDictionary] {
        let folder = url.deletingLastPathComponent()
        let prefix = url.lastPathComponent + ".sb-"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let current = try? Data(contentsOf: url)
        return names.filter { $0.hasPrefix(prefix) }.sorted().map { name in
            var item: JSONDictionary = ["name": name]
            if let current, let copy = try? Data(contentsOf: folder.appendingPathComponent(name)) {
                item["same_as_file"] = copy == current
            }
            return item
        }
    }

    @Sendable private static func undo(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        guard !entry.frozen else {
            throw HorizontalDispatchError(code: .readOnly, message: "A pinned snapshot has no undo stack.")
        }
        guard let live = entry.live else {
            // A disk edit committed through a transaction; taking it back means
            // applying the inverse, not popping a stack that does not exist.
            throw HorizontalDispatchError.invalidParams(
                "This is a disk context, which has no undo stack: its edits committed as transactions. "
                    + "Open the project with source \"live\" to undo in the app, or apply the inverse edit."
            )
        }
        guard Thread.isMainThread else {
            throw HorizontalDispatchError.failed("Undo requires the app channel.")
        }
        let isRedo = params.bool("redo") ?? false
        let outcome: (done: String?, next: String?, back: String?) = MainActor.assumeIsolated {
            let done = isRedo ? live.redo() : live.undo()
            // The document moved under the entry, so the session has to catch
            // up before the revision this reports means anything.
            session.syncLiveEntries()
            return (done, live.undoActionName(), live.redoActionName())
        }
        guard let done = outcome.done else {
            throw HorizontalDispatchError.invalidParams(
                isRedo ? "There is nothing to redo." : "There is nothing to undo."
            )
        }
        return ["undone": isRedo ? NSNull() : done, "redone": isRedo ? done : NSNull(),
                "can_undo": outcome.next as Any? as Any, "can_redo": outcome.back as Any? as Any,
                "revision": entry.revision] as JSONDictionary
    }

    @Sendable private static func closeProject(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        guard session.close(handle: entry.handle) else { throw HorizontalDispatchError.invalidParams("A live document belongs to the app; release the client context instead.") }
        return ["closed": entry.handle]
    }

    @Sendable private static func reloadProject(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        return projectSummary(try session.reload(handle: entry.handle))
    }

    @Sendable private static func projectFiles(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        guard let snapshot = entry.snapshot else { throw HorizontalDispatchError.failed("No snapshot.") }
        return [
            "base": entry.project.baseURL.path,
            "project_file": entry.project.projectFileURL.path,
            "files": snapshot.files,
            "pool_directory": entry.project.poolDirectory as Any,
            "snapshot_id": snapshot.id
        ]
    }

    @Sendable private static func listComponents(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        var components = entry.index.sortedComponents
        if let sheet = try HorizontalDispatchValidation.sheet(params, index: entry.index) {
            components = components.filter { component in
                component.symbolPlacements.contains { $0.sheetID == sheet.id && $0.blockID == sheet.blockID }
            }
        }
        return components.map { component -> JSONDictionary in
            var json = componentJSON(component, full: false)
            if let instances = instancesJSON(component, index: entry.index) { json["instances"] = instances }
            return json
        }
    }

    @Sendable private static func getComponent(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let component: HorizontalDesignComponent?
        if let refdes = params.string("refdes") {
            let candidates = entry.index.sortedComponents.filter { $0.refdes.caseInsensitiveCompare(refdes) == .orderedSame }
            if candidates.count > 1 { throw HorizontalDispatchError.ambiguous("Component name is ambiguous; use id.", candidates: candidates.map(\.id)) }
            component = entry.index.component(refdes: refdes)
        } else if let id = params.string("id") {
            component = try entry.index.component(idOrPrefix: id)
        } else {
            throw HorizontalDispatchError.invalidParams("Pass \"refdes\" or \"id\".")
        }
        guard let component else {
            throw HorizontalDispatchError.notFound("No such component.")
        }
        var json = componentJSON(component, full: true, index: entry.index)
        let ends = pinEnds(of: component, project: entry.project)
        json["pins"] = component.pins.map { pin -> JSONDictionary in
            var pinJSON: JSONDictionary = [
                "gate": pin.gateName,
                "gate_suffix": pin.gateSuffix,
                "pin": pin.pinName,
                "direction": pin.direction,
                "gate_pin_path": pin.gatePinPath
            ]
            pinJSON["gate_id"] = pin.gateID
            pinJSON["pin_id"] = pin.pinID
            pinJSON["connection_state"] = pin.connectionState
            pinJSON["physical_pads"] = pin.physicalPads.map { ["id": $0.id, "name": $0.name] }
            pinJSON["mapping_status"] = pin.physicalPads.isEmpty ? "unresolved" : "resolved"
            if !pin.alternates.isEmpty {
                pinJSON["alternates"] = pin.alternates.map(\.name)
            }
            if let selection = pin.selection {
                let names = pin.alternates.reduce(into: [String: String]()) { $0[$1.id.lowercased()] = $1.name }
                var selected: JSONDictionary = [
                    "alternates": selection.alternateIDs.map { names[$0] ?? $0 },
                    "primary": selection.usePrimaryName,
                    "custom_name": selection.useCustomName && !selection.customName.isEmpty ? selection.customName : NSNull()
                ]
                // An entry that chooses nothing draws the primary name, as no
                // entry would; set_pin_alternate with alternate null removes it.
                if selection.isRedundant { selected["redundant"] = true }
                pinJSON["selected"] = selected
                // What a symbol showing selected names draws for the pin.
                pinJSON["display_name"] = pin.drawnName(mode: "selected_only")
            }
            // A symbol in another pin_display_mode can draw something else:
            // custom_only, for one, never shows an alternate.
            let expected = pin.drawnName(mode: "selected_only")
            let drawn = component.symbolPlacements.filter { $0.gateID == pin.gateID.lowercased() }.compactMap { placement -> JSONDictionary? in
                let name = pin.drawnName(mode: placement.pinDisplayMode)
                guard name != expected else { return nil }
                return ["symbol_instance": placement.symbolID, "sheet": placement.sheetIndex,
                        "pin_display_mode": placement.pinDisplayMode, "name": name]
            }
            if !drawn.isEmpty { pinJSON["drawn_as"] = drawn }
            if let at = ends[pin.gatePinPath.lowercased()] { pinJSON["at"] = at }
            if let netID = pin.netID {
                pinJSON["net_id"] = netID
                pinJSON["net"] = entry.index.netName(id: netID) ?? ""
            } else {
                pinJSON["net"] = NSNull()
            }
            return pinJSON
        }
        if params.bool("include_pads") == true {
            if let board = entry.project.board, let package = component.boardPlacement?.instanceID, !package.isEmpty {
                json["pads"] = HorizontalDispatchBoardGeometry.padsJSON(package: package, board: board)
            } else {
                json["pads"] = [JSONDictionary]()
            }
        }
        return json
    }

    /// Where each of a component's pins ends on the sheets that draw it — the
    /// point a wire to it starts from — and which way it points out of its
    /// symbol, by gate/pin path. The loaded sheet has turned and mirrored the
    /// pool symbol's pin already, so this is the pin as drawn.
    static func pinEnds(of component: HorizontalDesignComponent, project: HorizontalProject) -> [String: [JSONDictionary]] {
        guard !component.symbolPlacements.isEmpty else { return [:] }
        var ends = [String: [JSONDictionary]]()
        let schematics = HorizontalDesignIndex.schematics(of: project)
        for placement in component.symbolPlacements {
            let sheet = schematics.filter { placement.blockID == nil || $0.block.uuid.caseInsensitiveCompare(placement.blockID!) == .orderedSame }
                .flatMap(\.schematic.sheets).first { $0.id.caseInsensitiveCompare(placement.sheetID) == .orderedSame }
            guard let sheet else { continue }
            let prefix = placement.symbolID.lowercased() + "/pin/"
            for segment in sheet.symbolPins where segment.id.lowercased().hasPrefix(prefix) {
                let pinID = String(segment.id.lowercased().dropFirst(prefix.count))
                var end: JSONDictionary = ["sheet": placement.sheetIndex, "x_mm": HorizontalDispatchJSON.mm(segment.from.x),
                                           "y_mm": HorizontalDispatchJSON.mm(segment.from.y)]
                let outward = segment.from - segment.to
                if abs(outward.x) > abs(outward.y) { end["points"] = outward.x < 0 ? "left" : "right" }
                else if outward.y != 0 { end["points"] = outward.y < 0 ? "down" : "up" }
                if component.symbolPlacements.filter({ $0.gateID == placement.gateID }).count > 1 {
                    end["symbol_instance"] = placement.symbolID
                }
                ends["\(placement.gateID.lowercased())/\(pinID)", default: []].append(end)
            }
        }
        return ends
    }

    @Sendable private static func getNet(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let net: HorizontalDesignNet?
        if let name = params.string("name") {
            let candidates = entry.index.nets(named: name)
            if candidates.count > 1 { throw HorizontalDispatchError.ambiguous("Net name is ambiguous; use id.", candidates: candidates.map(\.id)) }
            net = candidates.first
        } else if let id = params.string("id") {
            net = try entry.index.net(idOrPrefix: id)
        } else {
            throw HorizontalDispatchError.invalidParams("Pass \"name\" or \"id\".")
        }
        guard let net else {
            throw HorizontalDispatchError.notFound("No such net.")
        }
        return netJSON(net, entry: entry, full: true)
    }

    @Sendable private static func netlist(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let index = entry.index
        if params.bool("compact") ?? false {
            return compactNetlist(index, entry: entry, includeUnconnected: params.bool("include_unconnected") ?? false)
        }
        var result: JSONDictionary = [
            "nets": index.sortedNets.map { netJSON($0, entry: entry, full: true) },
            "component_count": index.components.count,
            "net_count": index.nets.count
        ]
        if params.bool("include_unconnected") ?? false {
            result["unconnected_pins"] = index.sortedComponents.flatMap { component in
                component.pins.filter { $0.netID == nil }.map { pin -> JSONDictionary in
                    ["refdes": component.refdes, "pin": pin.pinName, "gate_suffix": pin.gateSuffix, "direction": pin.direction]
                }
            }
        }
        return result
    }

    /// The netlist a reader can take in whole: a net's id, name and pins,
    /// each pin as REFDES.PIN, and its class, power or port flag and
    /// airwires only when they aren't the default. A big board's full one runs
    /// to hundreds of kilobytes, nearly all of it the ids in each pin.
    private static func compactNetlist(_ index: HorizontalDesignIndex, entry: HorizontalDispatchProjectEntry,
                                       includeUnconnected: Bool) -> JSONDictionary {
        // The pin names a part has more than once, which its gates' suffixes
        // tell apart: a quad op-amp's IN+.
        var repeated = [String: Set<String>]()
        func label(componentID: String, refdes: String, gateSuffix: String, pinName: String) -> String {
            let names = repeated[componentID] ?? {
                let pins = index.component(id: componentID)?.pins.map { $0.pinName.lowercased() } ?? []
                let counted = Dictionary(grouping: pins) { $0 }.filter { $0.value.count > 1 }
                let names = Set(counted.keys)
                repeated[componentID] = names
                return names
            }()
            let gate = names.contains(pinName.lowercased()) ? gateSuffix : ""
            return "\(refdes)\(gate).\(pinName)"
        }
        let airwires = Dictionary(grouping: entry.project.board?.airwires ?? []) { $0.netID?.lowercased() ?? "" }
        // The class a net is in unless it says otherwise: the top block's.
        let blockFile = entry.project.blocks.first(where: \.isTop)?.blockFilename ?? entry.project.blockFilename
        let block = blockFile.flatMap { entry.snapshot?.json(at: entry.project.baseURL.appendingPathComponent($0)) }
        let defaultClass = block.flatMap { block in
            block.string("net_class_default").flatMap { id in
                block.dictionaryMap("net_classes").first { $0.key.lowercased() == id.lowercased() }?.value.string("name")
            }
        }
        let nets = index.sortedNets.map { net -> JSONDictionary in
            var json: JSONDictionary = [
                "id": net.id, "name": net.name,
                "pins": net.pins.map { label(componentID: $0.componentID, refdes: $0.refdes, gateSuffix: $0.gateSuffix, pinName: $0.pinName) }
            ]
            if net.isPower { json["is_power"] = true }
            if net.isPort { json["is_port"] = true }
            if let netClass = net.netClassName, !netClass.isEmpty, netClass != defaultClass { json["net_class"] = netClass }
            if let count = airwires[net.id]?.count, count > 0 { json["airwire_count"] = count }
            return json
        }
        var result: JSONDictionary = ["nets": nets, "component_count": index.components.count, "net_count": index.nets.count]
        if includeUnconnected {
            result["unconnected_pins"] = index.sortedComponents.flatMap { component in
                component.pins.filter { $0.netID == nil }.map {
                    label(componentID: component.id, refdes: component.refdes, gateSuffix: $0.gateSuffix, pinName: $0.pinName)
                }
            }
        }
        return result
    }

    @Sendable private static func bom(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let includeNoPopulate = params.bool("include_no_populate") ?? true
        struct Key: Hashable {
            var mpn: String
            var value: String
            var manufacturer: String
            var package: String
            var description: String
            var datasheet: String
        }
        var groups = [Key: [String]]()
        var noPopulate = [Key: Bool]()
        var excluded = [String]()
        var withoutPart = [String]()
        // Horizon's BOM walks the instances: a sub-block's part is on it once
        // per instance, under that instance's refdes.
        let uses: [HorizontalDesignComponent] = entry.index.instances.isEmpty
            ? entry.index.sortedComponents
            : entry.index.instances.compactMap { instance in
                entry.index.component(id: instance.componentID).map { component in
                    var use = component
                    use.refdes = instance.refdes
                    use.noPopulate = instance.noPopulate
                    return use
                }
            }
        for component in uses {
            guard includeNoPopulate || !component.noPopulate else {
                continue
            }
            // Horizon's BOM is a list of parts: it leaves out a component with
            // none, and a part flagged exclude_bom, set on it or on the part it
            // derives from. This says which it left out.
            if component.partID == nil {
                withoutPart.append(component.refdes)
                continue
            }
            if component.details?.excludeFromBOM == true {
                excluded.append(component.refdes)
                continue
            }
            let details = component.details
            let key = Key(
                mpn: nonEmpty(details?.mpn) ?? nonEmpty(component.partID) ?? "",
                value: nonEmpty(component.value) ?? nonEmpty(details?.value) ?? "",
                manufacturer: nonEmpty(details?.manufacturer) ?? "",
                package: nonEmpty(details?.packageName) ?? "",
                description: nonEmpty(details?.description) ?? "",
                datasheet: nonEmpty(details?.datasheet) ?? ""
            )
            groups[key, default: []].append(component.refdes)
            noPopulate[key] = (noPopulate[key] ?? true) && component.noPopulate
        }
        let rows = groups.map { key, refdes -> JSONDictionary in
            let sorted = refdes.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            return [
                "mpn": key.mpn,
                "value": key.value,
                "manufacturer": key.manufacturer,
                "package": key.package,
                "description": key.description,
                "datasheet": key.datasheet,
                "quantity": sorted.count,
                "refdes": sorted,
                "no_populate": noPopulate[key] ?? false
            ]
        }
        .sorted { lhs, rhs in
            let left = (lhs["refdes"] as? [String])?.first ?? ""
            let right = (rhs["refdes"] as? [String])?.first ?? ""
            return left.localizedStandardCompare(right) == .orderedAscending
        }
        return ["rows": rows, "line_count": rows.count, "component_count": rows.reduce(0) { $0 + (($1["quantity"] as? Int) ?? 0) },
                "excluded": excluded.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
                "without_part": withoutPart.sorted { $0.localizedStandardCompare($1) == .orderedAscending }]
    }

    /// A block — the top one unless `block` is another — as it stands in
    /// the selected source.
    private static func blockJSON(_ entry: HorizontalDispatchProjectEntry, block: HorizontalProjectBlock? = nil) -> JSONDictionary? {
        let top = entry.project.blocks.first(where: \.isTop)
        let filename = (block ?? top)?.blockFilename ?? (block == nil || block?.isTop == true ? entry.project.blockFilename : nil)
        guard let filename, !filename.isEmpty else { return nil }
        let url = entry.project.baseURL.appendingPathComponent(filename)
        return entry.snapshot?.json(at: url) ?? (try? JSONHelper.loadDictionary(from: url))
    }

    /// The block's net classes, by id.
    private static func netClasses(_ entry: HorizontalDispatchProjectEntry) -> [String: String] {
        guard let block = blockJSON(entry) else { return [:] }
        return block.dictionaryMap("net_classes").reduce(into: [String: String]()) {
            $0[$1.key.lowercased()] = $1.value.string("name") ?? ""
        }
    }

    @Sendable private static func boardRules(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        guard let board = entry.project.board else {
            throw HorizontalDispatchError.notFound("The project has no board.")
        }
        let json = try boardJSON(entry)
        let classes = netClasses(entry)
        let kind = params.string("kind")
        // Horizon keys rules by kind, and a kind that can hold more than one
        // ("multi") keys those by uuid underneath while the rest store the rule
        // directly. Flattening both into one list is what lets a caller name a
        // single rule; the body is handed over as the file states it, because
        // twenty kinds have twenty shapes and a normalized form would lose the
        // detail a router or a review actually needs.
        var rules = [JSONDictionary]()
        for (family, value) in json.dictionaryMap("rules") {
            guard kind == nil || kind == family else { continue }
            let isMulti = HorizontalBoardRuleKind(rawValue: family)?.isMulti ?? false
            let items: [(id: String?, rule: JSONDictionary)] = isMulti
                ? value.compactMap { key, item in (item as? JSONDictionary).map { (key, $0) } }
                : [(nil, value)]
            for item in items {
                var entryJSON: JSONDictionary = ["kind": family, "rule": item.rule,
                                                 "enabled": item.rule.bool("enabled") ?? true,
                                                 "order": item.rule.int("order") as Any? as Any]
                entryJSON["id"] = item.id as Any? as Any
                if let match = item.rule.dictionary("match") {
                    let mode = match.string("mode") ?? "all"
                    entryJSON["applies_to"] = mode == "all"
                        ? "every net"
                        : (mode == "net_class" ? "net class \(match.string("net_class").flatMap { classes[$0.lowercased()] } ?? "?")" : mode)
                }
                rules.append(entryJSON)
            }
        }
        rules.sort { ($0.string("kind") ?? "", $0.int("order") ?? 0, $0.string("id") ?? "")
                      < ($1.string("kind") ?? "", $1.int("order") ?? 0, $1.string("id") ?? "") }

        let stackup: [JSONDictionary] = board.stackupLayers.map { layer in
            ["layer": layer.layer, "name": HorizontalBoardLayers.name(for: layer.layer)]
        }
        return [
            "rules": rules,
            "kinds": json.dictionaryMap("rules").keys.sorted(),
            "multi_kinds": HorizontalBoardRuleKind.visibleCases.filter(\.isMulti).map(\.rawValue).sorted(),
            "net_classes": classes.map { ["id": $0.key, "name": $0.value] as JSONDictionary }
                .sorted { ($0.string("name") ?? "") < ($1.string("name") ?? "") },
            "stackup": stackup,
            // What the rules give every pad and via: the solder mask opening
            // is this much outside the copper, and copper inside an opening
            // is what the silkscreen rule calls exposed.
            "parameters_mm": board.ruleParameters.mapValues { HorizontalDispatchJSON.mm(Double($0)) },
            "via_solder_mask_expansion_mm": HorizontalDispatchJSON.mm(board.ruleViaMaskExpansion),
            "note": rules.isEmpty
                ? "This board declares no rules, so nothing here constrains a route. Horizon falls back to its own defaults."
                : "Rules are given as the file states them; check validates them."
        ] as JSONDictionary
    }

    @Sendable private static func boardInfo(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        guard let board = entry.project.board else {
            throw HorizontalDispatchError.notFound("The project has no board.")
        }
        let netsWithAirwires = Set(board.airwires.compactMap { $0.netID?.lowercased() }).count
        let stackup: [JSONDictionary] = board.stackupLayers.map { layer in
            ["layer": layer.layer, "name": HorizontalBoardLayers.name(for: layer.layer)]
        }
        let userLayers: [JSONDictionary] = board.userLayers.map { layer in
            ["layer": layer.id, "name": layer.name]
        }
        var netClasses = [String: Int]()
        for net in entry.index.nets.values {
            netClasses[net.netClassName ?? "", default: 0] += 1
        }
        var counts: JSONDictionary = [:]
        counts["packages"] = board.packages.count
        counts["unplaced"] = board.unplacedObjects.count
        counts["tracks"] = board.tracks.count
        counts["vias"] = board.vias.count
        counts["airwires"] = board.airwires.count
        counts["nets_with_airwires"] = netsWithAirwires
        counts["planes"] = board.planes.count
        counts["polygons"] = board.polygons.count
        counts["holes"] = board.holes.count
        counts["keepouts"] = board.keepouts.count
        counts["dimensions"] = board.dimensions.count
        counts["texts"] = board.texts.count
        var json: JSONDictionary = [:]
        json["file"] = board.url.path
        json["bounds"] = HorizontalDispatchJSON.rect(board.physicalBounds)
        json["stackup"] = stackup
        json["user_layers"] = userLayers
        json["drawing_layers"] = HorizontalDispatchRender.boardDrawingLayers(project: entry.project)
        json["net_classes"] = netClasses
        json["counts"] = counts
        json["airwires"] = airwiresSourceJSON(entry, board: board)
        return json
    }

    // MARK: - Airwires: the dispatch's and the canvas's

    /// Where `counts.airwires` comes from, and for a document open in the app,
    /// what its board canvas draws beside it.
    private static func airwiresSourceJSON(_ entry: HorizontalDispatchProjectEntry, board: HorizontalBoard) -> JSONDictionary {
        var json: JSONDictionary = ["source": "connectivity"]
        guard entry.live != nil || entry.liveCanvas != nil else {
            json["note"] = "counts.airwires is the editor's connectivity pass over the files, the set check reports."
            return json
        }
        json["note"] = "counts.airwires is the editor's connectivity pass over the document's model, the set check "
            + "reports. canvas is what the app's board pane draws from its cached scene, or null when the pane is not up."
        json["canvas"] = canvasAirwires(entry).map { canvasAirwiresJSON($0, reported: board.airwires, index: entry.index) } ?? NSNull()
        return json
    }

    /// The airwires a live entry's board canvas draws, read on the main thread
    /// the live channel answers on, or as a detached read copy took them; nil
    /// for a disk context or a hidden pane.
    private static func canvasAirwires(_ entry: HorizontalDispatchProjectEntry) -> HorizontalDrawnAirwires? {
        if let captured = entry.liveCanvas {
            return captured.drawnAirwires
        }
        guard let live = entry.live, Thread.isMainThread else {
            return nil
        }
        let drawn = HorizontalUnsafeSendableBox<HorizontalDrawnAirwires?>(nil)
        MainActor.assumeIsolated {
            drawn.value = live.drawnAirwires()
        }
        return drawn.value
    }

    /// The canvas's airwires held up against `reported`, the ones check gives,
    /// net by net and segment by segment. The two are worked out separately —
    /// the dispatch runs the editor's connectivity pass over the model, the
    /// canvas draws a scene it caches — so a stale scene shows up here as
    /// differences rather than having to be spotted on screen.
    static func canvasAirwiresJSON(_ drawn: HorizontalDrawnAirwires, reported: [HorizontalSegment],
                                   index: HorizontalDesignIndex) -> JSONDictionary {
        func byNet(_ segments: [HorizontalSegment]) -> [String: Set<String>] {
            var result = [String: Set<String>]()
            for segment in segments {
                // Ends in whole nanometres, in either order: the same airwire
                // drawn either way round is the same airwire.
                let ends = [segment.from, segment.to].map { "\(Int64($0.x.rounded())),\(Int64($0.y.rounded()))" }.sorted()
                result[segment.netID?.lowercased() ?? "", default: []].insert(ends.joined(separator: ";"))
            }
            return result
        }
        let canvas = byNet(drawn.airwires), check = byNet(reported)
        let differences: [JSONDictionary] = Set(canvas.keys).union(check.keys).sorted().compactMap { netID in
            let drawnHere = canvas[netID] ?? [], reportedHere = check[netID] ?? []
            guard drawnHere != reportedHere else {
                return nil
            }
            return ["net": index.net(id: netID)?.name ?? netID, "net_id": netID,
                    "canvas": drawnHere.count, "check": reportedHere.count,
                    "only_canvas": drawnHere.subtracting(reportedHere).count,
                    "only_check": reportedHere.subtracting(drawnHere).count]
        }
        var json: JSONDictionary = ["count": drawn.airwires.count, "nets": canvas.keys.filter { !$0.isEmpty }.count,
                                    "shown": drawn.shown, "matches_check": differences.isEmpty, "differences": differences]
        // The airwire filter's nets: in the scene, and so in the comparison,
        // but left out of what the pane draws.
        let hidden = drawn.hiddenNetIDs.filter { canvas[$0] != nil }.sorted()
        if !hidden.isEmpty {
            json["filtered"] = drawn.airwires.count - drawn.visibleAirwires.count
            json["hidden_nets"] = hidden.map { netID -> JSONDictionary in
                ["net": index.net(id: netID)?.name ?? netID, "net_id": netID, "airwires": canvas[netID]?.count ?? 0]
            }
        }
        return json
    }

    @Sendable private static func recomputeConnectivity(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        try entry.requireRevision(params)
        guard let board = entry.project.board else {
            throw HorizontalDispatchError.notFound("The project has no board.")
        }
        let before: JSONDictionary = [
            "airwires": board.airwires.count,
            "tracks_without_net": board.tracks.filter { $0.netID == nil }.count,
            "vias_without_net": board.vias.filter { $0.netID == nil }.count
        ]
        var resolved = HorizontalBoardConnectivity.recompute(board)
        resolved.regenerateAirwires()
        entry.project.board = resolved
        entry.generation += 1
        entry.invalidateIndex()
        let after: JSONDictionary = [
            "airwires": resolved.airwires.count,
            "tracks_without_net": resolved.tracks.filter { $0.netID == nil }.count,
            "vias_without_net": resolved.vias.filter { $0.netID == nil }.count
        ]
        return ["before": before, "after": after]
    }

    @Sendable private static func applyOperations(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let rawOps = params["ops"] as? [Any] ?? []
        guard !rawOps.isEmpty || HorizontalDispatchMutation.committingByDigestAlone(params, payload: "ops") else {
            throw HorizontalDispatchError.invalidParams(
                "Pass \"ops\", a non-empty array of operations, or commit a dry run by its plan_digest alone.")
        }
        // Names a batch gives what it makes become UUIDs before anything runs.
        let ids = HorizontalProjectIDs(archive: entry.snapshot?.archive)
        let (resolvedOps, handles) = try HorizontalEditHandles.resolve(rawOps, revision: entry.revision, existing: ids.id(matching:))
        let operations = try resolvedOps.enumerated().map { index, raw -> HorizontalEditOperation in
            guard let json = raw as? JSONDictionary else {
                throw HorizontalDispatchError.invalidParams("Operation \(index) is not an object.")
            }
            do {
                return try HorizontalEditOperation(json: json)
            } catch let error as HorizontalDispatchError {
                throw error.inOperation(index, json.string("op") ?? "?")
            }
        }
        let byDigestAlone = HorizontalDispatchMutation.committingByDigestAlone(params, payload: "ops")
        // A decal cached into the project pool changes what a scan of it finds.
        defer {
            if params.bool("dry_run") != true, operations.contains(where: { $0.kind == .placeDecal }) {
                HorizontalPoolLibrary.invalidateCache()
            }
        }
        // unpin_vias judges each via by its own copper, so a pin it takes off
        // in one block instance says nothing of the via laid out like it in
        // another, which may be a conflict it must leave alone.
        let syncs = !operations.contains { $0.kind == .unpinVias }
        return try HorizontalDispatchMutation.execute(session: session, entry: entry, params: params, byDigestAlone: byDigestAlone,
                                                      syncsBlockInstances: syncs) { store in
            if let items = params["pool_items"] as? [JSONDictionary] {
                _ = try writePoolItems(poolTargets(poolItems(items, entry: entry), entry: entry, store: store), to: store)
            }
            let snapshot = HorizontalDispatchSnapshot(archive: store.archive, baseURL: entry.project.baseURL)
            let project = params["pool_items"] == nil ? entry.project : try HorizontalDispatchSession.project(from: snapshot, url: entry.url)
            let editor = try HorizontalProjectEditor(project: project, store: store, snapshot: snapshot,
                                                     block: params.string("block"))
            do {
                try editor.apply(operations)
            } catch let error as HorizontalDispatchError {
                throw HorizontalEditHandles.explain(error, handles: handles, changes: editor.changes)
            }
            _ = try editor.write()
            let normalized = zip(operations, editor.changes).map { operation, change -> JSONDictionary in
                var json = editor.withReusedIDs(operation.params)
                if operation.kind == .ensureComponent { json["id"] = change["component"] }
                if operation.kind == .ensureNet { json["id"] = change["net"] }
                if operation.kind == .drawNetLine { json["id"] = change["net_line"] }
                if operation.kind == .placeJunction { json["id"] = change["junction"] }
                if operation.kind == .placeDecal { json["id"] = change["id"] }
                return json
            }
            var result: JSONDictionary = ["applied": editor.changes.count, "changes": editor.changes, "normalized_ops": normalized,
                                          "block": editor.blockID, "is_top_block": editor.isTopBlock,
                                          "undo_name": undoName(operations, changes: editor.changes)]
            // A name given to a junction placed where one already stood stands
            // for that junction.
            var named = handles
            var reused = [String]()
            for (name, id) in handles {
                if let existing = editor.reusedIDs[id.lowercased()] { named[name] = existing; reused.append(name) }
            }
            if !named.isEmpty { result["handles"] = named }
            if !reused.isEmpty { result["reused_handles"] = reused.sorted() }
            let warnings = editor.warnings()
            if !warnings.isEmpty { result["warnings"] = warnings }
            return result
        }
    }

    /// What the app's Edit menu calls a batch: its op, or its kinds of op,
    /// as Horizon titles its own tools ("Set Pin Alternate (31 pins)").
    static func undoName(_ operations: [HorizontalEditOperation], changes: [JSONDictionary]) -> String {
        func title(_ kind: HorizontalEditOperationKind) -> String {
            kind.rawValue.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
        var kinds = [HorizontalEditOperationKind]()
        for operation in operations where !kinds.contains(operation.kind) { kinds.append(operation.kind) }
        guard let first = kinds.first else { return "Apply Edits" }
        if kinds.count == 1 {
            if operations.count > 1 { return "\(title(first)) ×\(operations.count)" }
            // Pins asked for what they already had are not part of the step.
            if let pins = changes.first?["pins"] as? [Any] {
                let changed = pins.filter { ($0 as? JSONDictionary)?.bool("unchanged") != true }.count
                if changed > 1 { return "\(title(first)) (\(changed) pins)" }
            }
            return title(first)
        }
        let named = kinds.prefix(3).map(title).joined(separator: ", ")
        return "\(named)\(kinds.count > 3 ? " and \(kinds.count - 3) more" : "") (\(operations.count) edits)"
    }

    private static func liveDocument(_ entry: HorizontalDispatchProjectEntry) throws -> HorizontalLiveDocument {
        guard let live = entry.live else {
            throw HorizontalDispatchError.invalidParams("Handle \(entry.handle) is not a document open in Horizontal.")
        }
        guard Thread.isMainThread else {
            throw HorizontalDispatchError.failed("Live documents are only reachable through the app's live channel.")
        }
        return live
    }

    @Sendable private static func liveState(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        guard Thread.isMainThread else {
            throw HorizontalDispatchError.failed("live_state is only answered by the app's live channel.")
        }
        let output = HorizontalUnsafeSendableBox<[JSONDictionary]>([])
        MainActor.assumeIsolated {
            session.syncLiveEntries()
            output.value = session.openEntries.compactMap { entry -> JSONDictionary? in
                guard let live = entry.live else {
                    return nil
                }
                var json = projectSummary(entry)
                json["live"] = true
                json["read_only"] = live.isReadOnly()
                json["selection"] = selectionJSON(live.selection(), entry: entry)
                return json
            }
        }
        return output.value
    }

    @Sendable private static func liveSelection(_ session: HorizontalDispatchSession, _ params: JSONDictionary, highlight: Bool) throws -> Any {
        let entry = try session.entry(for: params)
        let live = try liveDocument(entry)
        let index = entry.index
        var componentIDs = Set<String>()
        for refdes in (params["components"] as? [Any])?.map({ "\($0)" }) ?? [] {
            let component = try HorizontalDispatchValidation.component(refdes, index: index)
            componentIDs.insert(component.id)
            // An instance's package is its flat uuid; its symbol, the block's component's.
            if let template = component.instanceOf { componentIDs.insert(template) }
        }
        var netIDs = Set<String>()
        for name in (params["nets"] as? [Any])?.map({ "\($0)" }) ?? [] {
            let net = try HorizontalDispatchValidation.net(name, index: index)
            netIDs.insert(net.id)
        }
        let input = HorizontalUnsafeSendableBox(entry)
        let output = HorizontalUnsafeSendableBox<JSONDictionary>([:])
        MainActor.assumeIsolated {
            if highlight {
                live.setHighlight(netIDs, componentIDs)
            } else {
                live.setSelection(netIDs, componentIDs)
            }
            output.value = selectionJSON(live.selection(), entry: input.value)
        }
        return output.value
    }

    /// The view verb for magnification: closer or further, keeping the centre.
    @Sendable private static func zoomBy(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let live = try liveDocument(entry)
        let factor = params.double("factor") ?? 2
        guard factor.isFinite, factor >= 0 else {
            throw HorizontalDispatchError.invalidParams("factor must be a number: 2 is twice as close, 0.5 twice as far, 0 fits everything.")
        }
        var pane: HorizontalPane?
        if let name = params.string("pane") {
            guard let known = HorizontalPane(rawValue: name) ?? HorizontalPane.allCases.first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) else {
                throw HorizontalDispatchError.invalidParams("No pane \(name). Panes: \(HorizontalPane.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            pane = known
        }
        let box = HorizontalUnsafeSendableBox((pane, factor))
        MainActor.assumeIsolated {
            live.zoomBy(box.value.0, box.value.1)
        }
        return ["factor": factor, "pane": pane?.rawValue as Any]
    }

    /// The view verb for layers: which of the board's layer views is up.
    @Sendable private static func showLayers(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let live = try liveDocument(entry)
        let known = HorizontalBoardLayerPreset.allCases.map(\.rawValue).joined(separator: ", ")
        guard let name = params.string("preset") else {
            throw HorizontalDispatchError.invalidParams("show_layers needs \"preset\": one of \(known).")
        }
        guard let preset = HorizontalBoardLayerPreset(rawValue: name.lowercased()) else {
            throw HorizontalDispatchError.invalidParams("No layer preset \(name). Presets: \(known).")
        }
        let box = HorizontalUnsafeSendableBox(preset)
        MainActor.assumeIsolated {
            live.setLayerPreset(box.value)
        }
        return ["preset": preset.rawValue]
    }

    /// The view verb for sheets: `zoom_to` swaps sheets on the way to a
    /// component, `show_sheet` swaps them because the caller asked to see one.
    @Sendable private static func showSheet(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let live = try liveDocument(entry)
        guard let sheet = try HorizontalDispatchValidation.sheet(params, index: entry.index) else {
            throw HorizontalDispatchError.invalidParams("show_sheet needs a sheet: \"sheet\" (index), \"name\" or \"sheet_id\".")
        }
        let box = HorizontalUnsafeSendableBox(sheet)
        MainActor.assumeIsolated {
            live.showSheet(box.value.blockID, box.value.id)
        }
        return sheetJSON(sheet)
    }

    @Sendable private static func showPanes(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let live = try liveDocument(entry)
        let known = HorizontalPane.allCases.map(\.rawValue).joined(separator: ", ")
        guard let requested = params["panes"] as? [Any], !requested.isEmpty else {
            throw HorizontalDispatchError.invalidParams("show_panes needs \"panes\": one or more of \(known).")
        }
        var panes = Set<HorizontalPane>()
        for value in requested {
            let name = "\(value)"
            let match = HorizontalPane.allCases.first {
                $0.rawValue.caseInsensitiveCompare(name) == .orderedSame
                    || $0.title.caseInsensitiveCompare(name) == .orderedSame
            }
            guard let pane = match else {
                throw HorizontalDispatchError.invalidParams("No pane \(name). Panes: \(known).")
            }
            panes.insert(pane)
        }
        let input = HorizontalUnsafeSendableBox(entry)
        let output = HorizontalUnsafeSendableBox<JSONDictionary>([:])
        MainActor.assumeIsolated {
            live.setPanes(panes)
            output.value = selectionJSON(live.selection(), entry: input.value)
        }
        return output.value
    }

    private static func selectionJSON(_ selection: HorizontalLiveSelection, entry: HorizontalDispatchProjectEntry) -> JSONDictionary {
        let index = entry.index
        func names(ofNets ids: Set<String>) -> [String] {
            ids.map { index.net(id: $0)?.name ?? $0 }.sorted()
        }
        func refdes(of ids: Set<String>) -> [String] {
            ids.map { index.component(id: $0)?.refdes ?? $0 }.sorted()
        }
        return [
            "components": refdes(of: selection.componentIDs),
            "nets": names(ofNets: selection.netIDs),
            "component_ids": selection.componentIDs.sorted(),
            "net_ids": selection.netIDs.sorted(),
            "highlighted_component_ids": selection.highlightedComponentIDs.sorted(),
            "highlighted_net_ids": selection.highlightedNetIDs.sorted(),
            "highlighted_components": refdes(of: selection.highlightedComponentIDs),
            "highlighted_nets": names(ofNets: selection.highlightedNetIDs),
            "panes": selection.panes.sorted()
        ]
    }

    @Sendable private static func export(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        guard let names = params["sections"] as? [String], !names.isEmpty else {
            throw HorizontalDispatchError.invalidParams("Pass \"sections\", an array of section names.")
        }
        let sections = try names.map(exportSection)
        var settings = HorizontalExportSettings(project: entry.project)
        if let directory = params.string("target_directory"), !directory.isEmpty {
            settings.targetDirectory = directory
        }
        applyExportOptions(params["options"] as? JSONDictionary, to: &settings)
        let targetURL = try HorizontalExportSettings.exportTargetDirectory(for: entry.project, requestedPath: settings.targetDirectory)
        settings.targetDirectory = targetURL.path
        try requireWritable(targetURL)
        // Planes the window's Clear All Planes emptied are poured for the
        // export, as the app's own Export All pours them.
        let source = HorizontalExportPreflight.pouringClearedPlanes(in: try entry.snapshot?.materializedProject() ?? entry.project)
        let status = HorizontalExportBackend.export(sections: sections, settings: settings, project: source)
        // The record the app's own Export All leaves, so that closing the
        // project there knows these files (`HorizontalExportRecord`). The
        // sections written join whatever the folder's record held.
        var recordFailure: String?
        if let archive = entry.snapshot?.archive {
            do {
                try HorizontalExportRecord.record(
                    status,
                    design: HorizontalExportDesignFingerprint(archive: archive, project: entry.project),
                    in: targetURL,
                    replacing: false
                )
            } catch {
                recordFailure = error.localizedDescription
            }
        }
        // The record is the app's, not an export: `files` leaves it out.
        let files = (try? FileManager.default.contentsOfDirectory(atPath: targetURL.path))?
            .filter { $0 != HorizontalExportRecord.filename }.sorted() ?? []
        var reply: JSONDictionary = [
            "status": exportStatusName(status.kind),
            "message": status.message,
            "target_directory": targetURL.path,
            "files": files
        ]
        if let recordFailure {
            reply["record_error"] = "The export's record (\(HorizontalExportRecord.filename)) could not be written: \(recordFailure)"
        }
        // What `check` finds in the design the files were made from, counted
        // as it counts them: the files are written either way, and a client
        // about to send them on is told without having to ask.
        if status.kind == .success {
            let report = HorizontalDispatchChecks.run(entry: entry)
            let counts = report["counts"] as? [String: Int] ?? [:]
            let errors = counts["error"] ?? 0, warnings = counts["warning"] ?? 0
            reply["checks"] = ["ok": errors == 0, "counts": counts] as JSONDictionary
            if errors + warnings > 0 {
                let found = [errors > 0 ? "\(errors) error\(errors == 1 ? "" : "s")" : nil,
                             warnings > 0 ? "\(warnings) warning\(warnings == 1 ? "" : "s")" : nil].compactMap { $0 }
                reply["note"] = "check finds \(found.joined(separator: " and ")) in this design. The files are written all the same; check lists what it found."
            }
        }
        return reply
    }

    /// Fails, as a typed error, when this process can't write to `url`.
    ///
    /// A sandboxed app can only write where it has been given access, and
    /// the exporters would report that as a status of "error" with Cocoa's
    /// wording, after trying. Checked first, it comes back as
    /// PERMISSION_DENIED, which a client can act on: the MCP server then
    /// exports from the project's files through its own worker.
    static func requireWritable(_ url: URL) throws {
        let probe = url.appendingPathComponent(".horizontal-export-probe-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data().write(to: probe)
            try? FileManager.default.removeItem(at: probe)
        } catch {
            let nsError = error as NSError
            let posix = (nsError.userInfo[NSUnderlyingErrorKey] as? NSError).flatMap { $0.domain == NSPOSIXErrorDomain ? $0.code : nil }
                ?? (nsError.domain == NSPOSIXErrorDomain ? nsError.code : nil)
            let denied = [CocoaError.fileWriteNoPermission.rawValue, CocoaError.fileReadNoPermission.rawValue].contains(nsError.code)
                && nsError.domain == NSCocoaErrorDomain
                || [Int(EPERM), Int(EACCES), Int(EROFS)].contains(posix ?? 0)
            guard denied else { throw error }
            let sandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
            let message = sandboxed
                ? "Horizontal is sandboxed and has not been given access to \(url.path), so it cannot export there. "
                    + "Leave target_directory out to use the export folder beside the project, or pick a folder Horizontal can write."
                : "This process cannot write to \(url.path) (\(nsError.localizedDescription)), so it cannot export there."
            throw HorizontalDispatchError(
                code: .permissionDenied,
                message: message,
                details: ["target_directory": url.path, "sandboxed": sandboxed, "reason": nsError.localizedDescription]
            )
        }
    }

    @Sendable private static func renderSheet(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let selected = try HorizontalDispatchValidation.sheet(params, index: entry.index, defaultFirst: true)
        let project = try entry.snapshot?.materializedProject() ?? entry.project
        let (image, sheet, page) = try HorizontalDispatchRender.renderSheet(
            project: project,
            sheetIndex: nil,
            sheetName: nil,
            sheetID: selected?.id,
            blockID: selected?.blockID,
            instance: params.string("instance"),
            region: try regionParam(params),
            dpi: params.double("dpi") ?? 150,
            maxPixels: params.int("max_pixels") ?? 4096
        )
        var result = imageJSON(image, outputPath: params.string("output_path"))
        result["sheet"] = ["index": sheet.index, "name": sheet.name, "id": sheet.id]
        if let page {
            // Its number in the schematic PDF, and the instance it is drawn for.
            result["page"] = page.number
            if !page.refdesPath.isEmpty { result["instance"] = page.refdesPath.joined(separator: "/") }
        } else if selected?.isTopBlock == false {
            result["note"] = "No instance uses this block, so its sheet is drawn as the block holds it; it is no page of the PDF."
        }
        return result
    }

    @Sendable private static func renderBoard(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let layers = params["layers"] as? [String]
        var annotations = HorizontalRenderAnnotations(gridMM: params.double("grid_mm"), region: try regionParam(params))
        if let gridMM = annotations.gridMM, gridMM <= 0 { throw HorizontalDispatchError.invalidParams("grid_mm is more than 0.") }
        if let ids = params["highlight"] as? [String], !ids.isEmpty {
            let wanted = Set(ids.map { $0.lowercased() })
            annotations.highlight = try HorizontalDispatchBoardGeometry.items(entry).items.filter { wanted.contains($0.id.lowercased()) }.map(\.shape)
            guard !annotations.highlight.isEmpty else {
                throw HorizontalDispatchError.notFound("highlight names no track, via, pad, plane or hole on the board; the ids are the ones list_tracks, list_vias and items_near give.")
            }
        }
        for (index, candidate) in (params["overlay"] as? [JSONDictionary] ?? []).enumerated() {
            func point(_ json: JSONDictionary) -> HorizontalPoint? {
                guard let x = json.double("x_mm"), let y = json.double("y_mm") else { return nil }
                return HorizontalPoint(x: x * 1_000_000, y: y * 1_000_000)
            }
            if let via = candidate.dictionary("via"), let at = point(via) {
                annotations.overlay.append(.disc(at, radius: (via.double("diameter_mm") ?? 0.5) * 500_000))
            } else if let track = candidate.dictionary("track"), let raw = track["points_mm"] as? [[Any]] {
                let points = raw.compactMap { pair -> HorizontalPoint? in
                    guard pair.count == 2, let x = (pair[0] as? NSNumber)?.doubleValue, let y = (pair[1] as? NSNumber)?.doubleValue else { return nil }
                    return HorizontalPoint(x: x * 1_000_000, y: y * 1_000_000)
                }
                annotations.overlay.append(.path(points, halfWidth: (track.double("width_mm") ?? 0.2) * 500_000))
            } else if let box = candidate["box_mm"] as? [Any], box.count == 4 {
                let n = box.compactMap { ($0 as? NSNumber)?.doubleValue }.map { $0 * 1_000_000 }
                guard n.count == 4 else { throw HorizontalDispatchError.invalidParams("overlay[\(index)].box_mm is [min_x, min_y, max_x, max_y].") }
                annotations.overlay.append(.path([HorizontalPoint(x: n[0], y: n[1]), HorizontalPoint(x: n[2], y: n[1]), HorizontalPoint(x: n[2], y: n[3]),
                                                  HorizontalPoint(x: n[0], y: n[3]), HorizontalPoint(x: n[0], y: n[1])], halfWidth: 0))
            } else {
                throw HorizontalDispatchError.invalidParams(
                    "overlay[\(index)] is {\"via\": {x_mm, y_mm, diameter_mm}}, {\"track\": {points_mm, width_mm}} or {\"box_mm\": [min_x, min_y, max_x, max_y]}.")
            }
        }
        let image = try HorizontalDispatchRender.renderBoard(
            project: try entry.snapshot?.materializedProject() ?? entry.project,
            layerNames: layers,
            layerIDs: params["layer_ids"] as? [Int],
            mirrored: params.bool("mirrored") ?? false,
            region: try regionParam(params),
            annotations: annotations,
            dpi: params.double("dpi") ?? 150,
            maxPixels: params.int("max_pixels") ?? 4096
        )
        return imageJSON(image, outputPath: params.string("output_path"))
    }

    /// `region` as {min_x_mm, min_y_mm, max_x_mm, max_y_mm}, in nanometres.
    private static func regionParam(_ params: JSONDictionary) throws -> HorizontalRect? {
        guard let region = params.dictionary("region") else {
            return nil
        }
        guard let minX = region.double("min_x_mm"), let minY = region.double("min_y_mm"),
              let maxX = region.double("max_x_mm"), let maxY = region.double("max_y_mm"), maxX > minX, maxY > minY else {
            throw HorizontalDispatchError.invalidParams("region needs min_x_mm, min_y_mm, max_x_mm, max_y_mm with max above min.")
        }
        let scale: Double = 1_000_000
        let low = HorizontalPoint(x: minX * scale, y: minY * scale)
        let high = HorizontalPoint(x: maxX * scale, y: maxY * scale)
        return HorizontalRect(points: [low, high])
    }

    private static func pane(_ params: JSONDictionary, default defaultPane: HorizontalPane) throws -> HorizontalPane {
        guard let name = params.string("pane") else {
            return defaultPane
        }
        switch name.lowercased() {
        case "board": return .board
        case "schematic": return .schematic
        default: throw HorizontalDispatchError.invalidParams("pane must be board, schematic, or all.")
        }
    }

    typealias ZoomTarget = (rect: HorizontalRect, pane: HorizontalPane, sheetID: String?, blockID: String?, label: String, side: HorizontalBoardSide?)
    private typealias ZoomPiece = (rect: HorizontalRect, sheetID: String?, blockID: String?, label: String, side: HorizontalBoardSide?)

    /// The rectangle the request's components and nets occupy in a pane, for
    /// zoom-to: one thing (`refdes`, `net`) or several (`components`, `nets`),
    /// framed together. On the schematic several things may sit on different
    /// sheets, so the sheet holding the most of them is the one framed. A
    /// thing the pane cannot show is skipped when another can be; only when
    /// none can is the first reason thrown.
    private static func targetRect(_ params: JSONDictionary, entry: HorizontalDispatchProjectEntry, pane override: HorizontalPane?) throws -> ZoomTarget {
        let index = entry.index
        let margin = (params.double("margin_mm") ?? 3) * 1_000_000
        let refdesList = (params["components"] as? [Any])?.map { "\($0)" } ?? params.string("refdes").map { [$0] } ?? []
        let netList = (params["nets"] as? [Any])?.map { "\($0)" } ?? params.string("net").map { [$0] } ?? []
        guard !refdesList.isEmpty || !netList.isEmpty else {
            throw HorizontalDispatchError.invalidParams("Pass \"refdes\" or \"net\", or \"components\" and \"nets\".")
        }
        let wanted: HorizontalPane
        if let override {
            wanted = override
        } else if let first = refdesList.first {
            let component = try HorizontalDispatchValidation.component(first, index: index)
            wanted = try pane(params, default: component.boardPlacement != nil ? .board : .schematic)
        } else {
            wanted = try pane(params, default: .board)
        }
        var pieces: [ZoomPiece] = []
        var firstError: Error?
        for refdes in refdesList {
            do {
                pieces.append(try componentPiece(refdes, in: wanted, entry: entry, margin: margin))
            } catch {
                firstError = firstError ?? error
            }
        }
        for name in netList {
            do {
                pieces.append(try netPiece(name, in: wanted, entry: entry, margin: margin))
            } catch {
                firstError = firstError ?? error
            }
        }
        guard !pieces.isEmpty else {
            throw firstError ?? HorizontalDispatchError.notFound("Nothing to frame.")
        }
        if wanted == .schematic {
            let groups = Dictionary(grouping: pieces) { "\($0.blockID ?? "")/\($0.sheetID ?? "")" }
            if let best = groups.max(by: { $0.value.count == $1.value.count ? $0.key > $1.key : $0.value.count < $1.value.count }) {
                pieces = best.value
            }
        }
        var rect = pieces[0].rect
        for piece in pieces.dropFirst() {
            rect = HorizontalRect(points: [
                HorizontalPoint(x: min(rect.minX, piece.rect.minX), y: min(rect.minY, piece.rect.minY)),
                HorizontalPoint(x: max(rect.maxX, piece.rect.maxX), y: max(rect.maxY, piece.rect.maxY)),
            ])
        }
        let sides = Set(pieces.compactMap(\.side))
        return (rect, wanted, pieces[0].sheetID, pieces[0].blockID, pieces.map(\.label).joined(separator: ", "),
                sides.count == 1 ? sides.first : nil)
    }

    private static func componentPiece(_ refdes: String, in wanted: HorizontalPane, entry: HorizontalDispatchProjectEntry, margin: Double) throws -> ZoomPiece {
        let index = entry.index
        let component = try HorizontalDispatchValidation.component(refdes, index: index)
        if wanted == .board {
            guard let placement = component.boardPlacement, let board = entry.project.board else {
                throw HorizontalDispatchError.notFound("\(component.refdes) is not placed on the board.")
            }
            // The package's pads on the board, or a box around its origin.
            let packageID: String? = board.packages.first { $0.componentID?.lowercased() == component.id }?.id.lowercased()
            var points: [HorizontalPoint] = []
            if let packageID {
                let prefix = packageID + "/"
                for pad in board.packagePads where pad.id.lowercased().hasPrefix(prefix) {
                    points.append(contentsOf: pad.vertices)
                }
            }
            if points.isEmpty {
                points = [placement.position]
            }
            var rect = HorizontalRect(points: points)
            if rect.isEmpty {
                rect = HorizontalRect(center: placement.position, size: 2_000_000)
            }
            return (expand(rect, by: margin), nil, nil, component.refdes, placement.bottom ? .bottom : .top)
        }
        guard let symbol = component.symbolPlacements.first else {
            throw HorizontalDispatchError.notFound("\(component.refdes) has no symbol on any sheet.")
        }
        let rect = HorizontalRect(center: symbol.position, size: 20_000_000)
        return (expand(rect, by: margin), symbol.sheetID, symbol.blockID, component.refdes, nil)
    }

    private static func netPiece(_ netName: String, in wanted: HorizontalPane, entry: HorizontalDispatchProjectEntry, margin: Double) throws -> ZoomPiece {
        let index = entry.index
        let net = try HorizontalDispatchValidation.net(netName, index: index)
        if wanted == .board, let board = entry.project.board {
            var points: [HorizontalPoint] = []
            for pad in board.packagePads where pad.netID?.lowercased() == net.id {
                points.append(contentsOf: pad.vertices)
            }
            for segment in board.tracks where segment.netID?.lowercased() == net.id {
                points.append(segment.from)
                points.append(segment.to)
            }
            for segment in board.airwires where segment.netID?.lowercased() == net.id {
                points.append(segment.from)
                points.append(segment.to)
            }
            guard let first = points.first else {
                throw HorizontalDispatchError.notFound("\(net.name) has nothing on the board.")
            }
            var rect = HorizontalRect(points: points)
            if rect.isEmpty {
                rect = HorizontalRect(center: first, size: 2_000_000)
            }
            return (expand(rect, by: margin), nil, nil, net.name, nil)
        }
        // Schematic: the sheet holding the most of the net's pins.
        var bySheet = [String: [HorizontalPoint]]()
        for pin in net.pins {
            guard let component = index.component(id: pin.componentID) else {
                continue
            }
            for placement in component.symbolPlacements {
                bySheet["\(placement.blockID ?? "")/\(placement.sheetID)", default: []].append(placement.position)
            }
        }
        guard let best = bySheet.sorted(by: { $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count }).first, let first = best.value.first else {
            throw HorizontalDispatchError.notFound("\(net.name) has no symbols on any sheet.")
        }
        let sheet = index.sheets.first { "\($0.blockID ?? "")/\($0.id)" == best.key }
        var rect = HorizontalRect(points: best.value)
        if rect.isEmpty {
            rect = HorizontalRect(center: first, size: 20_000_000)
        }
        return (expand(rect, by: margin + 10_000_000), sheet?.id, sheet?.blockID, net.name, nil)
    }

    private static func expand(_ rect: HorizontalRect, by margin: Double) -> HorizontalRect {
        let low = HorizontalPoint(x: rect.minX - margin, y: rect.minY - margin)
        let high = HorizontalPoint(x: rect.maxX + margin, y: rect.maxY + margin)
        return HorizontalRect(points: [low, high])
    }

    @Sendable private static func zoomTo(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let live = try liveDocument(entry)
        if let wanted = params.string("pane")?.lowercased(), wanted == "all" || wanted == "visible" {
            return try zoomToVisiblePanes(params, entry: entry, live: live)
        }
        return frame(try targetRect(params, entry: entry, pane: nil), live: live)
    }

    /// Frames the target in every pane that is showing and can show it — the
    /// schematic on its sheet, the board, and the 3D view on the board's
    /// rectangle — or, when none of the showing panes can, in the one pane the
    /// default rule picks, revealing it. This is what a person means by "zoom
    /// to C50" with more than one view open.
    private static func zoomToVisiblePanes(_ params: JSONDictionary, entry: HorizontalDispatchProjectEntry, live: HorizontalLiveDocument) throws -> Any {
        let visible = HorizontalUnsafeSendableBox<Set<HorizontalPane>>([])
        MainActor.assumeIsolated {
            visible.value = Set(live.selection().panes.compactMap(HorizontalPane.init(rawValue:)))
        }
        var framed: [JSONDictionary] = []
        var label = ""
        var boardRect: HorizontalRect?
        for pane in [HorizontalPane.schematic, .board] where visible.value.contains(pane) {
            guard let target = try? targetRect(params, entry: entry, pane: pane) else {
                continue
            }
            framed.append(frame(target, live: live))
            label = target.label
            if pane == .board {
                boardRect = target.rect
            }
        }
        if visible.value.contains(.threeD) {
            if boardRect == nil, let target = try? targetRect(params, entry: entry, pane: .board) {
                boardRect = target.rect
                label = target.label
            }
            if let boardRect {
                let box = HorizontalUnsafeSendableBox(boardRect)
                MainActor.assumeIsolated {
                    live.frame(.threeD, box.value)
                }
                framed.append(["pane": HorizontalPane.threeD.rawValue, "region": HorizontalDispatchJSON.rect(boardRect)])
            }
        }
        if framed.isEmpty {
            // Nothing showing can show it; the default rule says where it is,
            // and throws the real reason when it is nowhere. The "all" it was
            // asked with is not a pane that rule knows.
            var plain = params
            plain["pane"] = nil
            let target = try targetRect(plain, entry: entry, pane: nil)
            framed.append(frame(target, live: live))
            label = target.label
        }
        var result: JSONDictionary = ["target": label, "panes": framed.compactMap { $0["pane"] as? String }, "framed": framed]
        result["pane"] = framed.first?["pane"]
        if framed.contains(where: { $0["sheet_changed"] as? Bool == true }) {
            result["sheet_changed"] = true
        }
        return result
    }

    /// Frames one target in its pane, showing another sheet first when the
    /// schematic is on one.
    private static func frame(_ target: ZoomTarget, live: HorizontalLiveDocument) -> JSONDictionary {
        let input = HorizontalUnsafeSendableBox(target)
        let output = HorizontalUnsafeSendableBox<JSONDictionary>([:])
        MainActor.assumeIsolated {
            let target = input.value
            let paneName: String = target.pane == .board ? "board" : "schematic"
            var result: JSONDictionary = [:]
            result["target"] = target.label
            result["pane"] = paneName
            result["region"] = HorizontalDispatchJSON.rect(target.rect)
            if target.pane == .schematic, let sheetID = target.sheetID, live.currentSheet() != sheetID {
                // Showing another sheet swaps the canvas; frame once it is up.
                live.showSheet(target.blockID, sheetID)
                result["sheet_changed"] = true
                let rect = target.rect
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250))
                    live.frame(.schematic, rect)
                }
            } else {
                if target.pane == .board, let side = target.side {
                    // A part on the far side of the board is behind the view;
                    // a sided view turns over to it first.
                    live.showBoardSide(side)
                    result["side"] = side.rawValue
                }
                live.frame(target.pane, target.rect)
            }
            output.value = result
        }
        return output.value
    }

    @Sendable private static func renderViewport(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let live = try liveDocument(entry)
        let wanted = try pane(params, default: .board)
        let state = HorizontalUnsafeSendableBox<(HorizontalRect?, String?)>((nil, nil))
        MainActor.assumeIsolated {
            state.value = (live.visibleBounds(wanted), live.currentSheet())
        }
        guard let view = state.value.0, !view.isEmpty else {
            throw HorizontalDispatchError.notFound("The \(wanted == .board ? "board" : "schematic") pane is not showing anything.")
        }
        // A fitted pane spends most of its pixels on margins, notes and
        // dimension lines, so a part of what it shows can be asked for. It is
        // drawn as large as the whole would have been, so in more detail.
        let region: HorizontalRect
        var dpi = params.double("dpi") ?? 150
        if let asked = try regionParam(params) {
            let minX = max(asked.minX, view.minX), maxX = min(asked.maxX, view.maxX)
            let minY = max(asked.minY, view.minY), maxY = min(asked.maxY, view.maxY)
            guard maxX > minX, maxY > minY else {
                throw HorizontalDispatchError.invalidParams("region is outside what the pane shows (\(HorizontalDispatchJSON.rect(view))).")
            }
            region = HorizontalRect(points: [HorizontalPoint(x: minX, y: minY), HorizontalPoint(x: maxX, y: maxY)])
            dpi *= max(view.maxX - view.minX, view.maxY - view.minY) / max(maxX - minX, maxY - minY)
        } else {
            region = view
        }
        let maxPixels = params.int("max_pixels") ?? 4096
        let project = try entry.snapshot?.materializedProject() ?? entry.project
        var result: JSONDictionary
        if wanted == .board {
            // The exporter draws no airwires, so they go on top: the ones the
            // canvas draws when it says, else the ones check reports, and the
            // reply says which, and how the two compare.
            let reported = entry.project.board?.airwires ?? []
            let drawn = canvasAirwires(entry)
            // The canvas's less the nets its airwire filter hides, as it draws them.
            let airwires = drawn?.visibleAirwires ?? reported
            // As the pane does: with its Connections switch off, none, unless
            // they are asked for.
            let drawsAirwires = params.bool("airwires") ?? (drawn?.shown ?? true)
            let image = try HorizontalDispatchRender.renderBoard(project: project, layerNames: nil, mirrored: false, region: region,
                                                                 airwires: drawsAirwires ? airwires : nil, dpi: dpi, maxPixels: maxPixels)
            result = imageJSON(image, outputPath: params.string("output_path"))
            var airwiresJSON: JSONDictionary = drawn.map { canvasAirwiresJSON($0, reported: reported, index: entry.index) }
                ?? ["count": reported.count, "nets": Set(reported.compactMap { $0.netID?.lowercased() }).count]
            airwiresJSON["source"] = drawn == nil ? "connectivity" : "canvas"
            airwiresJSON["drawn"] = drawsAirwires
            // By the bounds rather than HorizontalRect.intersects, which counts
            // a straight horizontal or vertical one's flat box as empty.
            airwiresJSON["in_view"] = airwires.filter { airwire in
                min(airwire.from.x, airwire.to.x) <= region.maxX && max(airwire.from.x, airwire.to.x) >= region.minX
                    && min(airwire.from.y, airwire.to.y) <= region.maxY && max(airwire.from.y, airwire.to.y) >= region.minY
            }.count
            if drawn == nil {
                airwiresJSON["note"] = "The board canvas gave no airwires, so these are the ones check reports."
            } else if let hiddenCount = airwiresJSON["filtered"] as? Int, drawn?.shown != false {
                airwiresJSON["note"] = "The pane's airwire filter hides \(hiddenCount) of them (hidden_nets), "
                    + "so neither the canvas nor the render draws those; check still reports every one."
            } else if drawn?.shown == false {
                airwiresJSON["note"] = drawsAirwires
                    ? "The pane's Connections switch is off, so the canvas draws none of these on screen; "
                        + "the render shows what it would draw, as asked."
                    : "The pane's Connections switch is off, so neither the canvas nor the render draws these; "
                        + "airwires: true draws them anyway."
            }
            result["airwires"] = airwiresJSON
        } else {
            let (image, sheet, _) = try HorizontalDispatchRender.renderSheet(project: project, sheetIndex: nil, sheetName: nil, sheetID: state.value.1, region: region, dpi: dpi, maxPixels: maxPixels)
            result = imageJSON(image, outputPath: params.string("output_path"))
            result["sheet"] = ["index": sheet.index, "name": sheet.name, "id": sheet.id]
        }
        result["region"] = HorizontalDispatchJSON.rect(region)
        result["view"] = HorizontalDispatchJSON.rect(view)
        // dpi is the exporter's page's, which is scaled to fit the board, so
        // this is the figure that says how much detail the picture holds.
        if let width = result["width"] as? Int, region.maxX > region.minX {
            result["px_per_mm"] = (Double(width) / ((region.maxX - region.minX) / 1_000_000) * 100).rounded() / 100
        }
        result["pane"] = wanted == .board ? "board" : "schematic"
        return result
    }

    @Sendable private static func listGroups(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let index = entry.index
        var members = [String: [JSONDictionary]]()
        for component in index.sortedComponents {
            guard let group = component.group, group != HorizontalProjectEditor.nullUUID else {
                continue
            }
            members[group, default: []].append([
                "refdes": component.refdes,
                "component": component.id,
                "tag": index.tagName(component.tag) ?? "",
                "tag_id": component.tag ?? "",
                "placed": component.boardPlacement != nil,
                "part_id": component.partID ?? ""
            ])
        }
        var groups: [JSONDictionary] = []
        for (id, list) in members {
            let sortedMembers: [JSONDictionary] = list.sorted { lhs, rhs in
                let left = lhs["tag"] as? String ?? ""
                let right = rhs["tag"] as? String ?? ""
                return left.localizedStandardCompare(right) == .orderedAscending
            }
            let placedCount: Int = list.filter { ($0["placed"] as? Bool) == true }.count
            var json: JSONDictionary = [:]
            json["id"] = id
            json["name"] = index.groupName(id) ?? String(id.prefix(8))
            json["members"] = sortedMembers
            json["placed_count"] = placedCount
            groups.append(json)
        }
        return groups.sorted { lhs, rhs in
            let left = lhs["name"] as? String ?? ""
            let right = rhs["name"] as? String ?? ""
            return left.localizedStandardCompare(right) == .orderedAscending
        }
    }

    // MARK: - JSON shapes

    static func projectSummary(_ entry: HorizontalDispatchProjectEntry) -> JSONDictionary {
        let project = entry.project
        let index = entry.index
        let blocks: [JSONDictionary] = project.blocks.map { block in
            var json: JSONDictionary = ["uuid": block.uuid, "name": block.displayName, "is_top": block.isTop]
            json["block_filename"] = block.blockFilename ?? NSNull()
            json["schematic_filename"] = block.schematicFilename ?? NSNull()
            json["symbol_filename"] = block.symbolFilename ?? NSNull()
            return json
        }
        let sheets: [JSONDictionary] = index.sheets.map(sheetJSON)
        let diagnostics: [String] = project.diagnostics.map(\.message)
        var json: JSONDictionary = [:]
        json["handle"] = entry.handle
        json["path"] = entry.url.path
        json["project_file"] = project.projectFileURL.path
        json["title"] = project.displayTitle
        json["name"] = project.name
        json["project_meta"] = project.projectMeta
        json["blocks"] = blocks
        json["sheets"] = sheets
        json["has_board"] = project.board != nil
        json["component_count"] = index.components.count
        json["net_count"] = index.nets.count
        json["pool_part_count"] = project.poolParts.count
        json["live"] = entry.live != nil || (!entry.frozen && entry.readMetadata?.string("source") == "live")
        if entry.holdsProjectFileOnly {
            json["holds_project_file_only"] = true
            json["note"] = "The window holds only the .hprj, not the files it names, so reads come from disk and edits are refused until it gathers them again."
        }
        // Whether the document has changes its files don't have yet: an edit
        // through this channel is one undo step in the app, which autosaves it
        // within seconds, so this is whether an autosave is still pending.
        if let live = entry.live, Thread.isMainThread {
            // What undo would take back, so a caller can tell whether its own
            // edit is still the top of the stack before reaching for it.
            let state: (edited: Bool, undo: String?, redo: String?) = MainActor.assumeIsolated {
                (live.isEdited(), live.undoActionName(), live.redoActionName())
            }
            json["unsaved_changes"] = state.edited
            json["can_undo"] = state.undo as Any? as Any
            json["can_redo"] = state.redo as Any? as Any
        }
        // Who else has the project open. A disk context can only be edited
        // when this is empty, and it is the one answer that does not depend on
        // the live channel being switched on.
        if entry.live == nil, !entry.frozen {
            let holders = HorizontalProjectHolders.others(projectURL: entry.url)
            json["held_by"] = holders.map(\.summary)
            json["editable"] = holders.isEmpty
        }
        json["diagnostics"] = diagnostics
        json["loaded_at"] = ISO8601DateFormatter().string(from: entry.loadedAt)
        json.merge(entry.metadata) { _, new in new }
        return json
    }

    static func sheetJSON(_ sheet: HorizontalDesignSheet) -> JSONDictionary {
        // The frame the title block is drawn with: null for none, and a name
        // of null for a frame the project pool doesn't have, which draws nothing.
        let frame: Any = sheet.frameID.map { id -> JSONDictionary in ["uuid": id, "name": sheet.frameName.map { $0 as Any } ?? NSNull()] } ?? NSNull()
        return ["index": sheet.index, "name": sheet.name, "id": sheet.id, "symbol_count": sheet.symbolCount, "block": sheet.blockName,
                "block_id": sheet.blockID as Any, "is_top_block": sheet.isTopBlock, "frame": frame]
    }

    /// A sub-block's component is used once per instance of its block, each
    /// use with a refdes and a board package of its own; nil for one used once.
    static func instancesJSON(_ component: HorizontalDesignComponent, index: HorizontalDesignIndex) -> [JSONDictionary]? {
        let instances = index.instances(of: component.id)
        guard !instances.isEmpty else { return nil }
        return instances.map { instance -> JSONDictionary in
            var use: JSONDictionary = ["id": instance.id, "refdes": instance.refdes, "instance": instance.instancePath,
                                       "no_populate": instance.noPopulate, "placed_on_board": instance.boardPlacement != nil]
            if let placement = instance.boardPlacement {
                use["board"] = ["x_mm": HorizontalDispatchJSON.mm(placement.position.x),
                                "y_mm": HorizontalDispatchJSON.mm(placement.position.y),
                                "side": placement.bottom ? "bottom" : "top",
                                "package_instance": placement.instanceID]
            }
            return use
        }
    }

    static func componentJSON(_ component: HorizontalDesignComponent, full: Bool, index: HorizontalDesignIndex? = nil) -> JSONDictionary {
        let details = component.details
        var json: JSONDictionary = [
            "id": component.id,
            "refdes": component.refdes,
            "value": component.value,
            "mpn": details?.mpn ?? "",
            "manufacturer": details?.manufacturer ?? "",
            "package": details?.packageName ?? "",
            "description": details?.description ?? "",
            "part_id": component.partID as Any,
            "entity": component.entityName ?? "",
            "no_populate": component.noPopulate,
            "pin_count": component.pins.count,
            "connected_pin_count": component.connectedPins.count,
            "sheets": Array(Set(component.symbolPlacements.map(\.sheetIndex))).sorted(),
            "placed_on_board": component.boardPlacement != nil
        ]
        // A part decides what the component shows (`Component::get_value`),
        // its MPN when it stores no value; part_value is what it stores.
        let shown = component.partDisplayValue
        let effective = shown.isEmpty ? component.rawValue : shown
        json["raw_value"] = component.rawValue
        json["part_value"] = component.partValue
        json["effective_value"] = effective
        json["value_source"] = shown.isEmpty ? "component" : "part"
        json["electrical_value"] = HorizontalElectricalValue.parse(effective, refdes: component.refdes,
                                                                    parametric: component.details?.parametricValues ?? [:])
        json["block_id"] = component.blockID as Any
        if let template = component.instanceOf {
            // One use of a sub-block's component: its pins' nets, refdes and
            // package are this instance's; instance_of is the block's own.
            json["instance_of"] = template
            json["instance"] = component.instancePath ?? ""
        }
        json["physical_terminals"] = component.physicalTerminals
        if let index, let instances = instancesJSON(component, index: index) {
            json["instances"] = instances
        }
        if let placement = component.boardPlacement {
            json["board"] = [
                "x_mm": HorizontalDispatchJSON.mm(placement.position.x),
                "y_mm": HorizontalDispatchJSON.mm(placement.position.y),
                "angle_deg": HorizontalDispatchJSON.degrees(placement.angle),
                "side": placement.bottom ? "bottom" : "top",
                "fixed": placement.fixed,
                // The instance on the board, which a track's pad endpoint
                // names; `package_id` is the pool package it draws.
                "package_instance": placement.instanceID,
                "package_id": placement.packageID as Any
            ]
        }
        guard full else {
            return json
        }
        json["datasheet"] = details?.datasheet ?? ""
        json["parametric"] = details?.parametricValues ?? [:]
        json["entity_id"] = component.entityID as Any
        json["group"] = component.group as Any
        json["tag"] = component.tag as Any
        json["group_name"] = index?.groupName(component.group) ?? NSNull()
        json["tag_name"] = index?.tagName(component.tag) ?? NSNull()
        json["symbols"] = component.symbolPlacements.map { placement -> JSONDictionary in
            [
                "sheet": placement.sheetIndex,
                "sheet_name": placement.sheetName,
                "sheet_id": placement.sheetID,
                // The symbol instance on the sheet, and the pool symbol that
                // draws it, under the names list_symbols gives them (id there).
                "symbol_instance": placement.symbolID,
                "symbol": placement.poolSymbolID as Any,
                "block_id": placement.blockID as Any,
                "gate_id": placement.gateID,
                "gate_suffix": placement.gateSuffix,
                "x_mm": HorizontalDispatchJSON.mm(placement.position.x),
                "y_mm": HorizontalDispatchJSON.mm(placement.position.y),
                "angle_deg": HorizontalDispatchJSON.degrees(placement.angle),
                "mirrored": placement.mirrored,
                "pin_display_mode": placement.pinDisplayMode,
                // set_custom_value sets it; drawn_value is what $VALUE draws.
                "custom_value": placement.customValue.map { $0 as Any } ?? NSNull(),
                "drawn_value": placement.drawnValue
            ]
        }
        return json
    }

    static func netJSON(_ net: HorizontalDesignNet, entry: HorizontalDispatchProjectEntry, full: Bool) -> JSONDictionary {
        var json: JSONDictionary = [
            "id": net.id,
            "name": net.name,
            "net_class": net.netClassName ?? "",
            "is_power": net.isPower,
            "is_port": net.isPort,
            "pin_count": net.pins.count
        ]
        if let blockID = net.blockID {
            json["block_id"] = blockID
            json["block"] = net.blockName ?? blockID
        }
        if !net.ports.isEmpty {
            json["port_count"] = net.ports.count
        }
        // Horizon's Diff pair property: the partner, and which side this is.
        if let partner = net.diffpairID {
            json["diffpair"] = ["net": entry.index.net(id: partner)?.name ?? "", "id": partner,
                                "primary": net.isDiffpairPrimary] as JSONDictionary
        }
        if let board = entry.project.board {
            json["track_count"] = board.tracks.filter { $0.netID?.lowercased() == net.id }.count
            json["airwire_count"] = board.airwires.filter { $0.netID?.lowercased() == net.id }.count
            // Every track on it, arcs along their circles: what the Length
            // Tuning window measures a net's all tracks as.
            json["routed_length_mm"] = HorizontalDispatchJSON.mm(HorizontalTrackLength.routedLength(ofNet: net.id, in: board.tracks))
        }
        guard full else {
            return json
        }
        json["pins"] = net.pins.map { pin -> JSONDictionary in
            var pinJSON: JSONDictionary = [
                "refdes": pin.refdes, "component_id": pin.componentID, "pin": pin.pinName, "gate": pin.gateName, "gate_suffix": pin.gateSuffix, "direction": pin.direction,
                "gate_id": pin.gateID, "pin_id": pin.pinID, "gate_pin_path": "\(pin.gateID)/\(pin.pinID)",
                "physical_pads": pin.physicalPads.map { ["id": $0.id, "name": $0.name] }]
            // A sub-block's component, on this net through one of its instances.
            if let instance = pin.instanceID { pinJSON["instance_id"] = instance }
            return pinJSON
        }
        if !net.ports.isEmpty {
            json["block_ports"] = net.ports.map { port -> JSONDictionary in
                ["instance": port.instanceRefdes, "instance_id": port.instanceID, "block": port.blockName,
                 "block_id": port.blockID, "port": port.portName, "port_net_id": port.portNetID]
            }
        }
        if let board = entry.project.board {
            let airwires = board.airwires.filter { $0.netID?.lowercased() == net.id }
            json["airwires"] = airwires.prefix(50).map { segment -> JSONDictionary in
                ["from": HorizontalDispatchJSON.point(segment.from), "to": HorizontalDispatchJSON.point(segment.to)]
            }
        }
        return json
    }

    /// A block's schematic — the top one's unless `block` is another — as it
    /// stands in the selected source, so a read of the sheets sees an
    /// unsaved document rather than the last save.
    private static func schematicJSON(_ entry: HorizontalDispatchProjectEntry, block: HorizontalProjectBlock? = nil) throws -> JSONDictionary {
        let top = entry.project.blocks.first(where: \.isTop)
        let filename = (block ?? top)?.schematicFilename ?? (block == nil || block?.isTop == true ? entry.project.schematicFilename : nil)
        guard let filename, !filename.isEmpty else {
            throw HorizontalDispatchError.notFound("The project has no schematic.")
        }
        let url = entry.project.baseURL.appendingPathComponent(filename)
        guard let json = entry.snapshot?.json(at: url) ?? (try? JSONHelper.loadDictionary(from: url)) else {
            throw HorizontalDispatchError.notFound("Could not read \(filename).")
        }
        return json
    }

    /// The board file as it stands in the selected source. The parsed model
    /// resolves endpoints to points for drawing; the file says what they are.
    private static func boardJSON(_ entry: HorizontalDispatchProjectEntry) throws -> JSONDictionary {
        guard let board = entry.project.board else {
            throw HorizontalDispatchError.notFound("The project has no board.")
        }
        guard let json = entry.snapshot?.json(at: board.url) ?? (try? JSONHelper.loadDictionary(from: board.url)) else {
            throw HorizontalDispatchError.notFound("Could not read \(board.url.lastPathComponent).")
        }
        return json
    }

    /// The block a read is about: the one `block_id` or `block` names, else
    /// the one whose sheet a selector picks, else the top block.
    private static func selectedBlock(_ entry: HorizontalDispatchProjectEntry, _ params: JSONDictionary) throws -> HorizontalProjectBlock? {
        let blocks = entry.project.blocks
        if let id = params.string("block_id") ?? params.string("block") {
            let matches = HorizontalProjectBlock.matching(id, in: blocks)
            guard matches.count == 1 else {
                if matches.isEmpty { throw HorizontalDispatchError.notFound("No block \(id).") }
                throw HorizontalDispatchError.ambiguous("More than one block is called \(id); use its uuid.", candidates: matches.map(\.uuid))
            }
            return matches[0]
        }
        if let sheet = try HorizontalDispatchValidation.sheet(params, index: entry.index), let blockID = sheet.blockID {
            return blocks.first { $0.uuid.caseInsensitiveCompare(blockID) == .orderedSame }
        }
        return blocks.first(where: \.isTop)
    }

    /// The sheets of a block's schematic — the one `selectedBlock` picks —
    /// that a selector picks, as raw JSON paired with the sheet the index knows.
    private static func selectedSheets(_ entry: HorizontalDispatchProjectEntry, _ params: JSONDictionary) throws
        -> [(id: String, index: Int, json: JSONDictionary)] {
        let selected = try HorizontalDispatchValidation.sheet(params, index: entry.index)
        let sheets = (try schematicJSON(entry, block: try selectedBlock(entry, params))["sheets"] as? JSONDictionary ?? [:])
            .compactMap { id, value in (value as? JSONDictionary).map { (id: id, index: $0.int("index") ?? 0, json: $0) } }
            .sorted { ($0.index, $0.id) < ($1.index, $1.id) }
        guard let selected else { return sheets }
        return sheets.filter { $0.id.caseInsensitiveCompare(selected.id) == .orderedSame }
    }

    /// Resolves a net selector to one net id, for the read filters.
    private static func netFilter(_ entry: HorizontalDispatchProjectEntry, _ params: JSONDictionary) throws -> String? {
        guard let reference = params.string("net"), !reference.isEmpty else { return nil }
        if let net = entry.index.net(id: reference) { return net.id }
        let named = entry.index.nets(named: reference, block: try selectedBlock(entry, params)?.uuid)
        guard named.count <= 1 else {
            throw HorizontalDispatchError.ambiguous("More than one net is named \(reference); use its id.", candidates: named.map(\.id))
        }
        if let net = try named.first ?? entry.index.net(idOrPrefix: reference) {
            return net.id
        }
        // A net inside a block instance, which the board's copper is on.
        guard let flat = try entry.index.flattenedNetID(reference) else {
            throw HorizontalDispatchError.notFound("No net \(reference).")
        }
        return flat
    }

    /// Net labels and power symbols read the same way: a mark on a sheet that
    /// names a net at a junction.
    @Sendable private static func listSheetMarks(_ session: HorizontalDispatchSession, _ params: JSONDictionary,
                                                  key: String, netKey: String) throws -> Any {
        let entry = try session.entry(for: params)
        let wanted = try netFilter(entry, params)
        return try selectedSheets(entry, params).flatMap { sheet -> [JSONDictionary] in
            let junctions = sheet.json.dictionaryMap("junctions")
            return sheet.json.dictionaryMap(key).compactMap { id, item -> JSONDictionary? in
                let netID = item.string(netKey)?.lowercased()
                guard wanted == nil || wanted == netID else { return nil }
                let net = netID.flatMap { entry.index.net(id: $0) }
                let junction = item.string("junction")
                let position = junction.flatMap { junctions[$0]?["position"] as? [Any] } ?? []
                var json: JSONDictionary = [
                    "id": id,
                    "sheet": sheet.id,
                    "sheet_index": sheet.index,
                    "net": netID as Any? as Any,
                    "net_name": net?.name as Any? as Any,
                    "junction": junction as Any? as Any,
                    "x_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(position.first ?? 0)),
                    "y_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(position.count > 1 ? position[1] : 0)),
                    "orientation": item.string("orientation") ?? (key == "power_symbols" ? "up" : "right")
                ]
                if key == "power_symbols" {
                    json["mirror"] = item.bool("mirror") ?? false
                    json["style"] = netID.flatMap { powerSymbolStyle(entry, netID: $0) } ?? "gnd"
                } else {
                    json["size_mm"] = HorizontalDispatchJSON.mm(item.double("size") ?? 1_000_000)
                    json["offsheet_refs"] = item.bool("offsheet_refs") ?? true
                }
                return json
            }.sorted { ($0.string("net_name") ?? "", $0.string("id") ?? "") < ($1.string("net_name") ?? "", $1.string("id") ?? "") }
        }
    }

    /// The shape a net's power symbols draw with, which lives on the net.
    private static func powerSymbolStyle(_ entry: HorizontalDispatchProjectEntry, netID: String) -> String? {
        blockJSON(entry)?.dictionaryMap("nets").first { $0.key.lowercased() == netID }?.value.string("power_symbol_style")
    }

    @Sendable private static func listBlockInstances(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let selectedBlock = try selectedBlock(entry, params)
        guard let block = blockJSON(entry, block: selectedBlock) else {
            throw HorizontalDispatchError.notFound("The project has no block.")
        }
        let names = Dictionary(uniqueKeysWithValues: entry.project.blocks.map { ($0.uuid.lowercased(), $0.displayName) })
        // Where each instance is drawn, so a caller can find the symbol to move.
        var sheetsByInstance = [String: [JSONDictionary]]()
        for sheet in (try? selectedSheets(entry, selectedBlock.map { ["block_id": $0.uuid] } ?? [:])) ?? [] {
            for (symbolID, symbol) in sheet.json.dictionaryMap("block_symbols") {
                guard let instance = symbol.string("block_instance")?.lowercased() else { continue }
                sheetsByInstance[instance, default: []].append(["block_symbol": symbolID, "sheet": sheet.id, "sheet_index": sheet.index])
            }
        }
        // The top block's instances are where their board layouts are: which
        // are laid out alike, and what differs (`HorizontalBlockLayoutMatch`).
        let match = selectedBlock.map(\.isTop) ?? true ? blockLayoutMatch(entry) : nil
        return block.dictionaryMap("block_instances").map { id, item -> JSONDictionary in
            let used = item.string("block")?.lowercased()
            let connections = item.dictionaryMap("connections").compactMap { port, value -> JSONDictionary? in
                guard let net = value.string("net")?.lowercased() else { return nil }
                return ["port": port, "net": net, "net_name": entry.index.net(id: net)?.name as Any? as Any]
            }.sorted { ($0.string("net_name") ?? "") < ($1.string("net_name") ?? "") }
            var reply: JSONDictionary = [
                "id": id,
                "block": used as Any? as Any,
                "block_name": used.flatMap { names[$0] } as Any? as Any,
                "refdes": item.string("refdes") ?? "",
                "connections": connections,
                "symbols": sheetsByInstance[id.lowercased()] ?? []
            ]
            if let match, let board = boardLayout(of: id.lowercased(), in: match) {
                reply["board"] = board
            }
            return reply
        }.sorted { ($0.string("refdes") ?? "", $0.string("id") ?? "") < ($1.string("refdes") ?? "", $1.string("id") ?? "") }
    }

    /// Copy Layout to Other Instances: `targets`, or every other instance of
    /// the source's block, laid out as the source is.
    @Sendable private static func syncBlockLayout(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        guard let board = entry.project.board,
              let instances = entry.project.flattenedBlock?.boardInstances, !instances.isEmpty,
              let boardURL = entry.project.boardFilename.map({ entry.project.baseURL.appendingPathComponent($0) }) else {
            throw HorizontalDispatchError.notFound("The design has no board, or uses no block more than once.")
        }
        func instance(_ reference: String) throws -> HorizontalBoardBlockInstances.Instance {
            let matches = instances.instances.values.filter { $0.name == reference || $0.path == reference.lowercased() }
            guard let match = matches.first else {
                let names = instances.instances.values.sorted(by: HorizontalBoardBlockInstances.inOrder).map(\.name)
                throw HorizontalDispatchError.notFound("No instance \(reference). Known: \(names.joined(separator: ", ")).")
            }
            guard matches.count == 1 else {
                throw HorizontalDispatchError(code: .ambiguous, message: "\(matches.count) instances are called \(reference); use the path.")
            }
            return match
        }
        guard let reference = params.string("source") else {
            throw HorizontalDispatchError.invalidParams("sync_block_layout needs \"source\": the instance whose layout to copy.")
        }
        let source = try instance(reference)
        let targets = try (params["targets"] as? [String])?.map(instance) ?? instances.siblings(of: source)
        if let other = targets.first(where: { $0.blockID != source.blockID }) {
            throw HorizontalDispatchError.invalidParams("\(other.name) is an instance of another block than \(source.name).")
        }
        let changes = HorizontalBlockLayoutSync.copyLayout(from: source.path, to: targets.map(\.path), board: board, instances: instances)
        return try HorizontalDispatchMutation.execute(session: session, entry: entry, params: params) { store in
            if !changes.isEmpty {
                try HorizontalDispatchBlockSync.write(changes, to: store, at: boardURL, board: board)
            }
            var result = HorizontalDispatchBlockSync.summary(changes)
            result["source"] = source.name
            result["applied"] = changes.report.changed.count
            result["undo_name"] = "Copy Block Layout"
            return result
        }
    }

    /// Which of the design's block instances are laid out alike on its board.
    private static func blockLayoutMatch(_ entry: HorizontalDispatchProjectEntry) -> HorizontalBlockLayoutMatch? {
        guard let board = entry.project.board,
              let instances = entry.project.flattenedBlock?.boardInstances, !instances.isEmpty else {
            return nil
        }
        return HorizontalBlockLayoutMatch(board: board, instances: instances)
    }

    /// An instance's layout on the board, for `list_block_instances`: its
    /// parts and how many are placed, the instances laid out like it, and
    /// the parts that differ from each other instance laid out like it.
    private static func boardLayout(of path: String, in match: HorizontalBlockLayoutMatch) -> JSONDictionary? {
        guard let instance = match.instances.instances[path], match.instances.siblings[instance.blockID] != nil else {
            return nil
        }
        let names = { (paths: [String]) in paths.compactMap { match.instances.instances[$0]?.name } }
        var differs = JSONDictionary()
        for sibling in match.instances.siblings(of: instance) {
            guard let pair = match.pair(from: path, to: sibling.path), pair.related, !pair.differs.isEmpty else { continue }
            differs[sibling.name] = pair.differs
                .compactMap { HorizontalBlockInstanceSummary.refdes(of: $0, in: instance, match: match) }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        return [
            "members": instance.members.count,
            "placed_members": match.layouts[path]?.packages.count ?? 0,
            "in_sync_with": names(match.classmates(of: path)),
            "differs_from": differs,
        ]
    }

    @Sendable private static func listSymbols(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        return try selectedSheets(entry, params).flatMap { sheet -> [JSONDictionary] in
            sheet.json.dictionaryMap("symbols").map { id, item -> JSONDictionary in
                let componentID = item.string("component")?.lowercased()
                let component = componentID.flatMap { entry.index.component(id: $0) }
                let placement = item.dictionary("placement") ?? [:]
                let shift = placement["shift"] as? [Any] ?? []
                return [
                    "id": id,
                    "sheet": sheet.id,
                    "sheet_index": sheet.index,
                    "component": componentID as Any,
                    "refdes": component?.refdes as Any,
                    "gate": item.string("gate") as Any,
                    "symbol": item.string("symbol") as Any,
                    "x_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(shift.first ?? 0)),
                    "y_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(shift.count > 1 ? shift[1] : 0)),
                    "angle_deg": HorizontalDispatchJSON.degrees(placement.int("angle") ?? 0),
                    "mirror": placement.bool("mirror") ?? false,
                    "smashed": item.bool("smashed") ?? false,
                    "texts": item["texts"] as? [String] ?? []
                ]
            }.sorted { ($0.string("refdes") ?? "", $0.string("id") ?? "") < ($1.string("refdes") ?? "", $1.string("id") ?? "") }
        }
    }

    /// One end of a wire, said the way the file says it rather than as a point.
    private static func netLineEndpoint(_ endpoint: JSONDictionary?,
                                        symbols: [String: JSONDictionary],
                                        entry: HorizontalDispatchProjectEntry) -> JSONDictionary {
        guard let endpoint else { return ["kind": "unknown"] }
        if let junction = endpoint.string("junc") {
            return ["kind": "junction", "junction": junction]
        }
        if let pin = endpoint.string("pin") {
            let parts = pin.split(separator: "/").map(String.init)
            var json: JSONDictionary = ["kind": "pin", "symbol": parts.first as Any, "pin": parts.count > 1 ? parts[1] : ""]
            if let instance = parts.first, let symbol = symbols[instance.lowercased()],
               let componentID = symbol.string("component")?.lowercased() {
                let component = entry.index.component(id: componentID)
                json["component"] = componentID
                json["refdes"] = component?.refdes as Any
                json["gate"] = symbol.string("gate") as Any
                if parts.count > 1, let gate = symbol.string("gate")?.lowercased(),
                   let pin = component?.pins.first(where: { $0.gateID.lowercased() == gate && $0.pinID.lowercased() == parts[1].lowercased() }) {
                    json["pin_name"] = pin.pinName
                }
            }
            return json
        }
        if let ripper = endpoint.string("bus_ripper") { return ["kind": "bus_ripper", "bus_ripper": ripper] }
        if let port = endpoint.string("port") { return ["kind": "port", "port": port] }
        return ["kind": "unknown"]
    }

    @Sendable private static func listJunctions(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let wanted = try netFilter(entry, params)
        let block = blockJSON(entry, block: try selectedBlock(entry, params)) ?? [:]
        return try selectedSheets(entry, params).flatMap { sheet -> [JSONDictionary] in
            let connectivity = HorizontalSchematicNetConnectivity(sheet: sheet.json, block: block)
            return sheet.json.dictionaryMap("junctions").compactMap { id, item -> JSONDictionary? in
                let net = connectivity.net(at: ["junc": id])
                guard wanted == nil || wanted == net else { return nil }
                let position = item["position"] as? [Any] ?? []
                return ["id": id, "sheet": sheet.id, "sheet_index": sheet.index,
                        "net": net as Any, "net_name": net.flatMap { entry.index.net(id: $0)?.name } as Any,
                        "x_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(position.first ?? 0)),
                        "y_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(position.count > 1 ? position[1] : 0))]
            }.sorted { ($0.string("id") ?? "") < ($1.string("id") ?? "") }
        }
    }

    @Sendable private static func listNetLines(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let wanted = try netFilter(entry, params)
        let block = blockJSON(entry, block: try selectedBlock(entry, params)) ?? [:]
        return try selectedSheets(entry, params).flatMap { sheet -> [JSONDictionary] in
            let symbols = sheet.json.dictionaryMap("symbols").reduce(into: [String: JSONDictionary]()) { $0[$1.key.lowercased()] = $1.value }
            let connectivity = HorizontalSchematicNetConnectivity(sheet: sheet.json, block: block)
            // The loaded sheet has resolved each end to a point.
            let drawn = (entry.project.schematic?.sheets.first { $0.id.caseInsensitiveCompare(sheet.id) == .orderedSame }?.netLines ?? [])
                .reduce(into: [String: HorizontalSegment]()) { $0[$1.id.lowercased()] = $1 }
            return sheet.json.dictionaryMap("net_lines").compactMap { id, item -> JSONDictionary? in
                let netID = item.dictionary("from").flatMap { connectivity.net(at: $0) }
                guard wanted == nil || wanted == netID else { return nil }
                var json: JSONDictionary = [
                    "id": id,
                    "sheet": sheet.id,
                    "sheet_index": sheet.index,
                    "net": netID as Any,
                    "net_name": netID.flatMap { entry.index.net(id: $0)?.name } as Any,
                    "from": netLineEndpoint(item.dictionary("from"), symbols: symbols, entry: entry),
                    "to": netLineEndpoint(item.dictionary("to"), symbols: symbols, entry: entry)
                ]
                if let segment = drawn[id.lowercased()] {
                    json["from_mm"] = HorizontalDispatchJSON.point(segment.from)
                    json["to_mm"] = HorizontalDispatchJSON.point(segment.to)
                }
                return json
            }.sorted { ($0.string("net_name") ?? "", $0.string("id") ?? "") < ($1.string("net_name") ?? "", $1.string("id") ?? "") }
        }
    }

    @Sendable private static func findDangling(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let block = blockJSON(entry, block: try selectedBlock(entry, params)) ?? [:]
        let nets = block.dictionaryMap("nets")
        let pool = entry.poolIndex
        var totals = ["unanchored_islands": 0, "stubs": 0, "stub_net_lines": 0, "stub_junctions": 0, "broken_lines": 0]
        let sheets = try selectedSheets(entry, params).compactMap { sheet -> JSONDictionary? in
            let debris = HorizontalSchematicDebris(sheet: sheet.json, block: block, symbolHasPin: pool.symbolHasPin)
            guard !(debris.unanchored.isEmpty && debris.stubs.isEmpty && debris.brokenLines.isEmpty) else { return nil }
            let symbols = sheet.json.dictionaryMap("symbols").reduce(into: [String: JSONDictionary]()) { $0[$1.key.lowercased()] = $1.value }
            totals["unanchored_islands", default: 0] += debris.unanchored.count
            totals["stubs", default: 0] += debris.stubs.count
            totals["stub_net_lines", default: 0] += debris.stubs.reduce(0) { $0 + $1.lines.count }
            totals["stub_junctions", default: 0] += debris.stubs.reduce(0) { $0 + $1.junctions.count }
            totals["broken_lines", default: 0] += debris.brokenLines.count
            return [
                "sheet": sheet.id, "sheet_index": sheet.index, "name": sheet.json.string("name") as Any,
                "unanchored_islands": debris.unanchored.map { island -> JSONDictionary in
                    ["at": HorizontalSchematicDebris.point(island.position) as Any,
                     "nets": island.nets.map { nets[$0]?.string("name") ?? $0 }.sorted(),
                     "net_lines": island.lines, "net_labels": island.labels, "power_symbols": island.powerSymbols,
                     "junctions": island.junctions]
                },
                "stubs": debris.stubs.map { stub -> JSONDictionary in
                    ["at": HorizontalSchematicDebris.point(stub.position) as Any, "ends": stub.ends,
                     "branches_from": stub.branch.map { netLineEndpoint($0, symbols: symbols, entry: entry) } as Any,
                     "net_lines": stub.lines, "junctions": stub.junctions]
                },
                "broken_lines": debris.brokenLines
            ] as JSONDictionary
        }
        return ["sheets": sheets, "totals": totals,
                "note": "prune_sheet with unanchored: true removes the islands, stubs: true the stubs; plain prune_sheet removes broken lines."] as JSONDictionary
    }

    @Sendable private static func findOverlaps(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let block = blockJSON(entry, block: try selectedBlock(entry, params)) ?? [:]
        let pool = entry.poolIndex
        var totals = [String: Int]()
        let sheets = try selectedSheets(entry, params).compactMap { sheet -> JSONDictionary? in
            // Where each drawn pin connects, and whose pin it is.
            var tips = [String: [Int]]()
            var names = [String: String]()
            for (instanceID, symbol) in sheet.json.dictionaryMap("symbols") {
                guard let symbolID = symbol.string("symbol") else { continue }
                let transform = (HorizontalPlacementTransform(json: symbol.dictionary("placement")) ?? .identity).schematicGeometry
                let component = symbol.string("component").flatMap { entry.index.component(id: $0.lowercased()) }
                let gate = symbol.string("gate")?.lowercased()
                for (pinID, geometry) in pool.symbolPins(symbolID) {
                    let tip = transform.applying(to: geometry.position)
                    let key = "\(instanceID.lowercased())/\(pinID)"
                    tips[key] = [Int(tip.x.rounded()), Int(tip.y.rounded())]
                    let pinName = component?.pins.first { $0.pinID.lowercased() == pinID && $0.gateID.lowercased() == gate }?.pinName ?? pinID
                    names[key] = "\(component?.refdes ?? "?") \(pinName)"
                }
            }
            let overlaps = HorizontalSchematicOverlaps(sheet: sheet.json, block: block, pinTips: tips)
            guard !overlaps.findings.isEmpty else { return nil }
            for finding in overlaps.findings { totals[finding.kind, default: 0] += 1 }
            return [
                "sheet": sheet.id, "sheet_index": sheet.index, "name": sheet.json.string("name") as Any,
                "findings": overlaps.findings.map { finding -> JSONDictionary in
                    var json = finding.detail
                    if let pin = json.string("pin") { json["pin"] = names[pin] ?? pin }
                    json["kind"] = finding.kind
                    json["at"] = HorizontalSchematicDebris.point(finding.position) as Any
                    return json
                }
            ] as JSONDictionary
        }
        return ["sheets": sheets, "totals": totals] as JSONDictionary
    }

    /// One end of a track: a junction, or a pad on a placed package.
    private static func trackEndpoint(_ endpoint: JSONDictionary?, entry: HorizontalDispatchProjectEntry) -> JSONDictionary {
        guard let endpoint else { return ["kind": "unknown"] }
        if let junction = endpoint.string("junc") { return ["kind": "junction", "junction": junction] }
        guard let pad = endpoint.string("pad") else { return ["kind": "unknown"] }
        let parts = pad.split(separator: "/").map(String.init)
        var json: JSONDictionary = ["kind": "pad", "package": parts.first as Any, "pad": parts.count > 1 ? parts[1] : ""]
        if let packageID = parts.first?.lowercased(),
           let component = entry.index.sortedComponents.first(where: { $0.boardPlacement?.instanceID.lowercased() == packageID }) {
            json["component"] = component.id
            json["refdes"] = component.refdes
        }
        return json
    }

    /// What a list cut short says of itself, so half a board is not taken
    /// for the whole of it.
    static func truncationNote(shown: Int, of total: Int, what: String, filters: String) -> String {
        "TRUNCATED: these are the first \(shown) of \(total) \(what), in net order, and the other \(total - shown) are not here. "
            + "Filter by \(filters), or raise limit (at most 5000)."
    }

    private static func readLimit(_ params: JSONDictionary) -> Int {
        min(max(params.int("limit") ?? 200, 1), 5000)
    }

    @Sendable private static func listPlanes(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let wanted = try netFilter(entry, params)
        let polygons = try boardJSON(entry).dictionaryMap("polygons")
        let filled = Dictionary(uniqueKeysWithValues: (entry.project.board?.planes ?? []).map { ($0.id.lowercased(), $0) })
        return try boardJSON(entry).dictionaryMap("planes").compactMap { id, item -> JSONDictionary? in
            let netID = item.string("net")?.lowercased()
            guard wanted == nil || wanted == netID else { return nil }
            let polygonID = item.string("polygon")
            let layer = polygonID.flatMap { key in polygons.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value.int("layer") }
            let plane = filled[id.lowercased()]
            let net = netID.flatMap { entry.index.net(id: $0) }
            return [
                "id": id,
                "net": netID as Any? as Any,
                "net_name": net?.name as Any? as Any,
                // Horizon leaves such a plane out when it opens the board, and
                // the loader does too; a load diagnostic names it.
                "net_missing": net == nil,
                "polygon": polygonID as Any? as Any,
                "layer": layer as Any? as Any,
                "layer_name": layer.map { HorizontalBoardLayers.name(for: $0) } as Any? as Any,
                "priority": item.int("priority") ?? 0,
                "from_rules": item.bool("from_rules") ?? true,
                // A plane with no fragments has been defined but never poured.
                "fragment_count": plane?.fragments.count ?? 0,
                "poured": (plane?.fragments.isEmpty == false)
            ]
        }.sorted { ($0.string("net_name") ?? "", $0.string("id") ?? "") < ($1.string("net_name") ?? "", $1.string("id") ?? "") }
    }

    @Sendable private static func listPolygons(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let layer = params.int("layer")
        let json = try boardJSON(entry)
        var planeByPolygon = [String: String]()
        for (planeID, plane) in json.dictionaryMap("planes") {
            if let polygon = plane.string("polygon") { planeByPolygon[polygon.lowercased()] = planeID }
        }
        return json.dictionaryMap("polygons").compactMap { id, item -> JSONDictionary? in
            let polygonLayer = item.int("layer")
            guard layer == nil || layer == polygonLayer else { return nil }
            let vertices = (item["vertices"] as? [JSONDictionary] ?? []).map { vertex -> JSONDictionary in
                let position = vertex["position"] as? [Any] ?? []
                return ["x_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(position.first ?? 0)),
                        "y_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(position.count > 1 ? position[1] : 0)),
                        "type": vertex.string("type") ?? "line"]
            }
            return [
                "id": id,
                "layer": polygonLayer as Any? as Any,
                "layer_name": polygonLayer.map { HorizontalBoardLayers.name(for: $0) } as Any? as Any,
                "is_board_outline": polygonLayer == HorizontalBoardLayers.outline,
                "plane": planeByPolygon[id.lowercased()] as Any? as Any,
                "vertices": vertices
            ]
        }.sorted { ($0.int("layer") ?? 0, $0.string("id") ?? "") < ($1.int("layer") ?? 0, $1.string("id") ?? "") }
    }

    /// Fills every plane from the board as it now stands, and writes the fills
    /// to the plane cache file. The definitions are already on disk — pouring
    /// from anything but the committed board would describe copper that is not
    /// there.
    @Sendable private static func pourPlanes(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        guard let board = entry.project.board else {
            throw HorizontalDispatchError.notFound("The project has no board.")
        }
        guard entry.project.planesFilename != nil else {
            throw HorizontalDispatchError.failed("The project declares no planes_filename, so poured copper has nowhere to live.")
        }
        // A board with no planes still goes through the mutation path: the
        // revision precondition and the result envelope are the same contract
        // whether or not there was anything to pour.
        let poured = board.planes.isEmpty ? board : HorizontalBoardPlaneUpdater.updateAllPlanes(in: board)
        return try HorizontalDispatchMutation.execute(session: session, entry: entry, params: params) { store in
            if !poured.planes.isEmpty {
                var archive = store.archive
                try HorizontalProjectJSONApplicator.applyPlaneCache(board: poured, in: entry.project, to: &archive)
                for path in archive.regularFilePaths where path == entry.project.planesFilename {
                    if let data = archive.regularFileData(relativePath: path) {
                        try store.write(data, to: entry.project.baseURL.appendingPathComponent(path))
                    }
                }
            }
            var result: JSONDictionary = ["poured": poured.planes.count,
                                          "fragments": poured.planes.reduce(0) { $0 + $1.fragments.count },
                                          "applied": poured.planes.count, "undo_name": "Update All Planes"]
            if poured.planes.isEmpty { result["note"] = "The board has no planes; place_plane defines one." }
            return result
        }
    }

    /// Best-effort automatic routing of one net's airwires.
    ///
    /// Each airwire goes to the finder, which searches for a clear 45° path
    /// around everything on the layer (`docs/push-shove-router.md`). Nothing is
    /// shoved and no via is placed, so on a dense board an airwire whose ends
    /// are boxed in by finished copper has no such path and stays an airwire,
    /// named in the result with what blocked it. What the finder does complete
    /// it has verified clear, so a route written here respects the board's
    /// clearances.
    @Sendable private static func autoroute(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        guard let board = entry.project.board else {
            throw HorizontalDispatchError.notFound("The project has no board.")
        }
        guard let netID = try netFilter(entry, params) else {
            throw HorizontalDispatchError.invalidParams("autoroute needs \"net\": the net whose airwires to route.")
        }
        let layer = params.int("layer") ?? HorizontalBoardLayers.topCopper
        let limit = min(max(params.int("max_routes") ?? 20, 1), 200)
        let airwires = board.airwires.filter { $0.netID?.lowercased() == netID }.prefix(limit)
        guard !airwires.isEmpty else {
            throw HorizontalDispatchError.invalidParams(
                "\(entry.index.net(id: netID)?.name ?? netID) has no airwires on the board; there is nothing to route."
            )
        }
        guard let width = params.double("width_mm") ?? ruledWidth(board, netID: netID, layer: layer) else {
            throw HorizontalDispatchError.invalidParams(
                "autoroute needs \"width_mm\": this board states no track_width rule for that net class on layer \(layer)."
            )
        }

        let router = HorizontalBoardTrackRouterSession(board: board)
        var routed: [[HorizontalPoint]] = []
        var failures: [JSONDictionary] = []
        for airwire in airwires {
            let result = router.route(from: airwire.from, to: airwire.to, layer: layer,
                                      netID: netID, width: width * 1_000_000, diagonalFirst: true)
            if result.isComplete, result.points.count > 1 {
                routed.append(result.points)
            } else {
                failures.append(["from": HorizontalDispatchJSON.point(airwire.from),
                                 "to": HorizontalDispatchJSON.point(airwire.to),
                                 "blocked_by": router.blockingObjectID(for: result) as Any? as Any])
            }
        }

        let widthFromRules = params.double("width_mm") == nil
        return try HorizontalDispatchMutation.execute(session: session, entry: entry, params: params, syncsBlockInstances: true) { store in
            var written = 0
            if !routed.isEmpty {
                let editor = try HorizontalProjectEditor(project: entry.project, store: store, snapshot: entry.snapshot)
                written = try editor.writeRoutedPaths(routed, net: netID, layer: layer, widthMM: width,
                                                      widthFromRules: widthFromRules)
                _ = try editor.write()
            }
            var result: JSONDictionary = [
                "applied": written, "routed": routed.count, "segments": written, "undo_name": "Autoroute",
                "attempted": airwires.count, "failed": failures.count, "unrouted": failures,
                "width_mm": width, "layer": layer,
                "note": failures.isEmpty
                    ? "Every airwire tried was routed."
                    : "\(failures.count) of \(airwires.count) could not be routed and remain airwires; place_track draws those by hand."]
            if widthFromRules { result["width_from"] = "track_width rule" }
            return result
        }
    }

    /// The default width the board's `track_width` rules give a track on a
    /// net on a layer, in millimetres, from the board's own typed rules, as
    /// the track tool takes it (BoardRules::get_default_track_width): the
    /// first enabled rule by order whose match takes the net, with
    /// RuleTrackWidth's 0.2 mm on a layer the rule leaves out. Nil when no
    /// rule takes the net.
    private static func ruledWidth(_ board: HorizontalBoard, netID: String, layer: Int) -> Double? {
        guard let width = board.rules.trackWidth(net: netID, layer: layer)?.widths.def, width > 0 else { return nil }
        return width / 1_000_000
    }

    @Sendable private static func listBoardTexts(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let layer = params.int("layer")
        let needle = params.string("text").flatMap { $0.isEmpty ? nil : $0 }
        let owner = try componentFilter(entry, params)
        // A part's own texts are all smashed out of its package, and a search
        // looks through them too: "U1" is most likely U1's reference.
        let smashed = owner != nil || (params.bool("smashed") ?? (needle != nil))
        let json = try boardJSON(entry)
        // A package that has been smashed refers to the texts pulled out of it,
        // and names the component whose reference they print.
        var ownerByText = [String: String]()
        var refdesByPackage = [String: String]()
        for (packageID, package) in json.dictionaryMap("packages") {
            for id in package["texts"] as? [String] ?? [] { ownerByText[id.lowercased()] = packageID }
            if let componentID = package.string("component"), let component = entry.index.component(id: componentID) {
                refdesByPackage[packageID.lowercased()] = component.refdes
            }
        }
        // What the board draws: a smashed text keeps "$RD" in the file and
        // shows its part's reference, and "$project_title" shows the title.
        var drawn = [String: String]()
        if let board = entry.project.board {
            for text in board.texts { drawn[text.id.lowercased()] = text.text }
            for text in board.packageTexts where text.fromSmash {
                guard let range = text.id.range(of: "/text/") else { continue }
                drawn[String(text.id[range.upperBound...]).lowercased()] = text.text
            }
        }
        let extents = entry.project.board.map(HorizontalDispatchBoardGeometry.textExtents) ?? [:]
        // A package's own texts are no board texts: nothing in the file
        // stands for one until its package is smashed. They are drawn, and
        // checked, all the same.
        var ownTexts = [JSONDictionary]()
        if params.bool("package_texts") ?? smashed, let board = entry.project.board {
            for drawn in HorizontalBoardTextExtents.drawnTexts(of: board) where !drawn.text.fromSmash {
                guard let package = drawn.packageID, layer == nil || layer == drawn.text.layer else { continue }
                let refdes = refdesByPackage[package]
                if let owner, refdes?.caseInsensitiveCompare(owner) != .orderedSame { continue }
                let stored = drawn.text.placeholder?.stored ?? drawn.text.text
                if let needle, !stored.localizedCaseInsensitiveContains(needle), !drawn.text.text.localizedCaseInsensitiveContains(needle) { continue }
                var row: JSONDictionary = [
                    "id": drawn.text.id, "text": stored,
                    "layer": drawn.text.layer as Any? as Any,
                    "layer_name": drawn.text.layer.map { HorizontalBoardLayers.name(for: $0) } as Any? as Any,
                    "x_mm": HorizontalDispatchJSON.mm(drawn.text.position.x), "y_mm": HorizontalDispatchJSON.mm(drawn.text.position.y),
                    "angle_deg": HorizontalDispatchJSON.degrees(drawn.text.angle), "mirror": drawn.text.mirrored,
                    "size_mm": HorizontalDispatchJSON.mm(drawn.text.size), "width_mm": HorizontalDispatchJSON.mm(drawn.text.width),
                    "origin": drawn.text.origin.rawValue, "font": drawn.text.font.rawValue,
                    "from_smash": false, "from_package": true, "smashed": false, "package": package,
                    "note": "The package draws this itself; smash the package to get a board text place_board_text can move."
                ]
                if stored != drawn.text.text { row["drawn"] = drawn.text.text }
                if let refdes { row["refdes"] = refdes }
                row.merge(HorizontalDispatchBoardGeometry.json(HorizontalBoardTextExtents.extent(of: drawn.text))) { current, _ in current }
                ownTexts.append(row)
            }
        }
        return (json.dictionaryMap("texts").compactMap { id, item -> JSONDictionary? in
            let textLayer = item.int("layer")
            guard layer == nil || layer == textLayer else { return nil }
            guard smashed || item.bool("from_smash") != true else { return nil }
            let package = ownerByText[id.lowercased()]
            let refdes = package.flatMap { refdesByPackage[$0.lowercased()] }
            if let owner, refdes?.caseInsensitiveCompare(owner) != .orderedSame { return nil }
            let text = item.string("text") ?? ""
            let shown = drawn[id.lowercased()].flatMap { $0 == text ? nil : $0 }
            if let needle, !text.localizedCaseInsensitiveContains(needle), shown?.localizedCaseInsensitiveContains(needle) != true {
                return nil
            }
            let placement = item.dictionary("placement") ?? [:]
            let shift = placement["shift"] as? [Any] ?? []
            var row: JSONDictionary = [
                "id": id,
                "text": text,
                "layer": textLayer as Any? as Any,
                "layer_name": textLayer.map { HorizontalBoardLayers.name(for: $0) } as Any? as Any,
                "x_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(shift.first ?? 0)),
                "y_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(shift.count > 1 ? shift[1] : 0)),
                "angle_deg": HorizontalDispatchJSON.degrees(placement.int("angle") ?? 0),
                "mirror": placement.bool("mirror") ?? false,
                "size_mm": HorizontalDispatchJSON.mm(item.double("size") ?? 1_500_000),
                "width_mm": HorizontalDispatchJSON.mm(item.double("width") ?? 0),
                "origin": item.string("origin") ?? "center",
                "font": item.string("font") ?? "simplex",
                "from_smash": item.bool("from_smash") ?? false,
                "package": package as Any? as Any
            ]
            if let shown { row["drawn"] = shown }
            if let refdes { row["refdes"] = refdes }
            if let extent = extents[id.lowercased()] {
                row.merge(HorizontalDispatchBoardGeometry.json(extent)) { current, _ in current }
            }
            return row
        } + ownTexts).sorted(by: textOrder)
    }

    /// The component a text listing is narrowed to, by refdes or id.
    private static func componentFilter(_ entry: HorizontalDispatchProjectEntry, _ params: JSONDictionary) throws -> String? {
        guard let reference = params.string("component"), !reference.isEmpty else { return nil }
        guard let component = try entry.index.component(refdes: reference) ?? entry.index.component(idOrPrefix: reference) else {
            throw HorizontalDispatchError.notFound("No component \(reference).")
        }
        return component.refdes
    }

    /// Texts in the order they read: by what is drawn, so the texts smashed
    /// out of C1, C2 and C10 come in that order rather than as "$RD" by id.
    private static func textOrder(_ a: JSONDictionary, _ b: JSONDictionary) -> Bool {
        let left = a.string("drawn") ?? a.string("text") ?? "", right = b.string("drawn") ?? b.string("text") ?? ""
        let order = left.localizedStandardCompare(right)
        return order == .orderedSame ? (a.string("id") ?? "") < (b.string("id") ?? "") : order == .orderedAscending
    }

    @Sendable private static func exportSettings(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let locations = try params.string("kind").map { [try HorizontalStoredExportSettings.location($0)] } ?? HorizontalStoredExportSettings.all
        var result = JSONDictionary()
        for location in locations {
            let file: JSONDictionary?
            switch location.file {
            case "board": file = entry.project.board == nil ? nil : try boardJSON(entry)
            case "block": file = blockJSON(entry)
            default: file = (entry.project.blocks.first(where: \.isTop)?.schematicFilename ?? entry.project.schematicFilename) == nil
                ? nil : try schematicJSON(entry)
            }
            result[location.kind] = ["key": location.key, "settings": file?[location.key] ?? NSNull()] as JSONDictionary
        }
        return result
    }

    @Sendable private static func listDimensions(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        return try boardJSON(entry).dictionaryMap("dimensions").map { id, item -> JSONDictionary in
            let p0 = item["p0"] as? [Any] ?? []
            let p1 = item["p1"] as? [Any] ?? []
            func mm(_ values: [Any], _ index: Int) -> Double {
                HorizontalDispatchJSON.mm(JSONHelper.doubleValue(values.count > index ? values[index] : 0))
            }
            let from = (x: mm(p0, 0), y: mm(p0, 1)), to = (x: mm(p1, 0), y: mm(p1, 1))
            let mode = item.string("mode") ?? "distance"
            // What the dimension reads on the board, so a caller does not have
            // to work out which axis the mode measures.
            let measured: Double
            switch mode {
            case "horizontal": measured = abs(to.x - from.x)
            case "vertical": measured = abs(to.y - from.y)
            default: measured = ((to.x - from.x) * (to.x - from.x) + (to.y - from.y) * (to.y - from.y)).squareRoot()
            }
            return [
                "id": id,
                "mode": mode,
                "from": ["x_mm": from.x, "y_mm": from.y],
                "to": ["x_mm": to.x, "y_mm": to.y],
                "measures_mm": measured,
                "label_distance_mm": HorizontalDispatchJSON.mm(item.double("label_distance") ?? 0),
                "size_mm": HorizontalDispatchJSON.mm(item.double("label_size") ?? 1_500_000)
            ]
        }.sorted { ($0.string("id") ?? "") < ($1.string("id") ?? "") }
    }

    @Sendable private static func listBuses(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let selectedBlock = try selectedBlock(entry, params)
        guard let block = blockJSON(entry, block: selectedBlock) else {
            throw HorizontalDispatchError.notFound("The project has no block.")
        }
        var marksByBus = [String: [JSONDictionary]]()
        for sheet in (try? selectedSheets(entry, selectedBlock.map { ["block_id": $0.uuid] } ?? [:])) ?? [] {
            for (key, kind) in [("bus_labels", "label"), ("bus_rippers", "ripper")] {
                for (id, item) in sheet.json.dictionaryMap(key) {
                    guard let bus = item.string("bus")?.lowercased() else { continue }
                    marksByBus[bus, default: []].append([
                        "id": id, "kind": kind, "sheet": sheet.id, "sheet_index": sheet.index,
                        "member": item.string("bus_member") as Any? as Any
                    ])
                }
            }
        }
        return block.dictionaryMap("buses").map { id, item -> JSONDictionary in
            let members = item.dictionaryMap("members").map { memberID, member -> JSONDictionary in
                let net = member.string("net")?.lowercased()
                return ["id": memberID, "name": member.string("name") ?? "",
                        "net": net as Any? as Any,
                        "net_name": net.flatMap { entry.index.net(id: $0)?.name } as Any? as Any]
            }.sorted { ($0.string("name") ?? "") < ($1.string("name") ?? "") }
            return ["id": id, "name": item.string("name") ?? "", "members": members,
                    "drawn": marksByBus[id.lowercased()] ?? []]
        }.sorted { ($0.string("name") ?? "", $0.string("id") ?? "") < ($1.string("name") ?? "", $1.string("id") ?? "") }
    }

    @Sendable private static func listNetTies(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let selectedBlock = try selectedBlock(entry, params)
        guard let block = blockJSON(entry, block: selectedBlock) else {
            throw HorizontalDispatchError.notFound("The project has no block.")
        }
        var drawnByTie = [String: [JSONDictionary]]()
        for sheet in (try? selectedSheets(entry, selectedBlock.map { ["block_id": $0.uuid] } ?? [:])) ?? [] {
            for (id, item) in sheet.json.dictionaryMap("net_ties") {
                guard let tie = item.string("net_tie")?.lowercased() else { continue }
                drawnByTie[tie, default: []].append(["id": id, "sheet": sheet.id, "sheet_index": sheet.index])
            }
        }
        return block.dictionaryMap("net_ties").map { id, item -> JSONDictionary in
            let primary = item.string("net_primary")?.lowercased()
            let secondary = item.string("net_secondary")?.lowercased()
            return [
                "id": id,
                "primary": primary as Any? as Any,
                "primary_name": primary.flatMap { entry.index.net(id: $0)?.name } as Any? as Any,
                "secondary": secondary as Any? as Any,
                "secondary_name": secondary.flatMap { entry.index.net(id: $0)?.name } as Any? as Any,
                "drawn": drawnByTie[id.lowercased()] ?? []
            ]
        }.sorted { ($0.string("primary_name") ?? "", $0.string("id") ?? "") < ($1.string("primary_name") ?? "", $1.string("id") ?? "") }
    }

    @Sendable private static func listHoles(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        // The file says what the hole references; the parsed model says what
        // the padstack made of it.
        let resolved = Dictionary((entry.project.board?.holes ?? []).map { ($0.id.lowercased(), $0) },
                                  uniquingKeysWith: { first, _ in first })
        return try boardJSON(entry).dictionaryMap("holes").map { id, item -> JSONDictionary in
            let hole = resolved[id.lowercased()]
            let placement = item.dictionary("placement") ?? [:]
            let shift = placement["shift"] as? [Any] ?? []
            let net = item.string("net")?.lowercased()
            var json: JSONDictionary = [
                "id": id,
                "x_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(shift.first ?? 0)),
                "y_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(shift.count > 1 ? shift[1] : 0)),
                "angle_deg": HorizontalDispatchJSON.degrees(placement.int("angle") ?? 0),
                "padstack": item.string("padstack") as Any? as Any,
                "net": net as Any? as Any,
                "net_name": net.flatMap { entry.index.net(id: $0)?.name } as Any? as Any,
                // Horizon plates a hole by giving it a net; one without is a
                // mounting hole.
                "plated": net != nil
            ]
            if let hole {
                json["diameter_mm"] = HorizontalDispatchJSON.mm(hole.diameter)
                json["length_mm"] = hole.length.map { HorizontalDispatchJSON.mm($0) } as Any? as Any
                json["shape"] = hole.shape.rawValue
            }
            return json
        }.sorted { ($0.string("id") ?? "") < ($1.string("id") ?? "") }
    }

    @Sendable private static func listKeepouts(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let json = try boardJSON(entry)
        let polygons = json.dictionaryMap("polygons")
        return json.dictionaryMap("keepouts").map { id, item -> JSONDictionary in
            let polygonID = item.string("polygon")
            let polygon = polygonID.flatMap { key in polygons.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value }
            let layer = polygon?.int("layer")
            let allLayers = item.bool("all_cu_layers") ?? false
            return [
                "id": id,
                "polygon": polygonID as Any? as Any,
                "layer": allLayers ? NSNull() : (layer as Any? as Any),
                "layer_name": allLayers ? "every copper layer" : (layer.map { HorizontalBoardLayers.name(for: $0) } as Any? as Any),
                "all_copper_layers": allLayers,
                "exposed_copper_only": item.bool("exposed_cu_only") ?? false,
                "keepout_class": item.string("keepout_class") ?? "",
                "types": item["patch_types_cu"] as? [String] ?? [],
                "vertices": (polygon?["vertices"] as? [JSONDictionary] ?? []).map { vertex -> JSONDictionary in
                    let position = vertex["position"] as? [Any] ?? []
                    return ["x_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(position.first ?? 0)),
                            "y_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(position.count > 1 ? position[1] : 0))]
                }
            ]
        }.sorted { ($0.string("id") ?? "") < ($1.string("id") ?? "") }
    }

    /// The board package a read is narrowed to, by its component's refdes or
    /// id, and that package's pads by uuid with their names.
    private static func packageFilter(_ entry: HorizontalDispatchProjectEntry, _ params: JSONDictionary)
        throws -> (component: HorizontalDesignComponent, package: String, pads: [String: String])? {
        guard let reference = params.string("component"), !reference.isEmpty else {
            guard params["pads"] == nil, params["connected"] == nil else {
                throw HorizontalDispatchError.invalidParams("pads and connected narrow a component's tracks; pass component too.")
            }
            return nil
        }
        let component = try HorizontalDispatchValidation.component(reference, index: entry.index)
        guard let package = component.boardPlacement?.instanceID.lowercased(), !package.isEmpty else {
            throw HorizontalDispatchError.notFound("\(component.refdes) is not placed on the board.")
        }
        var pads = [String: String]()
        for terminal in component.physicalTerminals {
            if let id = terminal.string("id")?.lowercased() { pads[id] = terminal.string("name") ?? id }
        }
        return (component, package, pads)
    }

    /// The tracks ending on a package's pads, or with `connected` every track
    /// copper joins to them: out through junctions and the vias on them, and
    /// stopping at any other pad, which is where one net's copper meets the
    /// next part.
    private static func trackIDs(onPads pads: Set<String>, tracks: [String: JSONDictionary], connected: Bool) -> Set<String> {
        func end(_ track: JSONDictionary, _ key: String) -> (pad: String?, junction: String?) {
            let endpoint = track.dictionary(key)
            return (endpoint?.string("pad")?.lowercased(), endpoint?.string("junc")?.lowercased())
        }
        var found = Set<String>()
        var byJunction = [String: [String]]()
        for (id, track) in tracks {
            for key in ["from", "to"] {
                let (pad, junction) = end(track, key)
                if let pad, pads.contains(pad) { found.insert(id) }
                if let junction { byJunction[junction, default: []].append(id) }
            }
        }
        guard connected else { return found }
        var pending = Array(found)
        while let id = pending.popLast() {
            guard let track = tracks[id] else { continue }
            for key in ["from", "to"] {
                guard let junction = end(track, key).junction else { continue }
                for next in byJunction[junction] ?? [] where found.insert(next).inserted { pending.append(next) }
            }
        }
        return found
    }

    @Sendable private static func listTracks(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let wanted = try netFilter(entry, params)
        let layer = params.int("layer")
        // The file says what an end lands on; the parsed model says where that
        // ended up, so the two are joined by id.
        let resolved = Dictionary(uniqueKeysWithValues: (entry.project.board?.tracks ?? []).map { ($0.id.lowercased(), $0) })
        let tracks = try boardJSON(entry).dictionaryMap("tracks")
        var onPads: Set<String>?
        if let filter = try packageFilter(entry, params) {
            var pads = Set(filter.pads.keys)
            if let names = params["pads"] as? [String] {
                pads = try Set(names.map { name in
                    let matches = filter.pads.filter { $0.key == name.lowercased() || $0.value.caseInsensitiveCompare(name) == .orderedSame }
                    guard matches.count == 1, let pad = matches.first?.key else {
                        throw matches.isEmpty
                            ? HorizontalDispatchError.notFound("No pad \(name) on \(filter.component.refdes). Pads: \(filter.pads.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.joined(separator: ", ")).")
                            : HorizontalDispatchError.ambiguous("More than one pad of \(filter.component.refdes) is called \(name); use its uuid.", candidates: Array(matches.keys))
                    }
                    return pad
                })
            }
            let keyed = Dictionary(tracks.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
            onPads = trackIDs(onPads: Set(pads.map { "\(filter.package)/\($0)" }), tracks: keyed, connected: params.bool("connected") ?? false)
        }
        let region = try HorizontalDispatchBoardGeometry.region(params)
        let matched = tracks.compactMap { id, item -> JSONDictionary? in
            guard onPads?.contains(id.lowercased()) ?? true else { return nil }
            if let region {
                guard let segment = resolved[id.lowercased()],
                      HorizontalDispatchBoardGeometry.reaches(.path(segment.pathPoints, halfWidth: segment.width / 2), into: region) else { return nil }
            }
            let netID = resolved[id.lowercased()]?.netID?.lowercased()
            guard wanted == nil || wanted == netID else { return nil }
            let trackLayer = item.int("layer")
            guard layer == nil || layer == trackLayer else { return nil }
            var json: JSONDictionary = [
                "id": id,
                "net": netID as Any,
                "net_name": netID.flatMap { entry.index.net(id: $0)?.name } as Any,
                "layer": trackLayer as Any,
                "layer_name": trackLayer.map { HorizontalBoardLayers.name(for: $0) } as Any,
                "width_mm": HorizontalDispatchJSON.mm(item.double("width") ?? 0),
                "locked": item.bool("locked") ?? false,
                "from": trackEndpoint(item.dictionary("from"), entry: entry),
                "to": trackEndpoint(item.dictionary("to"), entry: entry)
            ]
            if let segment = resolved[id.lowercased()] {
                json["from_mm"] = HorizontalDispatchJSON.point(segment.from)
                json["to_mm"] = HorizontalDispatchJSON.point(segment.to)
            }
            return json
        }.sorted { ($0.string("net_name") ?? "", $0.string("id") ?? "") < ($1.string("net_name") ?? "", $1.string("id") ?? "") }
        let limit = readLimit(params)
        var reply: JSONDictionary = ["total": matched.count, "truncated": matched.count > limit, "tracks": Array(matched.prefix(limit))]
        if matched.count > limit { reply["note"] = Self.truncationNote(shown: limit, of: matched.count, what: "tracks", filters: "net, layer, component or region") }
        return reply
    }

    /// Where a package sits on the board: its courtyard outlines, or the box
    /// its pads fill when it has no courtyard.
    static func packageArea(_ package: String, board: HorizontalBoard) -> [[HorizontalPoint]] {
        let courtyard = board.packagePolygons.filter { polygon in
            polygon.id.lowercased().hasPrefix(package + "/")
                && polygon.layer.map { [HorizontalBoardLayers.topCourtyard, HorizontalBoardLayers.bottomCourtyard].contains($0) } == true
        }.map { $0.renderVertices(arcPrecision: 24) }.filter { $0.count >= 3 }
        if !courtyard.isEmpty { return courtyard }
        let pads = board.packagePads.filter { $0.id.lowercased().hasPrefix(package + "/") }.flatMap { $0.renderVertices(arcPrecision: 24) }
        guard !pads.isEmpty else { return [] }
        let box = HorizontalRect(points: pads)
        return [[HorizontalPoint(x: box.minX, y: box.minY), HorizontalPoint(x: box.maxX, y: box.minY),
                 HorizontalPoint(x: box.maxX, y: box.maxY), HorizontalPoint(x: box.minX, y: box.maxY)]]
    }

    @Sendable private static func listVias(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let wanted = try netFilter(entry, params)
        let resolved = Dictionary(uniqueKeysWithValues: (entry.project.board?.vias ?? []).map { ($0.id.lowercased(), $0) })
        let area = try packageFilter(entry, params).map { filter in
            entry.project.board.map { packageArea(filter.package, board: $0) } ?? []
        }
        let region = try HorizontalDispatchBoardGeometry.region(params)
        let matched = try boardJSON(entry).dictionaryMap("vias").compactMap { id, item -> JSONDictionary? in
            let via = resolved[id.lowercased()]
            if let region {
                guard let via, HorizontalDispatchBoardGeometry.reaches(.disc(via.position, radius: via.size / 2), into: region) else { return nil }
            }
            if let area {
                guard let via, area.contains(where: { HorizontalBoardOutlines.contains(via.position, in: $0) }) else { return nil }
            }
            let netID = via?.netID?.lowercased()
            guard wanted == nil || wanted == netID else { return nil }
            var json: JSONDictionary = [
                "id": id,
                "net": netID as Any,
                "net_name": netID.flatMap { entry.index.net(id: $0)?.name } as Any,
                "junction": item.string("junction") as Any,
                "padstack": (item.string("padstack") ?? via?.padstackID) as Any? as Any,
                "definition": (item.string("definition") ?? via?.definitionID) as Any? as Any,
                "source": item.string("source") ?? "padstack",
                "from_rules": item.bool("from_rules") ?? false,
                "net_pinned": item.string("net_set") != nil,
                "locked": item.bool("locked") ?? false
            ]
            // Horizon gives a via its rule's padstack and parameters when its
            // rules are applied, not when it opens the board: until then a
            // via that takes its shape from the rules but leaves a size out of
            // its parameters is drawn, as here, with its padstack's default.
            let fromRules = item.string("source") == "rules" || (item.string("source") == nil && item.bool("from_rules") == true)
            let stated = item.dictionary("parameter_set") ?? [:]
            let missing = ["via_diameter", "hole_diameter"].filter { stated[$0] == nil }
            if fromRules, !missing.isEmpty {
                json["unresolved"] = true
                json["note"] = "It takes its shape from the via rules but its parameters leave out \(missing.joined(separator: " and ")), so it has its padstack's default there, as Horizon draws it until the rules are applied; a change to the via rules gives it the parameters of the rule that matches its net."
            }
            if let via {
                json["x_mm"] = HorizontalDispatchJSON.mm(via.position.x)
                json["y_mm"] = HorizontalDispatchJSON.mm(via.position.y)
                json["size_mm"] = HorizontalDispatchJSON.mm(via.size)
                json["hole_mm"] = via.holeSize.map { HorizontalDispatchJSON.mm($0) } as Any
                json["layers"] = via.connectedLayers
            }
            return json
        }.sorted { ($0.string("net_name") ?? "", $0.string("id") ?? "") < ($1.string("net_name") ?? "", $1.string("id") ?? "") }
        let limit = readLimit(params)
        var reply: JSONDictionary = ["total": matched.count, "truncated": matched.count > limit, "vias": Array(matched.prefix(limit))]
        if matched.count > limit { reply["note"] = Self.truncationNote(shown: limit, of: matched.count, what: "vias", filters: "net, component or region") }
        return reply
    }

    @Sendable private static func listTexts(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let wanted = try selectedSheets(entry, params)
        // A symbol's smashed texts are listed on request, marked with the
        // symbol they belong to, so a caller can see why they are not free to edit.
        let owner = try componentFilter(entry, params)
        let needle = params.string("text").flatMap { $0.isEmpty ? nil : $0 }
        let smashed = owner != nil || (params.bool("smashed") ?? (needle != nil))
        // What each sheet draws, by text id: a smashed "$REFDES" shows the
        // part's reference.
        var drawnBySheet = [String: [String: String]]()
        for sheet in entry.project.schematics.flatMap(\.schematic.sheets) {
            var drawn = [String: String]()
            for text in sheet.texts + sheet.symbolTexts { drawn[text.id.lowercased()] = text.text }
            drawnBySheet[sheet.id.lowercased()] = drawn
        }
        return wanted.flatMap { sheet -> [JSONDictionary] in
            var ownerBySymbol = [String: String]()
            let symbols = sheet.json.dictionaryMap("symbols")
            for (symbolID, symbol) in symbols {
                for id in symbol["texts"] as? [String] ?? [] { ownerBySymbol[id.lowercased()] = symbolID }
            }
            let drawn = drawnBySheet[sheet.id.lowercased()] ?? [:]
            return sheet.json.dictionaryMap("texts").compactMap { id, item -> JSONDictionary? in
                guard smashed || item.bool("from_smash") != true else { return nil }
                let symbol = ownerBySymbol[id.lowercased()]
                let refdes = symbol.flatMap { symbols[$0]?.string("component") }.flatMap { entry.index.component(id: $0)?.refdes }
                if let owner, refdes?.caseInsensitiveCompare(owner) != .orderedSame { return nil }
                let text = item.string("text") ?? ""
                let shown = drawn[id.lowercased()].flatMap { $0 == text ? nil : $0 }
                if let needle, !text.localizedCaseInsensitiveContains(needle), shown?.localizedCaseInsensitiveContains(needle) != true {
                    return nil
                }
                let placement = item.dictionary("placement") ?? [:]
                let shift = placement["shift"] as? [Any] ?? []
                var json: JSONDictionary = [
                    "id": id,
                    "sheet": sheet.id,
                    "sheet_index": sheet.index,
                    "text": text,
                    "x_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(shift.first ?? 0)),
                    "y_mm": HorizontalDispatchJSON.mm(JSONHelper.doubleValue(shift.count > 1 ? shift[1] : 0)),
                    "angle_deg": HorizontalDispatchJSON.degrees(placement.int("angle") ?? 0),
                    "mirror": placement.bool("mirror") ?? false,
                    "size_mm": HorizontalDispatchJSON.mm(item.double("size") ?? 1_000_000),
                    "width_mm": HorizontalDispatchJSON.mm(item.double("width") ?? 0),
                    "origin": item.string("origin") ?? "center",
                    "font": item.string("font") ?? "simplex",
                    "from_smash": item.bool("from_smash") ?? false
                ]
                json["symbol"] = symbol as Any
                if let shown { json["drawn"] = shown }
                if let refdes { json["refdes"] = refdes }
                // Free text names no part; the closest one is the best guess
                // at what it describes, and none nearby marks a stray note.
                if symbol == nil,
                   let near = HorizontalSchematicTextProximity.nearest(to: HorizontalSchematicTextProximity.position(of: item),
                                                                       symbols: symbols, pool: entry.poolIndex) {
                    let componentID = symbols[near.id]?.string("component")?.lowercased()
                    json["near_symbol"] = ["symbol": near.id, "refdes": componentID.flatMap { entry.index.component(id: $0)?.refdes } as Any,
                                           "distance_mm": HorizontalDispatchJSON.mm(near.distance)] as JSONDictionary
                }
                return json
            }.sorted(by: textOrder)
        }
    }

    @Sendable private static func listParts(_ session: HorizontalDispatchSession, _ params: JSONDictionary) throws -> Any {
        let entry = try session.entry(for: params)
        let scope = params.string("scope") ?? "project"
        guard ["project", "pools", "all"].contains(scope) else {
            throw HorizontalDispatchError.invalidParams("scope must be project, pools, or all.")
        }
        let projectPoolURL = entry.project.poolDirectory.map {
            entry.project.baseURL.appendingPathComponent($0, isDirectory: true).standardizedFileURL
        }
        // Every scope scans the pools, so each row can name every pool holding
        // the part: a project row would otherwise lose where a cached part came
        // from. Scans are cached per pool. A project with no pool to start from
        // still lists its parts.
        let urls = scope == "project"
            ? ((try? HorizontalDispatchPool.poolURLs(for: entry)) ?? [])
            : try HorizontalDispatchPool.poolURLs(for: entry)
        let (items, _, inProject) = HorizontalDispatchPool.scan(urls)
        let holders = HorizontalPoolLibrary.holders(items)
        var rows = [JSONDictionary]()
        if scope != "pools" {
            let poolName = projectPoolURL.map { HorizontalPoolRegistryStore.poolInfo(at: $0).name } ?? ""
            rows = entry.project.poolParts
                .sorted { $0.mpn.localizedStandardCompare($1.mpn) == .orderedAscending }
                .map { part in
                    partRow(part, poolName: poolName, poolURL: projectPoolURL,
                            pools: HorizontalPoolLibrary.pools(holding: HorizontalPoolLibraryItem.key(.part, part.id),
                                                               own: poolName, holders: holders))
                }
        }
        guard scope != "project" else { return rows }
        let package = HorizontalDispatchPool.packages(items)
        // The base pools only: a part the project has cached is listed as its
        // base pool holds it, marked in_project_pool. The project pool is
        // still scanned, since a derived part's base may live only there.
        let projectPool = urls.first?.standardizedFileURL.path
        var seen = Set(rows.compactMap { $0.string("id")?.lowercased() })
        // A flagged base part is left out here as in the project rows, the
        // way Horizon's part browser leaves it out.
        let library = items
            .filter { $0.category == .part && !$0.isBasePart && $0.poolURL.standardizedFileURL.path != projectPool }
            .filter { seen.insert($0.uuid).inserted }
            .sorted { ($0.name.localizedLowercase, $0.uuid) < ($1.name.localizedLowercase, $1.uuid) }
            .map { HorizontalDispatchPool.partRow($0, inProject: inProject, package: package($0), holders: holders) }
        return rows + library
    }

    /// A project part as a list_parts row, with the same keys a base-pool row
    /// has, so a caller reads every row the same way. `pools` names every pool
    /// holding it, the project pool first.
    static func partRow(_ part: HorizontalPoolPart, poolName: String, poolURL: URL?, pools: [String]) -> JSONDictionary {
        var row = partJSON(part)
        row["uuid"] = part.id
        row["kind"] = HorizontalPoolItemCategory.part.rawValue
        row["name"] = part.mpn
        row["detail"] = part.manufacturer
        row["package_id"] = part.packageID ?? NSNull()
        row["pool"] = poolName
        row["pools"] = pools
        row["pool_path"] = poolURL?.path ?? NSNull()
        row["path"] = part.fileURL?.path ?? NSNull()
        row["in_project_pool"] = true
        return row
    }

    static func partJSON(_ part: HorizontalPoolPart) -> JSONDictionary {
        [
            "id": part.id,
            "mpn": part.mpn,
            "manufacturer": part.manufacturer,
            "value": part.value,
            "package": part.packageName,
            "description": part.partDescription,
            "tags": part.tags,
            "entity_id": part.entityID as Any,
            "refdes_prefix": part.refdesPrefix,
            "gate_count": part.gates.count
        ]
    }

    private static func imageJSON(_ image: HorizontalDispatchRender.Image, outputPath: String?) -> JSONDictionary {
        var json: JSONDictionary = ["width": image.width, "height": image.height, "format": "png"]
        if let outputPath, !outputPath.isEmpty {
            let url = URL(fileURLWithPath: (outputPath as NSString).expandingTildeInPath)
            do {
                try image.png.write(to: url)
                json["path"] = url.path
            } catch {
                json["error"] = error.localizedDescription
            }
        } else {
            json["png_base64"] = image.png.base64EncodedString()
        }
        return json
    }

    // MARK: - Export helpers

    private static func exportSection(named name: String) throws -> HorizontalExportSection {
        let normalized = name.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "")
        let aliases: [String: HorizontalExportSection] = [
            "schematicpdf": .schematicPDF, "schematic": .schematicPDF, "pdf": .schematicPDF,
            "bom": .bom,
            "gerber": .gerber, "gerbers": .gerber,
            "odb": .odb, "odb++": .odb,
            "pickandplace": .pickAndPlace, "pnp": .pickAndPlace,
            "boardstep": .boardSTEP, "step": .boardSTEP, "3dmodel": .boardSTEP,
            "boarddrawing": .boardDrawing, "drawing": .boardDrawing,
            "boarddxf": .boardDXF, "dxf": .boardDXF
        ]
        guard let section = aliases[normalized] else {
            throw HorizontalDispatchError.invalidParams("Unknown export section \(name). Known: schematic_pdf, bom, gerber, odb, pick_and_place, board_step, board_drawing, board_dxf.")
        }
        return section
    }

    private static func applyExportOptions(_ options: JSONDictionary?, to settings: inout HorizontalExportSettings) {
        guard let options else {
            return
        }
        if let bom = options.dictionary("bom") {
            if let flag = bom.bool("include_no_populate") { settings.bom.includeNoPopulate = flag }
            if let name = bom.string("filename") { settings.bom.filename = name }
        }
        if let pdf = options.dictionary("schematic_pdf") {
            if let width = pdf.double("minimum_line_width_mm") { settings.schematicPDF.minimumLineWidthMM = width }
            if let name = pdf.string("filename") { settings.schematicPDF.filename = name }
        }
        if let step = options.dictionary("board_step") {
            if let flag = step.bool("include_3d_models") { settings.boardSTEP.include3DModels = flag }
            if let name = step.string("filename") { settings.boardSTEP.filename = name }
            // "none", "outer" (or "top_bottom") or "all".
            if let copper = step.string("copper")?.lowercased() {
                settings.boardSTEP.copperLayers = copper == "top_bottom" ? .outer : HorizontalSTEPCopperLayers(rawValue: copper) ?? .none
            }
            // A size leaves out the models smaller than it in every
            // dimension; 0 keeps them all.
            if let size = step.double("omit_components_smaller_than_mm") {
                settings.boardSTEP.omitSmallComponents = size > 0
                if size > 0 { settings.boardSTEP.minimumComponentSizeMM = size }
            }
        }
        if let gerber = options.dictionary("gerber") {
            if let flag = gerber.bool("zip_output") { settings.gerber.zipOutput = flag }
            if let flag = gerber.bool("remove_individual_files_after_zip") { settings.gerber.removeIndividualFilesAfterZip = flag }
            if let prefix = gerber.string("prefix") { settings.gerber.prefix = prefix }
        }
        if let drawing = options.dictionary("board_drawing") {
            if let flag = drawing.bool("mirrored") { settings.boardDrawing.mirrored = flag }
            if let flag = drawing.bool("reverse_layers") { settings.boardDrawing.reverseLayers = flag }
            // A diameter draws every hole at it; none draws each at its own.
            if let diameter = drawing.double("hole_diameter_mm") {
                settings.boardDrawing.useSpecifiedHoleDiameter = true
                settings.boardDrawing.holeDiameterMM = max(diameter, 0)
            }
            if let name = drawing.string("filename") { settings.boardDrawing.filename = name }
        }
        if let pnp = options.dictionary("pick_and_place") {
            if let flag = pnp.bool("include_no_populate") { settings.pickAndPlace.includeNoPopulate = flag }
        }
    }

    private static func exportStatusName(_ kind: HorizontalExportStatus.Kind) -> String {
        switch kind {
        case .info: "info"
        case .success: "success"
        case .warning: "warning"
        case .error: "error"
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }
}
