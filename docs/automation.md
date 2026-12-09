# Automation: dispatch layer, Python package, MCP server

Horizontal's model, exporters, and checks can be driven without the app. One
JSON-RPC entry point, `HorizontalDispatch.call`, serves every headless front
end, and each front end is a thin adapter over it:

| Front end | Where | How it reaches the dispatcher |
|---|---|---|
| `horizontal` command line tool | `Sources/HorizontalCLI` | links `HorizontalNative`, calls it directly |
| `libHorizontalPy.dylib` | `Sources/HorizontalPy` | exports `horizontal_call` / `horizontal_free` (C ABI) |
| `horizontal` Python package | `python/horizontal` | loads the dylib with ctypes, or spawns `horizontal serve` |
| `horizontal-mcp` server | `python/horizontal/mcp_server.py` | the Python package, framed as MCP tools for Claude Code |
| The app | `Sources/HorizontalNative/Dispatch` | the same table, served over authenticated loopback for live state |

The engine is the app's own Swift code. `Sources/HorizontalNative` is a
library target in `Package.swift` (the `@main` App file is excluded and only
the Xcode app target compiles it), so the dispatch code lives inside that
module with internal access to the model, and nothing was duplicated.

## Build

    swift build -c release --product HorizontalPy && swift build -c release --product horizontal
    cd python && uv sync

`make native` does the first line. The Python package finds the dylib in the
checkout's `.build/` (release before debug) or at `HORIZONTAL_DYLIB`.

## Methods

Every request is `{"jsonrpc": "2.0", "id": …, "method": …, "params": {…}}`.
Methods that act on a project take the `handle` that `open_project` returned.
`horizontal methods` prints the live list with parameters.

Native API 2 adds explicit source contexts, snapshot/revision metadata,
guarded edits and recoverable transactions. MCP success results use
`{data, meta}` envelopes; every design edit requires `expected_revision` and
`operation_id`. What this surface does not yet reach is surveyed in
[the completeness plan](mcp-completeness-plan.md).
See [the API 2 and analysis guide](mcp-analysis.md) for migration,
connection diagnostics, typed models, numerical tools and operational limits.

| Method | What it answers |
|---|---|
| `version`, `methods` | API version; the build's executable, its path and modification time, and in an app its `.app` `bundle` and `bundle_version`, which tell an installed copy from an Xcode build; and `ops`/`ops_digest` fingerprinting the edit vocabulary; the method table |
| `open_project`, `new_project`, `close_project`, `reload_project`, `list_projects` | project handles; opening a path twice returns the same handle; `new_project` writes the template to a path that does not exist yet: a 50 mm square board, the middle of its left edge at the origin, with a GND plane on each side, poured, and a GND via in its middle, which checks clean, or with `blank_board` a board of nothing, for a design that brings its own |
| `save` | writes an open document to its file; a disk context reports `saved: false` because its edits were already written |
| `project_info`, `project_files` | blocks, sheets, counts, diagnostics; files in the captured source |
| `freeze_project`, `analysis_snapshot`, `transaction_status` | immutable read context; electrical evidence; mutation receipt lookup — `committed`, `not_committed` with the error, or `unknown` when the document never saw that id |
| `list_sheets` | sheets in the PDF exporter's page order |
| `list_components`, `get_component` | components with part details; one component with every pin, its net, symbol and board placements. In a hierarchical design an instance's refdes or flat uuid reads as that instance: its refdes, package and pins on the flattened nets, with `instance` and `instance_of` |
| `list_nets`, `get_net`, `netlist` | nets with class and flags, their routed length (`routed_length_mm`, every track on the net, arcs along their circles) and, for a net in a differential pair, its `diffpair` (partner name, id, and whether it is the primary); one net with its pins, routing counts, and airwire geometry; the whole netlist. A top block net's pins are the flattened design's, each instance's under its refdes with `instance_id`; `block_ports` names the instance ports wired to a net, and a sub-block's net says its `block`. A name a sub-block and the top block share is the top block's |
| `bom` | grouped the way the BOM exporter groups; a part flagged `exclude_bom` (a test pad, a mounting hole) is left out, as Horizon leaves it out, and so is a component with no part; `excluded` and `without_part` name those components |
| `list_symbols` | symbol instances on the sheets: component, gate, placement, and the instance id the schematic ops take |
| `list_junctions` | schematic junction IDs, positions, resolved nets and sheet identities for wire endpoints |
| `list_net_lines` | the wires on the sheets, with what each end connects — a symbol pin (with its name), a junction, a bus ripper or a block port — and where each end is (`from_mm`, `to_mm`) |
| `find_dangling` | drawing that connects nothing: wiring islands that reach no pin, port or bus ripper (even when a label or power symbol names a net), wire ends stopping at a bare junction, and wires whose ends name nothing — with ids and positions |
| `find_overlaps` | what looks connected and is not: a wire over a pin it does not end on, a junction on a pin with no wire to it, junctions on one spot no wire joins, and a wire ending part way along another |
| `list_tracks`, `list_vias` | copper, filtered by net or layer; a track end is a pad (naming the component) or a junction, and `locked` says whether the app's Lock holds it. Both wrap their answer in `total`/`truncated`, because a board has thousands |
| `list_pads` | pads as the board draws them, turned and flipped: `at_mm`, the box the copper fills, the padstack's size, layers, net, the solder mask opening and how far it reaches outside the copper, holes, and the vias standing in each with whether they are on its centre. `get_component` with `include_pads` carries the same rows |
| `items_near` | what is round a point, or in a box, on each layer: tracks, vias, pads, fills, unplated holes, keepouts and the board's edge, each with its id, net, layers and its copper's distance from the point. `list_tracks` and `list_vias` take the same `region` |
| `probe_clearance` | whether candidate vias, tracks or parts would fit, many a call, without building ops: the tightest gap on each layer and the item that sets it, and every gap the rules would refuse |
| `find_via_sites` | the legal positions for a via of a net round a point, each tested on every layer the via reaches, nearest first, with the connected areas of legal positions; or the nearest miss and what blocks it. Positions in a pad of the net are counted, and listed only with `via_in_pad` |
| `find_path` | one connection searched on a fine grid against exact shapes, on one layer or several joined by vias, and not committed: the path with the ops that draw it, or `blocked_by`, the items bounding what it could reach from each end. It places no via in a pad of the net unless `via_in_pad` |
| `channel_capacity` | along a line across a corridor, the stretches a track's centre may lie on and how many tracks fit in each, layer by layer |
| `escape_analysis` | for a part's pad field or a region: the gates in its perimeter and what each holds, the gates each net reaches, whether all can get out at once, and which pairs of nets cannot share a layer |
| `find_stubs` | dead-end runs of track with what each end touches, vias joined on fewer than two layers, tracks inside one pad. `check` warns of each run with `dead_end` true, as the app's rules check does, but one that ends where a connection line starts |
| `list_net_labels`, `list_power_symbols` | what names a net on a page, with the ids their remove ops take |
| `list_block_instances` | the blocks this block uses, their wired ports, and where each is drawn; for the top block's instances, `board`: how many of its parts are placed, the instances laid out like it (`in_sync_with`) and the parts that differ from each (`differs_from`) |
| `autoroute` | best-effort automatic routing of one net's airwires |
| `list_board_texts`, `list_dimensions` | board text and dimensions; a dimension reports `measures_mm`, worked out for its mode. The reference designators smashed out of packages are left out unless `smashed`, each with the `refdes` of its part; `component` keeps one part's; a text that draws something other than it stores (`$RD`, `$project_title`) gives it as `drawn`; `text` keeps texts containing it as stored or as drawn, smashed ones included unless `smashed` is false |
| `export_settings` | the export settings Horizon EDA keeps in the project — Gerber, ODB, pick-and-place, STEP, board PDF, BOM, schematic PDF — as stored, or null where there are none. Horizontal's own `export` names its files after the project file and does not read them |
| `list_buses`, `list_net_ties` | buses with their members, net ties with the nets they join, and where each is drawn |
| `undo` | takes back the last step on the document's own undo stack, or puts one back |
| `show_panes`, `show_sheet`, `show_layers`, `zoom` | show these panes in the app's window and hide the rest; show a schematic sheet by index, name or id; show a board layer view (`top_placement`, `top_silkscreen`, `top_routing`, the bottom three, `top_view` and `bottom_view` — the side seen from that side, mirrored for the bottom — `flip_view`, the side-less `placement`, `silkscreen`, `routing` for whichever side is up, `all`, `copper_only`, `clean`); zoom a pane's view about its centre by a factor. `zoom_to` reveals a pane or a sheet only on the way to something in it, and turns a sided board view over to a part on the far side |
| `list_holes`, `list_keepouts` | holes through the board and the areas copper may not enter |
| `list_planes`, `list_polygons` | copper pours (and whether each is actually filled) and board polygons; layer 100 is the outline |
| `board_rules` | the design rules as data — one entry per rule, not per kind — the net classes they select, and the stackup |
| `get_pool_item` | one pool item's own JSON — the bytes `pool_write` takes back. `pool_write` also takes `{"from": uuid, "patch": {...}, "uuid"?}`: that item merged with the patch as RFC 7396 merges (objects key by key, `null` removing a key), written over it or, under a new `uuid`, beside it |
| `pour_planes` | fills every plane, as Update All Planes does |
| `sync_block_layout` | Copy Layout to Other Instances: lays other instances of a block (`targets`, default all) out as `source` is, each where it is |
| `list_texts` | free text on the schematic sheets, with the ids the text ops take; texts smashed out of symbols only with `smashed` or in a `text` search, each with its part's `refdes`, or only one part's with `component`; `drawn` and `text` as for `list_board_texts` |
| `list_parts` | parts the project can use; `scope` widens it from the project pool to the pools it draws from. Every row's `pools` names each pool holding the part, its own first, so a cached part says where it came from. A part flagged `base_part` is left out, as Horizon's part browser leaves it out, and `search_pool` marks it `base_part`. The MCP tool also takes `pool` (only the parts one pool holds) and `fields`, which refuses a key no row has and names the keys there are |
| `search_pool` | search those pools by name, description, manufacturer, tag, uuid or a part's value, filtered by item kind. A quantity matches however it is written — `2.2 µF`, `2u2`, `2200nF` — against a part's value, description words or parametric data. A part row has the keys a `list_parts` row has, its `package` and `package_id` a derived part's taken from its base, and `package` (a name such as `C0402`, or a uuid) keeps only the parts in it. Every item's `pools` names each searched pool holding it. Rows name what they use — a symbol its `unit_id` and `unit`, an entity its `unit_ids`, a derived part its `base_id`, a package its `padstack_ids` — and `uses` (the items naming one: a unit's symbols and entities, an entity's parts, a padstack's packages) and `used_by` (the items one names) follow those links, by uuid or 8+ leading digits |
| `import_pool_part` | copy a part and its whole dependency chain from a base pool into the project pool cache |
| `board_info` | bounds, stackup, drawing layers, object counts |
| `recompute_connectivity` | the editor's post-edit connectivity pass, in memory |
| `check` | see below |
| `export` | the app's exporters into a directory outside the project. The reply's `checks` counts what `check` finds in the design exported (`ok`, and `counts` by level), and `note` says so when there are errors or warnings; the files are written either way. Beside the files it leaves `.horizontal-export.json`, the record of the design each section was made from, which the app reads when the project closes to tell whether the files are out of date; `files` leaves it out |
| `render_sheet`, `render_board` | PNG, base64 or written to a path, via the PDF exporters and Core Graphics; `region` renders part of a sheet or board. A sheet is drawn as its own PDF page; a sub-block's, as the page of the `instance` asked for (the first by default), `page` and `instance` saying which. A board render draws the package, assembly and courtyard layers as outlines, so the pads and tracks under a package body show |
| `list_groups` | Horizon groups (sub-circuit instances) with members by tag and placement |
| `zoom_to`, `render_viewport` | Live channel: frame a component or net in a pane, or with `pane: "all"` in every showing pane that can show it, the 3D view included; render what a pane shows |

Coordinates come back in millimetres; angles in degrees (Horizon stores
1/65536 turns).

Two identities are easy to confuse, so both are spelled out. A symbol on a
sheet is `symbol_instance`; `symbol_id` in a component's symbol list is the
same value under the name it shipped with, and analysis evidence still uses
that one. A package on the board is `package_instance` — the key a track's
`pad` endpoint names — while `package_id` is the pool package it draws.

Every write has a read that names what it wrote. `list_symbols`,
`list_junctions`, `list_net_lines` and `list_texts` cover the schematic ops;
`list_tracks` and `list_vias` cover copper. A write without its read is a
write-only surface: an agent could create a thing and never find it again. Pin names resolve from the placed symbols, and from the
project pool's units for gates without a symbol on any sheet.

### Connectivity on open

The loader's rats' nest is a first pass. The editor re-derives track and via
nets from pad connectivity after every edit and regenerates airwires from
that, and the two can disagree: on Board G the loader reports 628 airwires,
the editor pass 450. `open_project` runs the editor pass so headless answers
match what the app shows after any edit.

Poured plane copper counts: a pad, via or track end of the plane's net
inside one of its fragments on that layer is joined to everything else in
that fragment, so a ground pad under a ground fill has no airwire, and nor
does a track that ends in the fill with no pad or via there. A track end
is on the layers of the tracks that end on it, as Horizon's junction is.
What remains on a plane
net is a pad the fill does not reach or an unpoured plane; `check` reports
those as informational, naming up to three airwires by their ends in natural
order, and anything on a net without a plane as a warning.

### What `check` covers

Load diagnostics, the rules editor's structural validation of the board
rules, unannotated and duplicate reference designators, components without a
part, single-pin and pinless nets, gates with no symbol on any sheet, packages
not placed, and unrouted connections.

It runs Horizon's copper clearance checks too, as the rules window's Apply &
Check and the rules results sidebar do (`HorizontalBoardClearanceCheck`):
copper of two nets — tracks, net ties, pads, through-hole pads, vias, plated
holes and planes' fills — closer on a layer they share than the
`clearance_copper` rule for the two nets and kinds allows, and copper closer
to an unplated hole or the board edge than `clearance_copper_other` allows, or
outside the board. Copper on no net is checked against copper on a net, not
against other copper on none, and a net tie isn't checked against the nets it
ties, as in Horizon. Distances are measured on the copper itself; copper at
exactly the clearance passes. The routing offset is the router's margin and is
not checked. Each finding is one `clearance` error per pair of objects:
`first` and `second` (`type`, `id`, `label`, `net_id`, `net_name`), the
`layer` the numbers are for and every `layers` it is too close on,
`distance_mm`, `clearance_mm`, the `rule` (`kind`, `id`, null for none and
Horizon's 0.1 mm, and `brief`), and `x_mm`/`y_mm` between the nearest points.
Copper text and lines on copper layers aren't checked against copper yet.

Pairs that are one problem are one finding, as the results sidebar lists
them: a text beside a track where it runs into its net's plane is too close
to both, and so is a track to a pad and to the track that ends on it. Pairs
are one problem when they are the same check under the same rule on the same
layers, each side of one is the other's — the same net's copper, or, for what
has no net, a thing of the same kind and label — and the stretches of them
that are too close run within a quarter of a millimetre of each other (or the
clearance, where that is more). The finding is the worst pair's, and lists the
others in `also`, worst first, each with `first`, `second`, `distance_mm`,
`clearance_mm`, `x_mm` and `y_mm`; its detail names the first few.

The other clearance rules come out the same way, with `check` saying which:
`keepout`, copper of a kind a keepout lists, on a layer it keeps out, inside
it or closer than the first `clearance_copper_keepout` rule taking the net and
the keepout's class asks (no rule asks nothing, so only copper inside is
reported then); `same_net`, pads, through-hole pads, vias and unplated holes
of one net, of two kinds, closer than every shared layer's
`clearance_same_net` rule names for the pair (a pair a rule doesn't name isn't
checked); and `silkscreen`, silkscreen closer to the copper its side's solder
mask leaves bare — pads only with the rule's `pads_only` — than
`clearance_silkscreen_exposed_copper` asks, top and bottom each by its own
clearance (Horizon takes the top's for both).

And the rest of Horizon's board checks, one message a finding in the
category of its rule, at Horizon's level, with `check`, `x_mm`/`y_mm`,
`layers`, the `objects` it is about and its `rule`: `track_width`, a track
outside the widths the first track width rule taking its net gives its layer;
`hole_size`, a board, via or pad hole outside the first hole size rule taking
its net; `preflight_checks`, a plane with nothing poured, a package's own text
moved off its side's silkscreen (a warning), a track on no net, a copper
polygon that is neither plane nor keepout, a line or arc on the outline layer,
and an outline Horizon can't make a board of (none, none or two enclosing the
rest, cutouts that cross, a zero-length edge as a warning), its airwires and
its unplaced and partless components being the routing, board and part
messages above; `plane`, overlapping planes whose fill order would leave one
without copper (identical outlines are a warning); `net_ties`, a net tie of
the block not drawn on the board, and one drawn that misses either of its
nets on its layer, or meets one more than once or by less than a disc as wide
as it (warnings); `board_connectivity`, a net whose copper is in more than one
piece, joined only where it touches and through vias and plated holes, and
where a `shorted_pads` rule joins a package's pads, which a plane's unpoured
or orphaned fragments make too; and `height_restrictions`, a package taller on
a side than a height restriction its outline there overlaps, by its 3D
model's heights, with a warning for a package with no outline, no model or no
height on that side, and for a restriction off the package layers. The
preflight, net tie, connectivity and height restriction checks run unless
their rule of one is turned off; Horizon doesn't save the first three, so a
file says nothing of them and they are on.

It also gives the warnings the schematic canvas draws — Horizon's sheet
warnings: Label missing, Pin connected to net, Power sym missing, Pin on Line,
Zero length line, Duplicate net name and the rest — on every sheet of every
block. Each is one `schematic` warning with its `sheet`, `sheet_name`, `x_mm`
and `y_mm`, the canvas's `message`, and the `net`, `refdes` and `pin` it is
about; a sub-block's sheet adds `block`. Like every finding, more than three
with one title are grouped unless `full`.

## Edits

`apply` takes operations as data and writes only the files they touched, in
Horizon's own formatting so a change diffs as the lines it changed. `list_ops`
returns the vocabulary with parameters. Components may be named by reference
designator or id, nets by name or id, pins by name (`EN`), by gate and pin
(`Main/EN`), or by ids. A whole pin name is tried before it is split at a
slash, so `PA13(JTMS/SWDIO)` names that pin; `gate` narrows a name to one gate.

Every mutation takes `detail: "compact"`, which replies with each change's ids,
scalars and counts and leaves out the echoed operations (kept on a dry run,
which is replayed with them), file previews and the project summary. Replies
carry `timing` in milliseconds for the edit, the staged load, the diagnostics
comparison and the commit. A mutation that fails is recorded under its
`operation_id`, so `transaction_status` answers `not_committed` instead of
`unknown`, and the same id may be sent again. A commit that replays the dry
run just made — same revision, same request, its `plan_digest` — installs what
the dry run staged and validated rather than doing it again
(`timing.reused_dry_run`). Such a commit may send the `plan_digest` alone,
without the `ops` (or `pool_write`'s `items`) again: at the revision the dry
run was made at, the digest names its staged plan, and at any other, or once
the plan is no longer kept, it is a `STALE_REVISION` that says so. The last
four dry runs at a revision are kept. A
dry run skips loading the edited project when the batch changes nothing
(`timing.skipped_load`) or comes to the same files as a kept plan
(`timing.reused_load`). A `STALE_REVISION` whose content is unchanged (an edit
and its undo, say) says so with `details.snapshot_matches`, and
`details.retry` says what to send: `resend_at_actual`, the same request at the
`actual` revision, or `dry_run_at_actual` when it carried a `plan_digest`, which
needs a fresh dry run there first. `retryable` stays false, since the request
as sent would be refused again.

| Op | Effect |
|---|---|
| `ensure_component` | Create a block component from a pool part or entity, returning its id; idempotent by id or refdes |
| `remove_component` | Remove the component, its symbols and the net lines on them, its board package (for a sub-block's component, the package of every instance of it), and turn tracks that ended on its pads into junction-ended tracks. The wiring left serving nothing goes too — islands that reach no pin once it is gone, with their labels and power symbols, and dead ends that ran to it — unless `keep_wiring`. `texts_within_mm` also removes free notes within that distance whose nearest symbol was this part's (`list_texts` reports each note's `near_symbol`) |
| `set_value`, `set_refdes`, `set_part`, `set_no_populate` | Component fields; a part swap that changes the entity clears the connections. A part's own value is the one shown, so `warnings` says when it hides one `set_value` set |
| `set_group_tag` | Horizon's group and tag, the fields it uses to copy placement between identical sub-circuits; ids derive from the names |
| `ensure_net`, `rename_net`, `set_net_class`, `retire_net` | Nets. Retiring one drops its connections, block ports and bus members, and the labels, power symbols, wires and junctions drawn for it; board copper on it is counted, and removed with `remove_routing`. A net put in another class, or renamed, takes what the board rules give it there, as a change to the rules is applied: its tracks' widths, its vias' shapes and its planes' settings, where those are the rules' (`tracks_rederived`, `vias_rederived`, `planes_rederived`) |
| `set_diffpair`, `clear_diffpair` | Horizon's Set Diff Pair and Clear Diff Pair: `net` the primary, `partner` the secondary, written as Horizon writes it, a `diffpair` on the primary alone. A net paired with a third is refused until cleared; clearing takes either side out |
| `connect`, `disconnect` | Pin connections; `create_net` makes the net when it is missing. `warnings` says when the pin's pad has tracks on it carrying another net, which now short the two |
| `place_symbol`, `remove_symbol` | Schematic placement: draw a gate on a sheet with the symbol for its unit, move it, or take it off as the app's delete does: the net lines that ended on its pins end on junctions where the pins were, its gate leaves its nets and no-connect marks (`removed.disconnected`), and the wiring left serving nothing goes (`keep_wiring` keeps it). `id` gives a new instance its UUID or a name later ops in the batch use for it; `pin_display_mode` and `display_all_pads` set how its pins are labelled |
| `move_to_other_sheet` | Horizon's Move to other sheet: `items` (anything on a sheet by id, or components by refdes) go onto `to_sheet` with everything drawn connected to them, so nothing is cut — a wire brings the junctions, symbols and ports at its ends, a symbol its texts and wires, a junction its wires, labels, power symbols and graphic lines, until nothing more is reached. They land where they were unless `dx_mm`/`dy_mm`; the reply lists what `moved` by collection and how many were `pulled_in` beyond those named. The schematic's own Move to Other Sheet runs it and starts a move on the other sheet |
| `move_symbols` | Move symbols by `dx_mm`/`dy_mm`, or onto `to_sheet`, with what belongs only to them: islands of wiring that reach only their pins go whole, and in wiring that also reaches pins that stay, the dead-end runs toward their pins go back to where they branch. Labels and power symbols ride on their junctions. A wire to wiring that stays stretches; onto another sheet it is cut, and the reply names each cut end with its net and new position |
| `set_symbol_display` | Change a drawn symbol's `pin_display_mode` or `display_all_pads` — hiding the pad-number list on a multi-pad pin, say |
| `set_custom_value` | What a drawn symbol's `$VALUE` text draws instead of the value, as Horizon's Edit Custom Value sets it: `${value}`, `${mpn}`, `${mfr}`, `${desc}`, `${pkg}` and `${p:<column>}` filled in from the component and its part. `""` or null clears it; `get_component` gives each symbol's `custom_value` and `drawn_value` |
| `draw_net_line` | A wire between typed pin or junction endpoints on one sheet and logical net; retains the legacy pin-to-pin form. A pin end is `{kind: pin, symbol, pin}` or `{kind: pin, component, gate?, pin}`, the pin by name or uuid. A block instance's port is `{kind: port, instance, port}`: the instance by id or refdes, the port by its port net's name or uuid, wherever its block symbol draws it. A junction with no net takes the wire's, and a port on no net is connected to it, as Horizon's wire tool does; a port marked not connected is refused |
| `place_junction`, `set_net_line_endpoint` | Create a schematic junction — reusing one at the point, and giving it the net if it had none, when the batch's name for it then means the one reused — or retarget one end of an existing wire, preserving its identity and net. `place_junction` with the id of a junction that is there moves it, with the wires, labels and power symbols on it. Horizon stores no net on a junction, wire or track: each is on what its wiring or copper reaches (pins, labels, power symbols, ports and bus rippers; pads and vias), so a junction joined to none of those holds the net `place_junction` gives it for the rest of its batch only |
| `remove_net_line`, `remove_junction` | Take a wire off its sheet, or a junction with the wires, labels and power symbols on it (net-less junctions included); junctions left holding nothing go too |
| `prune_sheet` | Clear what a sheet draws for nothing: wires with a dangling end, wiring that reaches no pin and carries no net, labels on no net, symbols of removed components and unused junctions — on one sheet or all. `unanchored` also removes wiring that names a net but reaches no pin (a GND symbol on a stub), `stubs` trims dead-end wire runs back to where they branch |
| `terminate_pin` | A stub wire straight out from a pin, ending in a net label or power symbol that faces away from it; a ground or earth symbol off a pin pointing sideways hangs down, as Horizon draws one. Connects the pin first when it is on no net. `offsheet_refs` is passed to the label |
| `set_no_connect` | Mark pins deliberately unconnected — a connection naming no net, as the app's no-connect tool writes — or clear the mark; `all` takes every pin of a gate or component on no net, or clears every mark, as Horizon's Set all unconnected pins NC and Clear all NC pins do |
| `set_pin_alternate` | Choose what a pin is drawn as — an alternate its unit offers (SPI1_SCK on an MCU port pin), several, a custom name and direction, or back to the primary name — writing the component's `alt_pins` as the app's pin-function menu does; one pin, or `assignments` for many |
| `move_pin_net` | Take a net from one pin of a component to another pin of it that is free — a microcontroller function moved to another pin that offers it. The new pin joins the net, the wires that ended on the old pin end on the new one, and the old pin is left on no net. `function` names the alternate the new pin is drawn as, which the old pin stops showing. Tracks on the old pad are left, and named in the reply's warnings. |
| `remap_part` | Substitute an imported part, preserving connections, symbols, wires and copper atomically. Pins `pin_map` leaves out are matched by gate and pin name, and a single-gate part takes every old gate's pins, the extra gates' symbols coming off with their wiring; a pin on a net with no counterpart is named and nothing changes, while a no-connect mark or chosen alternate on a pin the new part lacks is dropped and named (`no_connects_dropped`, `alternates_dropped`). The same package keeps every pad; otherwise a routed pad whose pin settles nothing goes to the pad of its name. Tracks on pads the new part lacks are refused by name, or removed with `copper: "drop"`; vias under the old footprint are listed |
| `place_power_symbol`, `remove_power_symbol` | The ground or supply marker that says a point is on that net. Placing one marks the net as a power net, because that is what it means; the shape (`gnd`, `dot`, `antenna`, `earth`) belongs to the net, so every symbol on it matches |
| `place_net_label`, `remove_net_label` | Names a net on the page — and, placed on more than one sheet, is how a net spans pages. Placed on a wire of its net it splits the wire and joins it there, as a power symbol does; on a wire of another net, or on a pin's end, it is refused. Given the `id` of a label that is there, it changes that label's orientation, size, `offsheet_refs` or `show_port`, or moves it to `x_mm`, `y_mm` on its sheet; its net stays. On a sub-block's port net, `show_port` is Horizon's Show port: the label reads the port's direction |
| `add_sheet`, `rename_sheet`, `remove_sheet` | Pages. A new page takes the frame (title block) the last page uses, or `frame`; an `index` already taken inserts it there. A sheet with anything drawn on it is refused unless `force` clears it, and a schematic keeps at least one |
| `set_sheet_frame` | A sheet's frame, or `"none"`. The frame must be in the project pool (`frames/cache/`, or the project's own anywhere else under `frames/`), which is where a sheet's frame is drawn from; one only a base pool has is refused with where it is — `get_pool_item` and `pool_write` (or `pool_items`) bring it in. `list_sheets` gives each sheet's frame |
| `place_text`, `remove_text` | Free text on a sheet: write one, or change the text, position, rotation, size, origin or font of one `list_texts` named. An `id` that names no text makes the text under it, so a batch can name one. A text Horizon extracted from a symbol with Smash belongs to that symbol and is refused. The text starts at `x_mm` and runs right, since `origin` places it vertically only; the reply gives the box it covers, `extent_mm`, and the symbols, labels, power symbols and texts it `overlaps` |
| `place_component`, `remove_placement` | Board placement in millimetres and degrees; a placed package moves, an unplaced one gets a package entry the loader completes from the part. A package whose component is in no block any more — `check` reports it, and Horizon EDA leaves it out when it opens the board — has no component to name it by, so `remove_placement` takes its own id, or the component id its refdes text draws. A package with a locked track on one of its pads is not moved: the op is refused, naming the tracks |
| `place_track`, `remove_track`, `set_track_width` | One straight copper segment per op, between pads, junctions or points; a point becomes a junction, and a junction nothing holds any more is removed with the copper that held it. A junction joins only copper on one layer unless a via is on it: a point where only tracks on another layer end gets a junction of its own, and naming such a junction is refused. A locked track is not removed: `remove_track` refuses it, as `remove_via` refuses a locked via or one where a locked track ends, and nothing here unlocks one — a lock set in the app holds until it is lifted there |
| `place_board_text`, `remove_board_text` | Free text on a board layer — silkscreen, assembly, fabrication notes |
| `place_dimension`, `remove_dimension` | A measurement between two points, in distance, horizontal or vertical mode |
| `place_decal`, `remove_decal` | A pool decal on the board, as Design ▸ Place Decal… puts one: `decal` by uuid or a name only one decal has, from the project pool or a pool it draws from (`search_pool` with kind decal), at `x_mm`, `y_mm`, turned by `angle_deg` (R turns it -90), put on the bottom by `flip` (E: mirrored onto the bottom layers, its angle inverted as Horizon's tool inverts it) and scaled by `scale`. A decal from another pool is cached into the project pool's `decals/cache/` with the edit, since the board draws a decal only from there; the reply's `cached` names the files and `extent_mm` gives the box it covers. `remove_decal` takes one off by the `id` `place_decal` gave it; its pool item stays cached until `clean_up_project_pool`, and an id the board has no decal under is refused with the decals it has |
| `add_bus`, `add_bus_member`, `rename_bus_member`, `remove_bus_member`, `remove_bus` | A named bundle the nets in it travel as one line. The nets stay separate nets; the bus is how they are drawn |
| `place_bus_label`, `place_bus_ripper` | Naming a bus on a sheet, and taking one member off it so that net can be wired alone. `place_bus_label` with the `id` of a bus label changes or moves it, as `place_net_label` does |
| `add_net_tie`, `remove_net_tie`, `place_net_tie` | Two nets joined on the board and kept apart in the schematic — a single-point ground join, say |
| `place_hole`, `remove_hole` | A hole through the board, its size taken from a padstack. A hole with a net is plated onto it; one without is a mounting hole |
| `place_keepout`, `set_keepout`, `remove_keepout` | An area copper may not enter, on one layer or on all of them. `types` lists the kinds of copper kept out, of `track`, `pad`, `pad_th`, `via`, `plane`, `text`, `net_tie`, `hole_pth` and `hole_npth`; a new keepout without it keeps out the first five and `hole_pth`, as one defined in the app does. `set_keepout` changes a keepout that is there — its `types`, `keepout_class`, `all_copper_layers` or `exposed_copper_only` — and leaves the rest, its outline included. `list_keepouts` gives each keepout's `types` |
| `set_sheet_index` | Move a sheet to a page number, shifting the pages between; `swap` exchanges it with the page there instead. Page numbers change as a batch adds or moves sheets, so refer to sheets by name or uuid in such a batch |
| `place_polygon`, `remove_polygon` | A closed polygon on a board layer. Layer 100 is the outline — the shape the board is cut to, and a board without one has no shape however complete it otherwise looks |
| `place_plane`, `remove_plane` | A copper pour: a polygon on a copper layer, filled with one net. Defining it does not fill it; `pour_planes` does, and drops fill that reaches nothing on its net |
| `add_block`, `rename_block`, `remove_block` | Blocks themselves, as Horizon's Add Block makes them: files in `blocks/<uuid>/`, one empty sheet, the template symbol. A block still used, or the top one, isn't removed |
| `set_net_port`, `place_block_port`, `remove_block_port` | A sub-block's ports: a net made one (with its direction) or no longer one, and drawn on the block's symbol, keyed by UUID5 of its net as Horizon keys it |
| `set_block_symbol_box` | A sub-block's symbol box, as the app's Edit Block Symbol redraws it: the rectangle's corners moved to `min_x_mm`, `min_y_mm`, `max_x_mm`, `max_y_mm` (a side not given stays), keeping their junctions' and lines' uuids, and `$REFDES` and `$NAME` put 1.25 mm above its top-left and below its bottom-left corner, where Horizon's template has them, unless `move_texts` is false. `fit_ports` runs each side through the inner ends of the ports pointing out of it and puts a side no port points out of `margin_mm` (2.5) beyond the furthest one. A symbol with no drawing gets a box; lines that make no rectangle, and the top block, are refused. The reply gives `box_mm`, `previous_box_mm`, `texts_moved` and `ports_off_box`, the ports whose inner end isn't on the side they point out of |
| `add_block_instance`, `remove_block_instance`, `set_block_instance`, `connect_block_port`, `disconnect_block_port` | Using one block inside another, naming the instance, and wiring its ports to nets here — or marking one not connected with `nc`. Removing an instance takes the board packages of the components it brought, however deep, with it |
| `place_block_symbol`, `remove_block_symbol` | Drawing a block instance on a sheet, with the symbol that block defines for itself |
| `annotate` | Horizon's Annotate over the whole design: refdes numbered from their prefixes, sheet by sheet (`mode`: sequential, sheet_100, sheet_1000; `order`: right_down, down_right; `fill_gaps`, `keep`, `ignore_unknown`), each block instance's components under its own instance mapping. The options default to the schematic's and are kept there |
| `set_stackup` | How many inner copper layers the board has, and the copper and dielectric thicknesses |
| `add_rule`, `set_rule`, `remove_rule` | Board design rules. A rule of a kind gets the defaults the app's own rules editor would give it, with `fields` merged in, and is ordered after its kind's rules; `set_rule` merges fields rather than replacing, an object key by key, and every write is refused unless the app's validator still calls the rules valid — a via rule needs a padstack. A change to the rules is applied to what they shape, as the app keeps them applied: the vias from the via rules take the padstack and parameters of the rule that now matches their net (`vias_rederived`), the vias from a via definition its padstack, parameters and span, the tracks and net ties whose width is the rules' their rule's default (`tracks_rederived`), the planes whose settings are the rules' their plane rule's (`planes_rederived`) |
| `add_net_class`, `rename_net_class` | Net classes. Their electrical parameters live in the board rules, not here. A rule can match a class by its name, so a rename is applied to what the rules shape, as `set_net_class` is |
| `place_via`, `remove_via` | A via on a net at a point, sharing the junction with any copper of its net, or of none, already there; the junctions of tracks on different layers there fold into it, so it joins them. A point where a junction on another net stands is refused, as the via would short the two; in the board editor such a via stands on a junction of its own beside the other. It takes the padstack and size of the first via rule matching its net, as Horizon gives them; `definition` takes a board via definition instead, and `diameter_mm`, `hole_mm` or `padstack` give it a shape of its own. A via a track of the same batch ends on takes its net from its tracks, as one Horizon's router drops does, and follows them when the schematic moves them to another net; one standing alone holds the net it is placed on (Horizon's `net_set`), as a stitching via does. `net_pinned` says which outright, and the reply says which it got; `find_path`'s ops place theirs unpinned |
| `unpin_vias` | Let vias follow their tracks, as the app's Let Vias Follow Their Tracks… does: Horizon's `net_set` comes off every via whose copper, with no pin on it, reaches pads of one net, the one it is pinned to, so no net changes now and the via follows its tracks when the schematic moves them to another net. Horizontal used to pin every via it routed, and Horizon's Place Via pins too, so which pins were meant can't be read from the file: it is never done unasked. A via keeps its pin where it stands alone (`stitching`), where its tracks reach no pad on a net (`no_pad`), where its copper joins several nets (`short`: pads of two nets, or a pad's and another via's pin) and where it is pinned to a net its pads don't give (`conflict`, listed with where it is, to settle by hand). The reply gives `counts` of each, `unpinned` (id, net, position) and `conflicts` (id, `net_set`, `pads_net`, position); with `dry_run` nothing is written. Each via is judged by its own copper, so a pin it takes off in one block instance is not taken off the via laid out like it in another, which may be a conflict: it goes in a batch of its own, which `apply` doesn't sync across block instances |
| `copy_group_layout` | Lay one group out like another: every member with a matching tag gets the same relative placement and rotation around an anchor, and the tracks, junctions and vias inside the source group are cloned onto the target's pads |
| `set_project_meta` | The title-block values — `project_title`, `project_name`, `rev`, `author` and the rest — that `$project_title` and the like stand for on the sheets and the board. They live in the top block; where the schematic keeps its own copy of a key (for the whole schematic or one sheet), that copy changes too, since it wins on the sheets it covers. `null` or `""` removes a key |
| `set_export_settings` | Merge fields into one kind of export settings Horizon EDA keeps (`export_settings` shows them). Only fields the settings already hold, each with a value of the type it has, because Horizon reads them back strictly; a project with none of that kind yet is refused |

### A live edit is autosaved; `save` writes it now

An edit against a document the app has open becomes one undoable step in that
document, and the document autosaves in place as any Mac document does: its
files follow within seconds, and undo still takes the edit back. The result
says `durability: "document"`, meaning the document holds the edit and writes
it itself; `project_info`'s `unsaved_changes` is whether an autosave is still
pending. `save` writes now and checks the file. Call it before the files go
somewhere else — a commit, an export, a build — so they are complete at that
moment rather than mid-autosave. It says `saved: true` once the file holds the
document, and `wrote` whether it had anything left to write. A batch that
changed nothing says `durability: "unchanged"`. A disk edit committed its files
with its transaction, and `save` says so rather than failing.

Saving goes through the document system rather than around it: SwiftUI's
`DocumentGroup` offers no API for it, so the document is found by URL through
`NSDocumentController` and saved as its own Save would, which keeps the
read-only guard, the write notification the pool editors listen for, and the
edited flag all behaving as they do when the user presses Save. Targeting by
URL rather than sending the Save action matters: an automation client is never
the key window.

Two things had to be right for that to work at all. An edit arriving through
the live channel registers its undo with whichever undo manager the view can
reach, and when the app is not frontmost — which is every automation edit —
that is a fallback manager the document system knows nothing about. So the
document was never marked as changed: Save stayed disabled, closing the window
offered no prompt, and `save` wrote nothing while reporting that there was
nothing to write. `applyLiveArchive` now tells the document directly.

And `save` no longer trusts that flag. After saving it captures the file's
snapshot and compares it with the document's; a mismatch is an error naming
both, not a success. The reply's `source` says which context answered — `live`
saved a document, `disk` means the context asked was a disk one whose edits
were already committed, which is the answer to give when the edit went
somewhere else. A live save also lists `leftovers`, the temporary files a
sandboxed safe save left beside the project file, and an empty list means it
looked and found none.

A batch is validated and applied in memory first; a failing operation writes
nothing, and the error names it by its place in the batch — `ops[3]
place_junction: No net NOPE.` — with `op_index` and `op` in its details.

An op that makes something under an id — `place_junction`, `place_symbol`,
`draw_net_line`, `place_text`, `place_board_text`, `place_net_label`,
`place_bus_label`, `place_decal`, `ensure_component`, `ensure_net` and the `add_` ops — may give a short name instead of a UUID
(`"id": "j1"`), and later ops in the batch use the name wherever they refer to
that kind of thing: a wire end's `junction` or `symbol`, a `line`, a
`component` or `net`, the `id` of `remove_text` or `remove_decal`. A name stands only for its own
kind, so a junction called `GND` leaves every net field alone. Each name
becomes a UUID before anything runs, derived from the revision and the name,
so a dry run and its commit agree; the reply's `handles` maps each name to its
UUID, and the normalized operations carry the UUIDs. The text ops make and edit
under one id: one that names a text changes it, one that names none makes the
text under it. When an op fails over something a name stood for, the error
gives the name beside the UUID, and names the earlier op that removed it if
one did (`details.removed_by`): removing a wire takes the junctions it leaves
bare with it. `dry_run` returns normalized operations, changed-file previews and a
plan digest. Disk commits journal all file replacements and recover interrupted
batches; live commits install one undoable archive. Pool items and operations
can share the same batch. The complete staged project is loaded before commit.

Routing here is manual. `place_track` draws the segment it is told to draw; it
does not find a path, and nothing on this surface autoroutes. An agent routes
by reading the airwires from `get_net` and placing the segments itself, and
`check` reports what is still unrouted. Arcs are the app's alone — every track
placed here is straight.

Two refusals are worth knowing about. A track joins its ends, so ends on
different nets would tie those nets together: that is refused rather than
written, and an explicit `net` that disagrees with the ends is refused too.
And nothing guesses a width: `width_mm` may be left out only when a
`track_width` rule takes the net, in which case the change says
`width_from: "track_width rule"`. The width is the one the app's track tool
takes, as Horizon's `BoardRules::get_default_track_width` does: the first
enabled rule by order whose match takes the net (by net, class, name or class
regex, or all), with its default on that layer, and 0.2 mm on a layer the rule
leaves out. `autoroute` takes its width the same way. A track whose width the
rules gave is written with `width_from_net_class` true (Horizon's
`Track::width_from_rules`), as Horizon's router writes a width that isn't
explicit, and one given `width_mm` with it false. A board with no rule taking
the net insists on an explicit width rather than inventing a plausible one.

On the schematic the ops cover components, wires, free text, net labels, power
symbols, buses with their labels and rippers, net ties, blocks with their
ports and instances, and the sheets themselves, and `set_project_meta` sets the
title-block values; a block symbol's drawing, a sheet's own title-block values
and its drawn lines, arcs and pictures are still the app's alone.

The bus, ripper, net-tie and block ops run the other way round too: the app's
own Design ▸ Place Bus Label, Place Bus Ripper and Tie Nets, and the
navigator's New Block, Rename Block and Delete Block, Place Block and the
block symbol editor's Port Nets are these operations, applied to the open
document. Those objects belong to the block as much as to a
sheet, and the writer behind the canvas can update an entry but never create
one, so the tools use this vocabulary rather than a second one that would have
to agree with it.

Net labels and power symbols both sit on a junction, and both share one with
anything already at that point rather than stacking. Removing either takes the
junction with it when nothing else needs it — the same rule the copper ops
follow.

A part derived from another reads through it everywhere — searches, part
lists, component details, the BOM and pick-and-place, refdes prefixes — by
Horizon's rules (`pool/part.cpp`): an attribute flagged inherited is the
base's whatever copy the file stores, entity and package are the base's,
tags add the base's with `inherit_tags`, and a flag or prefix set to inherit
is the base's. Parametric data is never inherited.
`HorizontalPartRecord.resolved` is the one place this is worked out.

Three things to know. Horizon shows a part's own value over the component's,
so `set_value` on a part-backed component warns that it does not show, with
the `search_pool` that finds parts of that value in the component's package. A
component created through the netlist alone is drawn on no sheet, which
`place_symbol` fixes and `check` reports until it is. And a project an editor
has open cannot be edited on disk: see below.

### One block at a time

`apply` edits one block: the top one unless `block` names another, and the
result says which. Blocks are named by the name in their block file, the way
`list_sheets` reports them, and their file's name still names one — though in
Horizon's own layout every block's file is `block.json`. A sub-block has no board — its components are instantiated
wherever that block is used, so there is no single package to place for them —
so its board file is not even loaded and every board operation on one fails
saying why.

The two halves disagree on scope, deliberately: **writes are scoped to one
block, reads are not.** `list_nets` and `list_components` report the whole
project, so an edit made in a sub-block is visible in a read that names no
block at all. `written` in the result says which file actually changed.

`add_block` makes a block to use: run the next batch with `block` naming it
to give it parts, `set_net_port` and `place_block_port` to give it ports, and
`set_block_symbol_box` (with `fit_ports`) to size its symbol's box to them. Then
`add_block_instance` uses it inside another block — refused when it already
uses that block, however deep, since a block can't contain itself — and writes
the top block's `block_instance_mappings` entry for every new instance path,
which Horizon's board reads. `connect_block_port` wires its ports to nets here,
and `place_block_symbol` draws it — using the symbol that block defines for
itself, so a block with no `symbol_filename` cannot be drawn and says so rather
than inventing a shape. `set_net_port` with `is_port: false` and
`remove_block_port` do what Horizon does to a port that goes: the instances'
connections to it and the wires that ended on it go too.

A sub-block's component is one component of its block, with that block's own
refdes (usually `C?`); each instance of the block uses it under a refdes of its
own, which the top block's `block_instance_mappings` keep and `set_refdes` and
`set_no_populate` set with `instance` (`I1`, or `I1/I2` for an instance inside
one) on the sub-block, as `annotate` sets them all. The board, the BOM and
`check` are the flattened design's, as Horizon's: an instance's component is on
the board under the uuid Horizon derives from its instance path, and its nets
there are named for the path (`I1/Out`). `list_components` and `get_component`
give a sub-block component's `instances`, each with its refdes and package;
`place_component` takes one by that uuid or refdes.

The schematic PDF `export` writes is Horizon's too: page by page, each sheet of
the top block followed by the sheets of the blocks drawn on it in their
instances' refdes order, so a block used three times prints three times, each
under its instance's refdes. Frames number the pages across the design
(`$sheet_idx/$sheet_total`), each block symbol links to its instance's first
page, and the outline nests the instances under the sheets they are drawn on.

### Block instances laid out alike

Horizon's board is flat: an instance's parts are packages like any other, and
nothing in its files says that two instances are laid out alike or should
stay so. Horizontal works that out from the board each time and stores
nothing: two instances of a block are laid out alike where one rigid motion
(a shift, a turn, maybe a flip to the other side) takes most of one's parts
onto the same parts of the other (`HorizontalBlockLayoutMatch`). Its parts
that the motion takes elsewhere differ, and stay the instance's own. An
instance's own copper is what its pads join and nothing outside it does: a
stub, a via off its pad, a track between two of its parts, but not a trunk that
reaches another part's pad.

`apply` and `autoroute` make a batch's edit of one instance in the instances
laid out like it, through the motion between them, before anything is loaded
or kept (`HorizontalDispatchBlockSync`): a part moved, turned, flipped, placed
or taken off, a flag set, its own copper added, moved, reshaped or deleted.
The reply's `synced` says which instances and how much, and `skipped` names a
fixed part or locked track or via it left. An instance moved as a whole moves
nothing else. What it writes is only those changes: every other byte of the
board file stays as the batch left it, and copies take ids derived from what
they copy and where, so a dry run shows the sync and its commit writes the
same. A batch that changes two instances laid out alike in ways that disagree
is refused (`INVALID_ARGUMENT`, `reason: block_sync_conflict`), naming them;
`sync: false` edits each instance on its own and is a plan of its own.
`sync_block_layout` lays instances out alike to begin with: each target's
parts go where the motion from the source puts the source's, its own copper
gives way to the source's, copied, and what isn't its own stays.

The app does the same on its board canvas (Design ▸ Keep Block Instances in
Sync, kept with the file's view; U during a move, route or paste makes that
edit the instance's own), but its switch is the app's: an MCP batch says for
itself with `sync`.

### Routing is manual, and autoroute is honest about it

`autoroute` tries a net's airwires on one layer. Each goes to the interactive
router's finder (`docs/push-shove-router.md`): the plain elbow, then a bounded
grid search around what is in the way, pulled taut. It moves nothing and
places no via, and it works on octagonal hulls with the routing offset kept,
so on a dense board many airwires have no path it can see — the harness in
`RouterRealBoardHarnessTests` measures this and prints the numbers to
`/tmp/router-harness.txt`. What it does write has been checked clear of the
board's clearances; what it cannot route stays an airwire, is listed in
`unrouted` with what blocked it, and `place_track` draws those by hand.

### Layout assistance: probe, dry run with check, commit

Placing and routing by hand through this surface used to mean learning an
edit's legality from `check` after committing it. These reads and the dry
run's `check` answer beforehand, and all of them measure with the engine's own
shapes and rules (`HorizontalBoardItems`, `HorizontalBoardProbe`): a track's
centreline and width, a pad's polygon, a via's disc, the clearance the rules
give each pair on each layer. Nothing here is a second geometry, and a caller
has no reason to rebuild one from the project files.

**A dry run can check its plan.** `apply` (and `autoroute`) with `dry_run`
takes `check`: `"delta"` or `"full"`. The reply's `check` runs the board
checks on the staged board and on the board as it is and gives:

- `introduced`, each finding as `check` words it (`first`, `second`,
  `distance_mm`, `clearance_mm`, `x_mm`, `y_mm`) with `from_ops`, the ops whose
  items it names; `resolved`, with `now_distance_mm` where the pair is still
  there, or `now: "gone"`; `unchanged` and `counts`. These are a pair at a
  time, where `check` folds the pairs of one problem into one finding with
  an `also`: a plan that brings a pair to a problem already there has still
  introduced it, so the counts here can be more than `check`'s.
- `airwires`: `before`, `after`, the `nets` that gained one and `nets_routed`
  that lost one.
- `stretched`: each track end a moved part carried with it — `track`, `end`,
  `pad`, `was_mm`, `now_mm`.
- `planes`: `"repoured"` with `pour: true`, which pours both boards first;
  otherwise `"stale"` (or `"none"`), because clearance to fills and the
  silkscreen rule depend on the pour. `ok` is true when nothing is introduced
  and no airwire added.
- `introduced_kinds`: how many of `introduced` come under each rule
  (`clearance_copper`, `clearance_silkscreen_exposed_copper`,
  `board_connectivity`, …; `short`, `plane_over_pad` and `track_stub` for the
  copper checks that are Horizontal's own), so a list cut at 200 still says
  what it holds.
- `set_aside`: findings the plan brings that are counted here and not listed,
  and do not make `ok` false. `stale_fills` is those against a plane's fill
  while `planes` is `"stale"`: new copper through a plane of another net
  touches a fill that the next pour takes out of its way, so on fills as last
  poured every such track would read as a short. `pour: true` measures what a
  pour leaves instead. The rest are the kinds `check_ignore` names.

`check_ignore` is a list of kinds to leave out of `introduced`: `"silkscreen"`
(short for `clearance_silkscreen_exposed_copper`), a rule kind as `board_rules`
lists them, or `short`, `plane_over_pad` and `track_stub`. It is for a routing
pass on a board whose silkscreen has not been tidied, where every track that
passes under a reference designator is a finding of its own, or for one that
stops a route short for the next pass to finish, which is a track that ends on
nothing until then. `"full"`'s `findings` sets nothing aside.

A finding is matched between the two boards by its kind, its check and the
ids of what it is about, not by where it is. Both boards are checked whole;
the board as it is is checked once a revision. `check`, `pour` and
`check_ignore` are no part of the plan, so the commit that names the dry run's
`plan_digest` installs it.
`place_board_text`'s change gives `box_mm` and `runs`, as `list_board_texts`
does for every text, so a label is placed by dry run.

**Probes** (`probe_clearance`, `find_via_sites`, `find_path`,
`channel_capacity`, `escape_analysis`) take `margin_mm`, added to what the
rules ask, and `ignore`, ids to treat as gone. They leave planes' fills out
unless `planes`: a pour gives way to new copper, so a fill is no obstacle to a
route. `find_path` is not the interactive router: it tests grid positions
against exact shapes, so a slot a few micrometres wider than a track needs is
found, and it costs a second where the router costs a frame. Without
`grid_mm` it searches at 0.025 mm where the ends are near and at the finest of
0.05, 0.1 or 0.2 mm that suits the distance where they are far, and the reply's
`grid_mm` says which; a stated pitch is the one searched, and a request too
large for it is refused with the pitch that fits. A via of the net
already standing on the path is used as it is (`through_vias`), and neither
`find_path` nor `find_via_sites` offers a via that would overlap one
(`existing_vias` lists them). The same request on the same revision gives the
same answer.

**Vias and pads.** No clearance rule keeps a via off a pad of its own net, and
from a surface pad the cheapest change of layer is a via in that pad, which
draws solder down its hole unless the board is made with filled vias. So
`find_path` places no via in a pad of the net: the path leaves the pad and
changes layer beside it. A via of the net that already stands in a pad is
still gone through. `find_via_sites` leaves such positions out and counts
them in `in_pad_sites`. `via_in_pad: true` allows them in both, and a
`find_path` that found nothing says in `vias_kept_out_of_pads` how many
places a via fitted but for that. `probe_clearance` judges a via where it is
told to and marks it `in_pad`.

**Keepouts.** A keepout bars the kinds of copper its `types` list and no
other, for the clearance check, the pour, the probes and the routers alike;
one that lists none bars nothing. (The routers and the probes used to keep
tracks out of a keepout with no types, which the check then passed.)

**What the silkscreen rule measures.** To copper the solder mask leaves bare,
which is any copper inside a mask opening, and the opening is wider than the
pad (`list_pads` gives `mask_opening` and `mask_expansion_mm`; `board_rules`
gives `parameters_mm`). A track or pour entering a pad is bare from the
opening's edge.

**Known limits.** `render_board` draws a grid, highlights and an overlay but
does not colour by net. `escape_analysis`'s crossing test is evidence, not
proof: each net is routed with the other's shortest path drawn. A component
candidate in `probe_clearance` measures copper and, conservatively,
silkscreen against mask openings; a dry run of `place_component` with `check`
measures the board as it would be.

**Block instances.** A part inside a block instance is named on the board by
the refdes its instance gives it (or its flat uuid), and a net inside one by
the flattened block's name for it (`ADC0/AIN0-`) or its flat uuid:
`place_track`, `place_via`, `place_plane` and `place_hole` take both, as the
reads and probes do, so `find_path`'s ops for such a connection commit as they
are. A track end given as a point on a pad's centre is a junction there, not
a connection to the pad: name the pad.

### Curves

A polygon vertex with an `arc_center_x_mm` and `arc_center_y_mm` curves the edge
to the next vertex around that point; one without is a straight corner, and half
a centre is refused as neither. `place_track` takes the same idea as an
`arc_center` object. Everything else drawn through this surface is straight.

### Undo

`undo` drives the document's own undo stack — the one the app's Edit menu
drives — so an edit made here and one made by hand undo alike, newest first.
`can_undo` and `can_redo` in `project_info` name what is on top, which is how a
caller tells whether its own edit is still there before reaching for it. A disk
context has no stack: its edits committed as transactions, and taking one back
means applying the inverse, which `undo` says rather than pretending.

### What the app shows of an automation edit

Everything these ops write is an ordinary board or schematic object, so the app
draws it, selects it and hits-tests it like any other — holes and keepouts have
their own visibility toggles, planes pour, tracks route. What the app cannot
yet *create* is listed at the end of the completeness plan.

Two things had to be fixed for an edit arriving while the app is in the
background to behave like one the user made. A live edit registers its undo
with the document's own undo manager rather than whichever one the view can
reach from the environment — the environment's is nil when the window is not
focused, so the edit used to land on a fallback manager that Undo never looks
at, and an automation edit could not be taken back. And the document is marked
as changed directly, so the window shows unsaved work and closing it asks.

With Update Planes Automatically on (View menu, or the context menu of the
board rail's plane button), the app pours the planes again in the background
after every change to the board, an automation edit included, once edits have
stopped for 0.3 s. The pour changes the fills, the airwires and the planes
file, and nothing else: it is no undo step of its own, and the revision a
client holds stays good across it, since the board is as it was read. A dry
run made before the pour still commits, with the pour's planes file in place
of the one it staged; one whose own edit rewrote the planes file is dropped,
and is dry-run again. An `export` or a
`check` that arrives while a pour is asked for or running waits for it, up to
two minutes, and reads the fills it made. Off (the default), fills change only
on Q, Update All Planes, a plane edit or `pour_planes`.

### How rules are stored, and why that matters to read them

Horizon keys rules by kind. A kind that can hold several — `clearance_copper`,
`track_width`, `via`, `plane` and the rest listed in `multi_kinds` — keys those
by uuid underneath; the others hold the rule directly. `board_rules` flattens
both, so each entry is one rule with its `kind` and, where the kind holds
several, its `id`. A reader that treats each top-level entry as a rule reports
a whole family as one, which is what this used to do.

Writing goes through the same addressing, and through the app's own rules
validator: `add_rule` builds a rule with the defaults the rules editor would
give it, `set_rule` merges fields into an existing one, and any edit the
validator calls an error is refused with what was wrong rather than committed.
A clearance rule written wrong is worse than no rule — it would let `check`
pass on a board that should fail — so nothing is written that the app itself
would reject.

### Who has the project open

An open document autosaves in place, so a disk write while the app holds a
project would be overwritten by its next autosave. The live channel cannot
answer whether the app holds it — that channel is off until the user turns it
on, and its absence proves nothing. So every process that opens a document
writes a record in the project's transaction directory and holds an advisory
lock on it for as long as the document is open. `project_info` reports them as
`held_by`, with `editable` false, and a disk `apply` refuses with
`DOCUMENT_OPEN` naming the holder; a `dry_run` plans anyway and reports the
holder in `blocked_by`. Liveness needs no process table: a record another
process can lock belonged to one that has exited, and is deleted on sight.

One holder can write no record: the sandboxed app with a document opened as a
`.horizontal` package, which brings it no access to the folder beside the
package. For that one the MCP server asks the live channel instead — before a
disk edit it asks each channel that answers for its documents
(`live_holders`), and refuses with `DOCUMENT_OPEN` when one lists the project.
The engine itself, run without the server, has only the records to go by.

The transaction directory sits beside the project and keeps its lock and
receipts for good, so it writes a `.gitignore` of `*` into itself — a project
in a git working tree does not have to know it is there.

### When the files change under an open document

A writer that doesn't go through Horizontal — git checking out a branch,
pulling, stashing or resetting, a sync client, a script — gets no
`DOCUMENT_OPEN`. The open window notices instead.

**How it notices:**
- `HorizontalProjectFileWatcher` follows the project's folder through
  FSEvents, which sees writes from any process, not only coordinated ones.
- Once the folder has been quiet for half a second, it reads the project as
  the files hold it.
- It compares that with the document, file by file, through
  `HorizontalProjectFingerprint`. Finder's `.DS_Store`, git's `.git`, safe-save
  temporaries and what the project's `.gitignore` leaves out don't count.

**Telling its own writes apart:** the document autosaves, so most changes are
its own. `HorizontalProjectChangeDetector` expects the files to hold one of:
- what the document holds;
- what they held when last seen in step;
- something the document wrote since. Every save posts the archive it writes,
  autosaves included.

Anything else is a change from outside.

**What happens then:**
- **Nothing unsaved:** the window reloads, as Revert does. The canvases and
  the live channel show the files as they are, and undo starts over.
- **Edits not yet autosaved:** the window asks whether to reload from disk or
  keep its version, and holds the document's saves until it is answered.
  Meanwhile the live channel refuses `apply` and `save` with `STALE_REVISION`.

**A live edit right after a change:** an edit that arrives before the
half-second check doesn't wait for it. `applyLiveArchive` reads the files then
and there. If they changed, it reloads (or asks), and refuses the edit with
`STALE_REVISION`, so the client reads the project again rather than
autosaving an edit made against what is no longer there.

## Live channel

While a document is open, Horizontal serves the same dispatcher over a
loopback socket. `~/Library/Application Support/Horizontal/live.json`
(inside the sandbox container when the build is sandboxed) names the
ephemeral port and a per-launch token, and a copy in the per-user cache folder
names them for a client outside the sandbox (below); each file is mode 0600,
the listener binds to 127.0.0.1 only, and every request line carries
`"auth": <token>`.
The Python package and the MCP server look for those files first, so opening a
project the app holds returns the app's document: reads see unsaved edits,
`select` and `highlight` change what the canvases show, and `apply` lands as
one undoable step named for the edit. `live_state` reports the channel's status and, when it answers, the open
documents with their selection; given a project path it also reports that
project's `held_by` and looks beside the project for the endpoint. An
unavailable channel without a path means the app is not running, has no
document open, or has the channel switched off, and it cannot say which.
`held_by` is the answer that does not depend on the channel at all.

The channel is off until it is turned on: Settings > AI Agent Access > Enable
MCP Server, stored as `HorizontalLiveServerEnabled` in the app's defaults. With it
on the listener starts with the first document and stops with the last, and
the switch takes effect at once rather than at the next open or close. With it
off there is no way in: disk writes are refused while the app holds the
project, which is the point.

### Finding the channel from outside the container

`live.json` is the app's own copy, and a sandboxed build writes it inside
`~/Library/Containers/com.twarge.app.horizontal/…`, which macOS refuses to
every other process — reading it returns `Operation not permitted` regardless
of file mode. A client that only had that path could never reach a sandboxed
app.

So the listener publishes the same record in the per-user cache folder, as
`$(getconf DARWIN_USER_CACHE_DIR)com.twarge.app.horizontal/live-<pid>.json`.
The sandbox gives the app that subfolder to write in — `confstr` answers with
it there — it is the user's alone (0700), and unlike the container it is not
refused to the user's other processes. Publishing there needs no access to
anything beside a project, which a document opened as a `.horizontal` package
does not bring.

Each process names its own file, so a second copy of the app (an installed one
beside an Xcode build) or a test run neither overwrites another's file nor
removes it when its own listener stops. A client tries each file's endpoint,
the newest first, and asks each that answers for its documents: `open_project`
takes the channel that lists the project, and `live_endpoints` is the list it
walks. A file whose port refuses and whose process is gone is what a crash
left, and the client removes it.

The listener also publishes itself in each open project's holder record,
beside the project: `{"host", "port", "token"}`, rewritten when the channel
starts and cleared when it stops. That is how a client reaches a version of
the app from before the cache folder's file, and it needs the app to have
access to the project's containing folder — which opening a `.hprj` asks for,
and opening a `.horizontal` package does not. `find_live_for(project)` tries
the discovery files first and falls back to the records; `open_project` with
`source="live"` uses both, and `live_state` takes an optional project path for
the same reason.

For edits that must appear in an existing window, request `source="live"` and
check the returned source. Automatic discovery can fall back to disk when it
cannot find a live document; a disk commit does not refresh an open canvas.

The token is therefore at rest in two places a client can read, each a file
this process writes mode 0600: the cache folder, which only the owning user
can enter, and beside the project. Anyone who can read either as the owning
user can drive automation on whatever documents the app has open, so a project
directory shared with another user, or synced somewhere with looser
permissions, widens who can do that. Holder records are named `*.lock` and
`*.json` under `.horizontal-transactions/<digest>/holders/`, and the directory
ignores itself in git.

An edit through the channel runs the same ops over the document's in-memory
archive, then the workspace reloads its model from that archive, points the
model's URLs back at the real project, and pushes the previous archive and
model onto the undo stack.

`zoom_to` frames a component or net: on the board, the package's pads or
everything on the net; on the schematic, the symbol's sheet, switching the
navigator to it first. The canvases expose their visible world rectangle and
a frame request through their command actions, and `CanvasViewport.framing`
computes the zoom and pan. `render_viewport` renders that visible rectangle
through the drawing exporters, cropped to the region, so it is the exporter's
style rather than a screenshot of the Metal canvas. A fitted pane spends much
of its area on margins, notes and dimension lines, so `region` asks for part of
what it shows, drawn as large as the whole would be. The reply's `px_per_mm`
says how much detail that came to, since `dpi` is the exporter's page's.

The exporters draw no airwires, so a board render draws them on top, and they
are the canvas's own. Like the pane, it leaves them off while the pane's
Connections switch is off, unless `airwires: true` asks for them. The canvas
draws a scene it caches, and each scene keeps the airwires it was built from.
The board canvas leaves the set it last handed over, and whether its
Connections switch shows them, where its command actions reach it. `board_info`
and `check` count a different set: the editor's connectivity pass, run again
by the dispatch over the document's model. So the reply's `airwires` compares
the two, net by net and segment by segment, and `board_info` gives the canvas's
count beside its own. `board_info` is one of the reads the live channel answers
off the main actor, from a detached copy of the document. The canvas's
airwires are taken into that copy when it's made, on the main actor. A stale
scene shows up as `matches_check: false` with the nets that differ, and nobody
has to judge the screen by eye.

The pane's airwire filter (the board rail's filter button, or Design ▸ Filter
Airwires…) hides the airwires of the nets it names, a view setting saved with
the board's other view state. The scene still holds those nets' airwires and
the comparison still counts them, so `matches_check` says only whether the
scene is stale; `filtered` and `hidden_nets` say what the filter leaves out,
and the render, like the pane, leaves them out too. `check` reports every
unrouted connection whatever the filter says.

`show_panes` is the one view verb that goes nowhere: it says which panes to
show and hides the rest, replacing what is up rather than adding to it. `frame`
and `show_sheet` reveal a pane on the way to somewhere in it, which is not the
same request as "show me the board".

## Voice, Siri and Shortcuts

Spoken commands are heard by the app itself. The toolbar microphone (or
Listen for a Command, ⌥⌘L, on the Mac) opens the input and transcribes it on
the device with the Speech framework; each settled utterance is read as a
command and run against the document the window registered, through exactly
the verbs above — `highlight`, `select`, `show_panes`, `show_sheet`, `zoom_to`,
`undo`. So "highlight R18" said aloud and `highlight` from an agent are one
code path, and stay that way. The code is `Sources/HorizontalNative/Voice`:
`HorizontalVoiceControl` owns the switch and the transcript,
`HorizontalSpeechListener` owns the microphone and the analyzer,
`HorizontalVoiceCommandParser` reads a sentence, `HorizontalVoiceCommandRunner`
carries it out and says what happened, and `HorizontalCommandTarget` is the
document and the verbs.

The reason it is the app and not Siri: Siri only hears the names an app has
published to it beforehand, publishing means pushing every reference designator
and net name to the system whenever the design changes, and Siri then hears
"C123" as a letter run into a number. The app hands the design's names to the
transcriber as *contextual strings*, so it knows "C123" and "GND_ANALOG" are
words before it hears them, and needs nothing published anywhere.

The grammar is a verb and a thing. Verbs, each with the phrasings speech
produces for them: highlight (also "show me", "light up"), select, zoom to
(also "go to", "find", "where is", optionally "on the board" or "in the
schematic"), show and hide for panes ("show the board", "show 3D", "show both",
"show everything", "hide the 3D view"), layer views ("show the top layer",
"bottom silkscreen", "top routing", "all layers", "copper only", "the clean
view"), the board's sides ("show the bottom", "show the board bottom", "view
from the bottom", "flip the board"), zoom steps ("zoom in", "zoom out", "zoom
way out", "zoom in on the board"), sheets ("sheet 3", "the ADC sheet", "next
sheet", "last page"), clear ("clear the highlight", "clear the selection",
"deselect"), undo and redo.

Layers and sides are two different things. "The bottom layer" is that side's
layers — the bottom placement view, copper, assembly, courtyard, notes and outline — seen from
where you are. "The bottom" or "the bottom of the board" is the side itself: the same
placement view, but seen from below, so the board canvas mirrors, the way a
board does when you turn it over; `CanvasViewport.mirrored` runs x the other
way and everything that maps world to view — the transform, the framing, the
Metal shader — honours it. Every preset also moves the drawing layer to its
side's copper, from the rail's buttons as much as from a spoken request. A
mode said without a side — "show silkscreen", "show routing" — takes the side
that is up, read from which side's copper or silkscreen is visible. And
framing a part on the far side of a sided view turns the view over to it,
keeping the mode; the all-layers view belongs to no side and stays.

Zoom means every view. With no pane named, `zoom_to` is called with `pane:
"all"`, which frames the thing in every pane that is showing and can show it:
the schematic on the thing's sheet, the board, and the 3D view, where the
camera moves to look at the thing's footprint from the direction it was
already looking. When none of the showing panes can show it, the default rule
picks one and reveals it. Highlight is every view too: the 3D scene marks each
highlighted component's model with a red, self-lit box, and hangs a red point
light over it that lights the board and the parts beside it; past eight
highlighted parts (four on a GPU older than Apple's family 6) the boxes go
without their lights, which would flood the board (`BoardSceneRenderSmokeTests`
renders a real project offscreen, every part highlighted and then eight lit,
under Metal API validation) — so "highlight C50" is one highlight in the
schematic, the board and the 3D board.
The workspace holds one component selection, the last one made — a click on
the board, on a symbol in the schematic, on a part in the 3D view (shift or
command to extend, empty space to clear), a tap on the iPad, or `select` from
the channel — and the 3D view wears a blue box on each part of it. The board
and the schematic keep their own, though: a part picked on the board is not
selected in the schematic, nor one picked in the schematic on the board
(`HorizontalPane.componentSelectionTargets`). A selection made anywhere else
— the 3D view, Find, the Parts pane's Spotlight, or
`select` — lands in both, the board selecting the components' packages and
the schematic their symbols; a canvas already showing the set ignores it.
The thing is resolved by
`HorizontalSpokenMatcher`: a reference designator however it was said ("R18",
"R 18", "resistor 18", "cap123"), a kind alone for all of it ("highlight the
capacitors"), or a net name as people say it — "3.3 volts", "3.3V" and "3V3"
are one rail, a sign before a rail is the P or N of its name, "ground" is GND
and "analog ground" AGND, and the words a name abbreviates (chip select,
clock, reset, enable, transmit, receive, input, output) read as the
abbreviation. Several matches are read back as a question ("123 could be C123,
R123"); a name nobody has is said back with its kind ("there is no capacitor 7
in Example"). Transcription pads a command with words that were not said —
"zoom to xyz C 50" — so when the whole of what follows the verb names nothing,
the longest run of its words that names something exactly is taken instead. A
verb is read in whatever form it came out — "highlights C113", "highlighting",
"selected", "went to", "lit up" — and the words a transcriber puts between the
verb and the name, or a speaker says there while thinking of it ("highlight
what C113", "zoom to, like, U3", "um"), are passed over. A settled fragment
that is not yet a command — "highlight", "highlight what", then a pause —
waits for the next one; a whole command said after such a fragment is read on
its own.

The conversation remembers. After "highlight C50", a bare verb or a pronoun
means C50 — "zoom", "zoom to fit", "zoom to it", "select that" — and a bare
name means the last verb again — "R12" is highlight R12. With nothing
remembered, "zoom" and "zoom to fit" fit the whole view (`zoom` with a factor
of 0), and "zoom to it" says there is nothing to zoom to yet. Several things can be
named together, for any verb: "zoom to C48, C49 and C50" (a comma reads as
"and") frames the three together — `zoom_to` takes `components` and `nets`
lists and frames their union, on the schematic the sheet holding the most of
them — and "highlight the nets between C48 and C50", "the nets connecting
them", "what connects C48, C49 and C50" is every net with a pin on at least
two of the parts named, found in the design index. "Them" after a list is
that list, so "zoom to C48, C49 and C50" then "highlight the nets connecting
them" is the natural two-step.

Siri keeps three intents, all general, none with anything to publish: Show
Panes — "show the board in Horizontal", "show me the schematic and 3D in
Horizontal", "open everything in Horizontal", with `HorizontalPaneChoice`
holding each canvas and every combination — and Start Listening and Stop
Listening, "start listening in Horizontal", which open the app and turn its
own microphone on for the document in front. Each workspace attaches its voice
control to the dispatch session by the handle of its document, which is how
the intent finds the right one.
On the Mac the document it acts on is whatever `NSDocumentController` says
is in front; the iPad has no document controller, so its workspace tells the
dispatch session which document's scene most recently became active, and an
intent that opens the app waits a few seconds for a document the app is still
restoring before saying nothing is open.

The microphone needs `NSMicrophoneUsageDescription` (set in the project) and,
on the Mac, the `com.apple.security.device.audio-input` entitlement. The
speech model is downloaded on first use if the device lacks it. One build
gotcha for the intent: the iOS build's `AppIntentsSSUTraining` step, which
compiles Siri's phrase model into `Metadata.appintents/nlu`, is planned by
Xcode 27 only when the app bundle does not already exist, and the metadata
extractor rewrites that folder every build — so an incremental build ships
without the phrase model. Clean Build Folder before a build you will test
Siri against.

## Python

    import horizontal
    project = horizontal.open("~/Projects/Example/Example.hprj")
    project.component("U3")["pins"]
    project.net("Sync PPS")
    project.check()["counts"]
    project.export(["bom", "gerber"], target_directory="/tmp/example-out")
    png = project.render_sheet(name="ADC", dpi=150)
    project.apply([
        {"op": "ensure_net", "name": "P1V8"},
        {"op": "connect", "component": "U3", "pin": "PA1", "net": "P1V8"},
    ])
    project.place("R14", x_mm=12.5, y_mm=4, angle_deg=90)

`horizontal.Session(isolated=True)` runs the engine in a `horizontal serve`
subprocess instead of in-process, for untrusted inputs or when a crash must
not take the interpreter down. Both transports speak the same JSON-RPC.

## MCP

Live archive replacements invalidate the board and schematic drawing caches
without replacing their canvases. The schematic uses a separate external
replacement revision, so normal mouse-driven edits keep their active tool.
Undo/redo uses the same refresh path. A superseded asynchronous 3D build is
discarded before it can replace the current scene.
Changed Metal scenes request an immediate draw even for an inactive window.
Canonical document identities preserve the workspace when saving changes a
file URL's spelling. Save verification checks file contents; canvas refresh is
verified separately in mounted-view tests and a visible app regression.

See [the Python/MCP edit contracts](../python/README.md#mcp-edit-contracts)
for layer discovery, preview versus persistence fields, resolved track nets,
pin/junction wire endpoints, and explicit part/gate/pin remapping.

The Claude Code plugin ships the server with skills for connecting, reviews,
edits and fabrication outputs; [claude-code.md](claude-code.md) has the
install and how the plugin is laid out:

    claude plugin marketplace add twarge/horizontal
    claude plugin install horizontal@twarge

`.mcp.json` at the repository root runs the launcher, `python/bin/horizontal-mcp`
(uv where it is installed, any Python 3.11 or later where it is not), for work
inside this checkout, and as a project server takes
precedence over the plugin's. Each tool takes the project path; setting
`HORIZONTAL_PROJECT` makes it optional, which is what a design
repository's own `.mcp.json` can do.

[mcp-app-store-study.md](mcp-app-store-study.md) works through running the
server from inside the sandboxed app (`Horizontal --mcp`) instead.

## atopile

`horizontal-ato sync <board.kicad_pcb> <project> [--create] [--dry-run]
[--sync-positions]` brings an atopile build into a project. atopile writes
its design to a KiCad board file whose footprints carry `atopile_address`,
the picked part (LCSC id, manufacturer, part number, value, datasheet), and
pads with nets; that file is the seam, read with a small s-expression parser
rather than atopile's internals, which are not a public API (and whose CLI is
in maintenance mode as of 0.15).

Each distinct footprint becomes a unit (a pin per pad name), an entity with
a Main gate, a box symbol, a package with the pads, silkscreen, courtyard,
and refdes texts, and padstacks with explicit shapes for the pad geometry;
each picked part becomes a Horizon part with the pad map. Ids are UUIDv5
from the design (address, footprint geometry, LCSC id), so the same input
yields the same ids every run and a re-sync is a no-op.

Nets are matched to the project's nets by the pads on them (Jaccard over
component-pin pairs, at least half), so a net atopile renamed keeps its id
and its tracks and is renamed; unmatched nets are created; nets only used by
removed components are retired. Components are created from the part with
the module path as Horizon group and the leaf name as tag, placed where the
board file has them (existing ones keep their placement unless
`--sync-positions`), and connected pin by pin; components this tool made
that the design no longer has are removed. After applying, the pad-to-net
map is read back and compared with the design; any mismatch fails the run.

The sync runs headless or against the document open in Horizontal, where
the pool items and the edits land together as one undoable step.

Module layouts transfer through Horizon's groups. Lay one instance out, then
`horizontal-ato copy-layout project --from usb_c[0] --to usb_c[1]` (or
`copy_group_layout` from Python or MCP) gives the other instance the same
placement and routing, anchored where its first member already sits or at
an explicit position and rotation. `horizontal-ato groups` lists the
instances and what is placed.

## Tests

`Tests/HorizontalNativeTests/HorizontalDispatchTests.swift` drives the
dispatcher through JSON text against the new-document template: error codes,
the method table, project summary, checks, renders, and export path rules.

## What comes next

1. **Further schematic endpoint forms.** Wire creation and retargeting support
   pins and junctions; block-port and bus-ripper endpoints remain future work.
2. **A true canvas capture** for `render_viewport`, which today renders the
   visible region in the exporter's style rather than the Metal canvas. Only
   the airwires come from the canvas.
3. **atopile follow-ups**: 3D models and rounded-rectangle pad shapes in
   generated packages, and a PCB backend proposal upstream once the bridge
   has seen real projects.
