#!/usr/bin/env python3
"""Builds the demo project the screenshots show: scripts/screenshots/demo/usb-io.horizontal.

    python3 -I scripts/screenshots/make-demo-board.py [--pool <horizon-pool>] [--out <package>]

The demo is a small, made-up USB I/O board on one sheet: a USB-C connector
on the left with its CC resistors and a 3.3 V regulator, an STM32H503 in the
middle with its decoupling, and a pin header on the right bringing out three
of its I/O pins with 3.3 V and ground. Nobody's real design, nothing private:
every part is a public horizon-pool part, cached in the project's own pool so
the project opens with no pool installed. Those pool files keep
horizon-pool's licence (CC BY-SA 4.0 with its exception for designs), whose
text sits beside them in the project pool; the design itself is this
repository's. horizon-pool has no 3D model of the USB-C connector (its
package names a file each user supplies), so this script draws a plain one
of its own there (`usb_c_model`), for the 3D view.

It drives the app's own headless engine (libHorizontalPy.dylib, from
`make native`) through the python/ package, so every file is written as
Horizontal and Horizon write them. It needs a checkout of horizon-pool
(https://github.com/horizon-eda/horizon-pool); `--pool` says where, and
$HORIZON_POOL is the default.

The output is committed. Running this again makes an equivalent project with
new uuids, so only do it to change the design, and look at the result in the
app before committing it.
"""

from __future__ import annotations

import argparse
import json
import math
import re
import os
import shutil
import subprocess
import sys
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "python"))

from horizontal._native import default_transport  # noqa: E402

# --- The parts, by their file in horizon-pool's parts/ ----------------------------

PARTS = {
    "STM32H503": "ic/mcu/stm/STM32H503CBU6.json",
    "USB-C": "connector/usb/gct/USB4110-GF-A.json",
    "AMS1117": "ic/regulator/ams/AMS1117-3.3.json",
    "HDR1x5": "connector/header/pin/2.54/1x5-vertical.json",
    "100n-0402": "passive/capacitor/cpl/CPL-CAP-X7R-0402-100NF-16V.json",
    "4u7-0603": "passive/capacitor/cpl/CPL-CAP-X5R-0603-4.7UF-10V.json",
    "10u-0805": "passive/capacitor/cpl/CPL-CAP-X5R-0805-10UF-16V.json",
    "5k6": "passive/resistor/cpl/CPL-RES-0603-5.6K-0.1W.json",
}

SHEET = "Main"

# refdes: (part, {pin: net}). A pin left out is marked not connected. A net
# whose name starts with "_" is a local one with no name, made by the wires
# that join its pins.
COMPONENTS: dict[str, tuple[str, dict[str, str]]] = {
    "J1": ("USB-C", {"VBUS": "VBUS", "GND": "GND", "Shield": "GND", "CC1": "_CC1", "CC2": "_CC2",
                     "D+": "USB_DP", "D-": "USB_DM"}),
    "R1": ("5k6", {"A": "GND", "B": "_CC1"}),
    "R2": ("5k6", {"A": "GND", "B": "_CC2"}),
    "U2": ("AMS1117", {"Vin": "VBUS", "GND": "GND", "Vout": "+3V3"}),
    "C1": ("10u-0805", {"A": "VBUS", "B": "GND"}),
    "C2": ("10u-0805", {"A": "+3V3", "B": "GND"}),
    "U1": ("STM32H503", {
        "VBAT": "+3V3", "VDD": "+3V3", "VDDA/VREF+": "+3V3", "VSS": "GND", "VSSA/VREF-": "GND",
        "VCAP1": "_VCAP1", "VCAP2": "_VCAP2", "BOOT0": "GND", "PA11": "USB_DM", "PA12": "USB_DP",
        "PB0": "_IO1", "PB1": "_IO2", "PB2": "_IO3"}),
    "C3": ("100n-0402", {"A": "+3V3", "B": "GND"}),
    "C4": ("100n-0402", {"A": "+3V3", "B": "GND"}),
    "C5": ("4u7-0603", {"A": "_VCAP1", "B": "GND"}),
    "C6": ("4u7-0603", {"A": "_VCAP2", "B": "GND"}),
    "J2": ("HDR1x5", {"1": "+3V3", "2": "_IO1", "3": "_IO2", "4": "_IO3", "5": "GND"}),
}

# The supplies' power symbols: ground hangs down, as Horizon draws it; the
# supplies stand up as dots.
POWER_STYLES = {"GND": "gnd", "+3V3": "dot", "VBUS": "dot"}

# --- The schematic ----------------------------------------------------------------
#
# Where each symbol goes: x, y (mm), angle, then options: the symbol's name
# where its unit has several, and whether it is mirrored.

SYMBOLS: dict[str, tuple] = {
    # USB-C, its CC resistors and the regulator on the left
    "J1": (-100, 0, 0),
    "R1": (-67.5, -12.5, 90),
    "R2": (-80, -12.5, 90),
    "C1": (-80, 17.5, 0),
    "U2": (-60, 21.25, 0),
    "C2": (-37.5, 17.5, 0),
    # the microcontroller in the middle, its decoupling above and its core
    # supply capacitors below
    "U1": (0, 0, 0),
    "C3": (20, 41.25, 0),
    "C4": (30, 41.25, 0),
    "C5": (-35, -31.25, 0),
    "C6": (-22.5, -31.25, 0),
    # the I/O header on the right, its pins facing the microcontroller's
    "J2": (45, 25, 0, {"name": "Generic 5 pin connector (1\u00d75)", "mirror": True}),
}

# What a symbol's value text draws instead, where the part's value is long.
CUSTOM_VALUES = {"J1": "USB-C", "J2": "I/O", "U2": "AMS1117-3.3"}

# Wires: each a path of pins ("U2.VOUT") and corners (x, y). A path may end in
# ("power", orientation), a power symbol on its last corner, or ("label",
# orientation), a net label there. A corner two paths share is one junction.
WIRES: list[list] = [
    # VBUS through the regulator to 3.3 V, a capacitor either side
    ["J1.VBUS", (-87.5, 13.75), (-87.5, 21.25), "C1.A", "U2.Vin"],
    [(-87.5, 21.25), ("power", "up")],
    ["U2.Vout", (-42.5, 21.25), "C2.A"],
    [(-42.5, 21.25), ("power", "up")],
    # USB data, by label: the connector has D+ above D-, the microcontroller
    # PA11 (D-) above PA12 (D+)
    ["J1.D+", (-87.5, 1.25), ("label", "right")],
    ["J1.D-", (-87.5, -1.25), ("label", "right")],
    ["U1.PA11", (-22.5, 0), ("label", "left")],
    ["U1.PA12", (-22.5, -2.5), ("label", "left")],
    # CC pull-downs and the connector's grounds
    ["J1.CC1", (-67.5, -6.25), "R1.B"],
    ["J1.CC2", "R2.B"],
    ["J1.GND", (-87.5, -13.75), (-87.5, -21.25), (-80, -21.25), (-67.5, -21.25)],
    ["J1.Shield", (-102.5, -21.25), (-87.5, -21.25)],
    ["R2.A", (-80, -21.25)],
    ["R1.A", (-67.5, -21.25)],
    [(-80, -21.25), ("power", "down")],
    # the microcontroller's supply, its decoupling, and on to the header
    ["U1.VDDA/VREF+", (-7.5, 45), (3.75, 45), (10, 45), "C3.A", "C4.A", (37.5, 45), (37.5, 30), "J2.1"],
    ["U1.VDD", (3.75, 45)],
    ["U1.VBAT", (10, 45)],
    [(-7.5, 45), ("power", "up")],
    ["U1.VCAP1", (-35, -25), "C5.A"],
    ["U1.VCAP2", "C6.A"],
    # I/O straight across to the header
    ["U1.PB0", "J2.2"],
    ["U1.PB1", "J2.3"],
    ["U1.PB2", "J2.4"],
    ["J2.5", (35, 20), ("power", "down")],
]

# Pins a wire reaches that still get a label or power symbol of their own.
# Every connected pin no wire reaches gets one anyway.
TERMINATE_TOO: list[str] = []

# Headings on the sheet: x, y, text.
TEXTS: list[tuple[float, float, str]] = []


# --- The board ----------------------------------------------------------------------
#
# Two layers, the origin at the bottom left corner: USB-C on the left edge,
# the microcontroller in the middle with its decoupling at its supply pins,
# the header on the right edge.

BOARD_W, BOARD_H, CHAMFER = 34.0, 24.0, 1.0

# refdes: x, y (mm), angle. The microcontroller is turned so that its USB
# pins face the connector and PB0 to PB2 come out on top, by the header.
PLACEMENT: dict[str, tuple[float, float, float]] = {
    "J1": (3.1, 9.5, 270),
    "R1": (10.6, 12.9, 90),
    "R2": (10.6, 6.1, 90),
    "U2": (7.6, 19.9, 0),
    "C1": (1.9, 19.9, 90),
    "C2": (14.2, 19.9, 90),
    "U1": (19.5, 10.0, 180),
    "C3": (15.5, 15.2, 90),
    "C4": (24.6, 7.0, 90),
    "C5": (17.75, 15.6, 90),
    "C6": (21.8, 4.6, 0),
    "J2": (31.0, 12.0, 0),
}

# Text on the top silkscreen (layer 20): x is where it starts, y its middle;
# then size, angle and the text.
BOARD_TEXTS = [  # layer, x, y, size, angle, text
    (20, 24.0, 21.8, 1.0, 0, "USB I/O  REV A"),
]

class Engine:
    def __init__(self) -> None:
        self.transport = default_transport()
        self.ids = 0
        self.handle: int | None = None
        self.revision: str | None = None

    def call(self, method: str, **params):
        self.ids += 1
        if self.handle is not None and "handle" not in params and method not in ("new_project", "open_project"):
            params["handle"] = self.handle
        if method in ("apply", "pool_write", "import_pool_part", "pour_planes", "autoroute"):
            params.setdefault("expected_revision", self.revision)
            params.setdefault("operation_id", str(uuid.uuid4()))
        reply = self.transport.call({"jsonrpc": "2.0", "id": self.ids, "method": method, "params": params})
        if "error" in reply:
            raise SystemExit(f"{method} failed: {json.dumps(reply['error'], indent=1)[:4000]}")
        result = reply["result"]
        if isinstance(result, dict) and not params.get("dry_run"):
            revision = (result.get("after_revision") or result.get("revision")
                        or (result.get("meta") or {}).get("revision"))
            if revision:
                self.revision = revision
        return result

    def apply(self, ops: list[dict], **params):
        return self.call("apply", ops=ops, detail="compact", **params)


def pool_uuid(pool: Path, relative: str) -> str:
    return json.loads((pool / "parts" / relative).read_text())["uuid"]


def build_parts(engine: Engine, pool: Path) -> None:
    for path in PARTS.values():
        engine.call("import_pool_part", part=pool_uuid(pool, path), pool_path=str(pool))
    ops: list[dict] = [{"op": "rename_sheet", "sheet": 1, "name": SHEET}]
    for refdes, (part, _pins) in COMPONENTS.items():
        ops.append({"op": "ensure_component", "part": pool_uuid(pool, PARTS[part]), "refdes": refdes})
    engine.apply(ops)


class ProjectPool:
    """The symbols in the project's own pool, to find a pin's end on a sheet."""

    def __init__(self, package: Path) -> None:
        def load(kind: str) -> dict[str, dict]:
            items = {}
            for file in (package / "pool" / kind).rglob("*.json"):
                item = json.loads(file.read_text())
                items[item["uuid"]] = item
            return items

        self.units = load("units")
        self.symbols = load("symbols")
        self.entities = load("entities")
        self.parts = load("parts")

    def entity(self, part_uuid: str) -> dict:
        part = self.parts[part_uuid]
        while "entity" not in part:
            part = self.parts[part["base"]]
        return self.entities[part["entity"]]

    def symbol(self, part_uuid: str, gate: str | None, name: str | None) -> tuple[str, dict[str, tuple]]:
        """The symbol's uuid and each pin's (x, y) by name."""
        gates = list(self.entity(part_uuid)["gates"].values())
        unit = next(g["unit"] for g in gates if gate is None or g["name"] == gate)
        choices = [s for s in self.symbols.values() if s["unit"] == unit and (name is None or s["name"] == name)]
        if len(choices) != 1:
            raise SystemExit(f"{len(choices)} symbols for unit {self.units[unit]['name']} named {name}")
        symbol = choices[0]
        pins = {self.units[unit]["pins"][pin]["primary_name"]: (p["position"][0] / 1e6, p["position"][1] / 1e6)
                for pin, p in symbol["pins"].items()}
        return symbol["uuid"], pins


def split_pin(reference: str) -> tuple[str, str | None, str]:
    """"U301/A.Out" -> ("U301", "A", "Out")."""
    component, pin = reference.split(".", 1)
    refdes, _, gate = component.partition("/")
    return refdes, gate or None, pin


def build_schematic(engine: Engine, pool: Path, package: Path) -> None:
    project_pool = ProjectPool(package)
    pin_ends: dict[str, tuple[float, float]] = {}  # "U2.VOUT" -> x, y
    ops: list[dict] = []
    for key, (x, y, angle, *rest) in SYMBOLS.items():
        options = rest[0] if rest else {}
        refdes, _, gate = key.partition("/")
        part = pool_uuid(pool, PARTS[COMPONENTS[refdes][0]])
        symbol, pins = project_pool.symbol(part, gate or None, options.get("name"))
        op = {"op": "place_symbol", "component": refdes, "sheet": SHEET, "x_mm": x, "y_mm": y,
              "angle_deg": angle, "symbol": symbol}
        if options.get("mirror"):
            op["mirror"] = True
        if gate:
            op["gate"] = gate
        ops.append(op)
        turn = math.radians(angle)
        for pin, (px, py) in pins.items():
            # Horizon mirrors a symbol across its y axis before turning it.
            if options.get("mirror"):
                px = -px
            pin_ends[f"{key}.{pin}"] = (round(x + px * math.cos(turn) - py * math.sin(turn), 4),
                                        round(y + px * math.sin(turn) + py * math.cos(turn), 4))
    # Every pin on its net first, so the wires and labels know theirs.
    gated = {key.split("/")[0] for key in SYMBOLS if "/" in key}
    local_nets: set[str] = set()
    for refdes, (_part, pins) in COMPONENTS.items():
        for pin, net in pins.items():
            gate, _, name = pin.partition("/") if refdes in gated else ("", "", pin)
            if net.startswith("_") and net not in local_nets:
                # A net with no name, which this batch reaches by that handle.
                local_nets.add(net)
                ops.append({"op": "ensure_net", "id": net, "name": ""})
            op = {"op": "connect", "component": refdes, "pin": name, "net": net, "create_net": True}
            if gate:
                op["gate"] = gate
            ops.append(op)

    def net_of(reference: str) -> str:
        refdes, gate, pin = split_pin(reference)
        pins = COMPONENTS[refdes][1]
        return pins[f"{gate}/{pin}" if gate else pin]

    def end(reference: str) -> dict:
        refdes, gate, pin = split_pin(reference)
        end = {"kind": "pin", "component": refdes, "pin": pin}
        if gate:
            end["gate"] = gate
        return end

    junctions: dict[tuple, str] = {}
    wired: set[str] = set()
    # A path of corners alone takes the net of the path that made its first corner.
    corner_nets: dict[tuple, str] = {}
    for number, path in enumerate(WIRES):
        nodes = [n for n in path if not (isinstance(n, tuple) and isinstance(n[0], str))]
        tail = path[-1] if isinstance(path[-1], tuple) and isinstance(path[-1][0], str) else None
        pins_here = [n for n in nodes if isinstance(n, str)]
        net = net_of(pins_here[0]) if pins_here else None
        if net is None:
            net = next((corner_nets[key] for key in map(lambda n: (float(n[0]), float(n[1])), nodes)
                        if key in corner_nets), None)
        if net is None:
            raise SystemExit(f"wire {number} reaches no pin and no earlier corner")
        ends = []
        for node in nodes:
            if isinstance(node, str):
                if net_of(node) != net:
                    raise SystemExit(f"wire {number}: {node} is on {net_of(node)}, not {net}")
                wired.add(node)
                ends.append(end(node))
            else:
                key = (float(node[0]), float(node[1]))
                if key not in junctions:
                    junctions[key] = f"j{len(junctions)}"
                    corner_nets[key] = net
                    ops.append({"op": "place_junction", "id": junctions[key], "net": net, "sheet": SHEET,
                                "x_mm": node[0], "y_mm": node[1]})
                ends.append({"kind": "junction", "junction": junctions[key]})
        for a, b in zip(ends, ends[1:]):
            ops.append({"op": "draw_net_line", "sheet": SHEET, "from": a, "to": b})
        if tail:
            x, y = nodes[-1]
            if tail[0] == "power":
                ops.append({"op": "place_power_symbol", "net": net, "sheet": SHEET, "x_mm": x, "y_mm": y,
                            "orientation": tail[1], "style": POWER_STYLES[net]})
            else:
                ops.append({"op": "place_net_label", "net": net, "sheet": SHEET, "x_mm": x, "y_mm": y,
                            "orientation": tail[1]})
    for reference in pin_ends:
        refdes, gate, pin = split_pin(reference)
        connected = COMPONENTS[refdes][1]
        net = connected.get(f"{gate}/{pin}" if gate else pin, "_")
        if net.startswith("_"):
            continue
        if reference in wired and reference not in TERMINATE_TOO:
            continue
        op = {"op": "terminate_pin", "component": refdes, "pin": pin, "length_mm": 2.5}
        if net in POWER_STYLES:
            op.update(kind="power", style=POWER_STYLES[net])
        if gate:
            op["gate"] = gate
        ops.append(op)
    for refdes in COMPONENTS:
        ops.append({"op": "set_no_connect", "component": refdes, "all": True})
    for refdes, text in CUSTOM_VALUES.items():
        ops.append({"op": "set_custom_value", "component": refdes, "custom_value": text})
    for x, y, text in TEXTS:
        ops.append({"op": "place_text", "sheet": SHEET, "x_mm": x, "y_mm": y, "text": text, "size_mm": 2.5})
    engine.apply(ops)


def build_board(engine: Engine) -> None:
    c = CHAMFER
    outline = [(c, 0), (BOARD_W - c, 0), (BOARD_W, c), (BOARD_W, BOARD_H - c), (BOARD_W - c, BOARD_H),
               (c, BOARD_H), (0, BOARD_H - c), (0, c)]
    ops: list[dict] = [{"op": "place_polygon", "layer": 100,
                        "vertices": [{"x_mm": x, "y_mm": y} for x, y in outline]}]
    for refdes, (x, y, angle) in PLACEMENT.items():
        ops.append({"op": "place_component", "component": refdes, "x_mm": x, "y_mm": y, "angle_deg": angle})
    for layer, x, y, size, angle, text in BOARD_TEXTS:
        ops.append({"op": "place_board_text", "layer": layer, "x_mm": x, "y_mm": y, "size_mm": size,
                    "angle_deg": angle, "text": text, "origin": "center"})
    inset = 0.3
    plane = [(c + inset, inset), (BOARD_W - c - inset, inset), (BOARD_W - inset, c + inset),
             (BOARD_W - inset, BOARD_H - c - inset), (BOARD_W - c - inset, BOARD_H - inset),
             (c + inset, BOARD_H - inset), (inset, BOARD_H - c - inset), (inset, c + inset)]
    # Ground is poured on the bottom only: every ground pad on the top has a
    # via down to it (`ground`), and the top's tracks show over the pour, as
    # on most two-layer boards, instead of under a second pour.
    ops.append({"op": "place_plane", "layer": -100, "net": "GND",
                "vertices": [{"x_mm": x, "y_mm": y} for x, y in plane]})
    engine.apply(ops)


# Track widths by net; every other net is 0.2 mm.
WIDTHS = {"VBUS": 0.4, "+3V3": 0.3, "USB_DP": 0.25, "USB_DM": 0.25}
# Routed first, in this order; then the rest, shortest first; the supplies last.
ROUTE_FIRST = ["USB_DP", "USB_DM"]
ROUTE_LAST = ["+3V3", "VBUS"]


def pads_by_net(engine: Engine) -> dict[str, list[dict]]:
    nets: dict[str, list[dict]] = {}
    for pad in engine.call("list_pads")["pads"]:
        if pad.get("net"):
            nets.setdefault(pad["net"], []).append(pad)
    # In the order of their names, not of their uuids, which each run makes
    # afresh: the router then sees the same board in the same order.
    for pads in nets.values():
        pads.sort(key=lambda pad: (pad["refdes"], pad["pad"]))
    return nets


def route(engine: Engine) -> list[str]:
    """Routes every net but GND pad to pad, on both layers, and says what it could not."""
    nets = {n["id"]: n for n in engine.call("list_nets")}
    pads = pads_by_net(engine)
    names = {n["name"]: i for i, n in nets.items() if n["name"]}

    def span(net_id: str) -> float:
        xs = [p["at_mm"]["x_mm"] for p in pads.get(net_id, [])]
        ys = [p["at_mm"]["y_mm"] for p in pads.get(net_id, [])]
        return (max(xs) - min(xs) + max(ys) - min(ys)) if xs else 0

    def order_key(net_id: str) -> tuple:
        # Shortest first; a tie goes by name, and an unnamed net by its first pad.
        first = pads[net_id][0] if pads.get(net_id) else {"refdes": "", "pad": ""}
        return (span(net_id), nets[net_id]["name"], first["refdes"], first["pad"])

    order = [names[n] for n in ROUTE_FIRST]
    middle = [i for i, n in nets.items() if n["name"] not in ROUTE_FIRST + ROUTE_LAST + ["GND"]]
    order += sorted(middle, key=order_key) + [names[n] for n in ROUTE_LAST]
    failed = []
    for net_id in order:
        net_pads = pads.get(net_id, [])
        if len(net_pads) < 2:
            continue
        name = nets[net_id]["name"] or net_id[:8]
        width = WIDTHS.get(nets[net_id]["name"], 0.2)
        connected = [net_pads[0]]
        waiting = net_pads[1:]

        def distance(pad: dict) -> float:
            return min(math.dist((pad["at_mm"]["x_mm"], pad["at_mm"]["y_mm"]),
                                 (c["at_mm"]["x_mm"], c["at_mm"]["y_mm"])) for c in connected)

        while waiting:
            waiting.sort(key=distance)
            pad = waiting.pop(0)
            if distance(pad) < 1e-6:  # another pad of the same pin, at the same place
                connected.append(pad)
                continue
            for attempt in ({"width_mm": width, "margin_mm": 0.05, "window_mm": 6},
                            {"width_mm": min(width, 0.25), "margin_mm": 0.02, "window_mm": 12},
                            {"width_mm": 0.2, "margin_mm": 0, "window_mm": 30}):
                found = engine.call("find_path", **{
                    "from": {"component": pad["refdes"], "pad": pad["pad"]},
                    "to": [{"component": c["refdes"], "pad": c["pad"]} for c in connected],
                    "layers": [0, -100], "via": "rules", "net": net_id, **attempt})
                if found.get("found"):
                    break
            if found.get("found"):
                engine.apply(found["ops"])
            else:
                failed.append(f"{name}: {pad['refdes']}.{pad['pad']}")
            connected.append(pad)
    return failed


# The microcontroller's ground pins are tied to its exposed pad, each by a
# short track straight in from the pin to a point this far inside the pad's
# edge, and the pad has a grid of vias down to the pour.
QFN = "U1"
QFN_TIE_MM = 2.0


def qfn_ground(engine: Engine) -> None:
    x0, y0 = PLACEMENT[QFN][:2]
    nets = {n["name"]: n["id"] for n in engine.call("list_nets") if n["name"]}
    ops: list[dict] = []
    for pad in pads_by_net(engine)[nets["GND"]]:
        if pad["refdes"] != QFN or pad["pad"] == "PAD":
            continue
        dx, dy = pad["at_mm"]["x_mm"] - x0, pad["at_mm"]["y_mm"] - y0
        # In along the axis the pin points out on.
        x, y = (x0 + math.copysign(QFN_TIE_MM, dx), pad["at_mm"]["y_mm"]) if abs(dx) > abs(dy) \
            else (pad["at_mm"]["x_mm"], y0 + math.copysign(QFN_TIE_MM, dy))
        ops.append({"op": "place_track", "layer": 0, "net": "GND", "width_mm": 0.2,
                    "from": {"component": QFN, "pad": pad["pad"]}, "to": {"x_mm": x, "y_mm": y}})
        ops.append({"op": "place_track", "layer": 0, "net": "GND", "width_mm": 0.2,
                    "from": {"x_mm": x, "y_mm": y}, "to": {"component": QFN, "pad": "PAD"}})
    for dx in (-1.5, 0, 1.5):
        for dy in (-1.5, 0, 1.5):
            ops.append({"op": "place_via", "net": "GND", "x_mm": x0 + dx, "y_mm": y0 + dy})
    engine.apply(ops)


# Designators moved off the pads round them: refdes, x, y (mm).
DESIGNATORS: dict[str, tuple[float, float]] = {"U2": (12.2, 22.9)}


def move_designators(engine: Engine) -> None:
    if not DESIGNATORS:
        return
    engine.apply([{"op": "smash", "component": refdes, "board": True} for refdes in DESIGNATORS])
    ops = []
    for refdes, (x, y) in DESIGNATORS.items():
        for text in engine.call("list_board_texts", component=refdes, smashed=True):
            if text.get("from_smash") and text["layer"] == 20:
                ops.append({"op": "place_board_text", "id": text["id"], "x_mm": x, "y_mm": y, "angle_deg": 0})
    engine.apply(ops)


def ground(engine: Engine) -> list[str]:
    """A via beside every ground pad on the top, to the pour on the bottom."""
    nets = {n["name"]: n["id"] for n in engine.call("list_nets") if n["name"]}
    failed = []
    for pad in pads_by_net(engine).get(nets["GND"], []):
        if pad["through_hole"] or pad["refdes"] == QFN:
            continue
        x, y = pad["at_mm"]["x_mm"], pad["at_mm"]["y_mm"]
        anchor = {"component": pad["refdes"], "pad": pad["pad"]}
        site = None
        # Close by and straight if there is room; else further, with a bend.
        for radius, bends in ((1.6, 0), (3.0, 1)):
            sites = engine.call("find_via_sites", net="GND", near={"x_mm": x, "y_mm": y}, radius_mm=radius,
                                limit=1, margin_mm=0.05, grid_mm=0.05,
                                link={"layer": 0, "to": anchor, "width_mm": 0.3, "bends": bends})
            site = (sites.get("sites") or [None])[0]
            if site:
                break
        if not site:
            failed.append(f"GND via: {pad['refdes']}.{pad['pad']}")
            continue
        # The link runs from the via to the pad, by its corner if it has one.
        points = [{"x_mm": x, "y_mm": y} for x, y in site.get("link_mm") or []]
        points = [{"x_mm": site["x_mm"], "y_mm": site["y_mm"]}] + points[1:-1] + [anchor]
        ops: list[dict] = [{"op": "place_via", "net": "GND", "x_mm": site["x_mm"], "y_mm": site["y_mm"]}]
        for start, end in zip(points, points[1:]):
            ops.append({"op": "place_track", "layer": 0, "net": "GND", "width_mm": 0.3, "from": start, "to": end})
        engine.apply(ops)
    return failed

def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--pool", default=os.environ.get("HORIZON_POOL"), help="a horizon-pool checkout")
    parser.add_argument("--out", default=str(ROOT / "scripts/screenshots/demo/usb-io.horizontal"))
    parser.add_argument("--from-parts", help="(while working on it) start from a copy of a package that has "
                        "had the parts stage, skipping the slow imports")
    parser.add_argument("--stop-after", choices=["parts", "schematic", "board"], help="stop after a stage")
    args = parser.parse_args()
    if not args.pool or not (Path(args.pool) / "pool.json").exists():
        raise SystemExit("no horizon-pool: pass --pool or set HORIZON_POOL")
    pool = Path(args.pool).resolve()
    out = Path(args.out).resolve()
    if out.exists():
        shutil.rmtree(out)
    out.parent.mkdir(parents=True, exist_ok=True)

    engine = Engine()
    if args.from_parts:
        shutil.copytree(args.from_parts, out)
        project = engine.call("open_project", path=str(out))
    else:
        project = engine.call("new_project", path=str(out), name="usb-io", blank_board=True)
    engine.handle = project["handle"]
    engine.revision = project["revision"]
    if not args.from_parts:
        build_parts(engine, pool)
    if args.stop_after == "parts":
        return
    build_schematic(engine, pool, out)
    if args.stop_after == "schematic":
        return
    build_board(engine)
    if args.stop_after == "board":
        return
    qfn_ground(engine)
    failed = route(engine) + ground(engine)
    move_designators(engine)
    engine.call("pour_planes")
    engine.call("close_project")
    omit_passive_silkscreen(out)
    credit_pool(out, pool)
    usb_c_model(out)
    shutil.rmtree(out.parent / ".horizontal-transactions", ignore_errors=True)
    # What the router left is reported; whether the board is whole is the
    # check's to say (a pad without a via of its own can be reached by the
    # pour round it).
    for line in failed:
        print("not routed:", line)
    engine = Engine()
    engine.handle = engine.call("open_project", path=str(out))["handle"]
    check = engine.call("check")
    engine.call("close_project")
    for message in check["messages"]:
        print(message["level"], message["title"], message.get("detail") or message.get("details"))
    if check["counts"].get("error") or check["counts"].get("warning"):
        raise SystemExit(f"the board does not check clean: {check['counts']}")


def credit_pool(package: Path, pool: Path) -> None:
    """The project pool holds copies of horizon-pool's files, so it carries
    that pool's licence and says where they came from."""
    shutil.copy(pool / "LICENSE.md", package / "pool" / "LICENSE.md")
    commit = subprocess.run(["git", "-C", str(pool), "rev-parse", "HEAD"],
                            capture_output=True, text=True).stdout.strip()
    at = f"\nat commit {commit}" if commit else ""
    (package / "pool" / "README.md").write_text(
        "# Where these parts come from\n\n"
        "The parts, units, symbols, entities, packages, padstacks and 3D models in\n"
        "this project pool are unchanged copies of horizon-pool's files,\n"
        f"https://github.com/horizon-eda/horizon-pool{at}.\n"
        "Horizontal copied them here as it placed the parts. They are shared under\n"
        "horizon-pool's licence, in LICENSE.md beside this file: CC BY-SA 4.0, with\n"
        "its exception for designs that use them.\n\n"
        "One file is not horizon-pool's: USB4110-GF-A.step, the USB-C connector's\n"
        "model. horizon-pool's package names a model each user supplies, so\n"
        "scripts/screenshots/make-demo-board.py in Horizontal's repository draws a\n"
        "plain stand-in there, for the 3D view.\n")


# --- The USB-C connector's 3D model ---------------------------------------------------
#
# horizon-pool's USB4110-GF-A names a model each user supplies, under
# 3d_models/local, so the project pool has none. This draws a plain one where
# the package looks for it: the receptacle's metal shell, open at the front
# (the board's edge), with its black tongue inside. In the package's frame:
# x across, y from the opening (-2.85) back (+4.48), z up from the board.

USB_C_SHELL = (8.94, 3.26)   # the shell's outside, width and height
USB_C_WALL = 0.3
USB_C_FRONT, USB_C_BACK = -2.85, 4.48
USB_C_TONGUE = (6.69, 0.7)   # width and thickness
METAL, BLACK = (0.78, 0.79, 0.80), (0.07, 0.07, 0.08)


def stadium(width: float, height: float, z: float, steps: int = 10) -> list[tuple[float, float]]:
    """A rounded slot's outline in the xz plane, anticlockwise from below its right end."""
    r = height / 2
    a = width / 2 - r
    right = [(a + r * math.cos(t), z + r * math.sin(t))
             for t in (math.pi * (i / steps - 0.5) for i in range(steps + 1))]
    left = [(-a + r * math.cos(t), z + r * math.sin(t))
            for t in (math.pi * (i / steps + 0.5) for i in range(steps + 1))]
    return right + left


class Step:
    """Just enough of STEP AP214 for prisms with flat faces, each solid in a colour."""

    def __init__(self) -> None:
        self.lines: list[str] = []
        self.points: dict[tuple, int] = {}
        self.vertices: dict[tuple, int] = {}
        self.edges: dict[tuple, tuple[int, tuple]] = {}
        self.solids: list[tuple[int, tuple]] = []

    def add(self, entity: str) -> int:
        self.lines.append(entity)
        return len(self.lines)

    @staticmethod
    def real(value: float) -> str:
        text = f"{value:.6f}".rstrip("0")
        return text if not text.endswith(".") else text

    def point(self, p: tuple) -> int:
        key = tuple(round(c, 6) for c in p)
        if key not in self.points:
            self.points[key] = self.add(f"CARTESIAN_POINT('',({','.join(self.real(c) for c in key)}))")
        return self.points[key]

    def direction(self, d: tuple) -> int:
        return self.add(f"DIRECTION('',({','.join(self.real(c) for c in d)}))")

    def vertex(self, p: tuple) -> int:
        key = tuple(round(c, 6) for c in p)
        if key not in self.vertices:
            self.vertices[key] = self.add(f"VERTEX_POINT('',#{self.point(key)})")
        return self.vertices[key]

    def oriented_edge(self, a: tuple, b: tuple) -> int:
        ka, kb = (tuple(round(c, 6) for c in p) for p in (a, b))
        key = tuple(sorted((ka, kb)))
        if key not in self.edges:
            d = tuple(q - p for p, q in zip(ka, kb))
            length = math.sqrt(sum(c * c for c in d))
            vector = self.add(f"VECTOR('',#{self.direction(tuple(c / length for c in d))},{self.real(length)})")
            line = self.add(f"LINE('',#{self.point(ka)},#{vector})")
            self.edges[key] = (self.add(f"EDGE_CURVE('',#{self.vertex(ka)},#{self.vertex(kb)},#{line},.T.)"), ka)
        edge, start = self.edges[key]
        return self.add(f"ORIENTED_EDGE('',*,*,#{edge},{'.T.' if start == ka else '.F.'})")

    @staticmethod
    def area(loop: list[tuple]) -> tuple:
        """Newell's normal: twice the loop's area, along its anticlockwise normal."""
        n = [0.0, 0.0, 0.0]
        for p, q in zip(loop, loop[1:] + loop[:1]):
            n[0] += (p[1] - q[1]) * (p[2] + q[2])
            n[1] += (p[2] - q[2]) * (p[0] + q[0])
            n[2] += (p[0] - q[0]) * (p[1] + q[1])
        return tuple(n)

    def face(self, normal: tuple, outer: list[tuple], holes: list[list[tuple]] = ()) -> int:
        def loop(points: list[tuple], anticlockwise: bool) -> int:
            if (sum(a * b for a, b in zip(self.area(points), normal)) > 0) != anticlockwise:
                points = points[::-1]
            edges = [self.oriented_edge(p, q) for p, q in zip(points, points[1:] + points[:1])]
            return self.add(f"EDGE_LOOP('',({','.join(f'#{e}' for e in edges)}))")
        bounds = [self.add(f"FACE_OUTER_BOUND('',#{loop(outer, True)},.T.)")]
        bounds += [self.add(f"FACE_BOUND('',#{loop(hole, False)},.T.)") for hole in holes]
        u = tuple(q - p for p, q in zip(outer[0], outer[1]))
        length = math.sqrt(sum(c * c for c in u))
        axes = self.add(f"AXIS2_PLACEMENT_3D('',#{self.point(outer[0])},#{self.direction(normal)},"
                        f"#{self.direction(tuple(c / length for c in u))})")
        plane = self.add(f"PLANE('',#{axes})")
        return self.add(f"ADVANCED_FACE('',({','.join(f'#{b}' for b in bounds)}),#{plane},.T.)")

    def prism(self, outline: list[tuple[float, float]], y0: float, y1: float, colour: tuple,
              hole: list[tuple[float, float]] | None = None) -> None:
        """`outline` (xz) swept from y0 to y1, less `hole` if there is one."""
        faces = []
        at = lambda ring, y: [(x, y, z) for x, z in ring]  # noqa: E731
        rings = [(outline, 1)] + ([(hole, -1)] if hole else [])
        faces.append(self.face((0, -1, 0), at(outline, y0), [at(hole, y0)] if hole else []))
        faces.append(self.face((0, 1, 0), at(outline, y1), [at(hole, y1)] if hole else []))
        for ring, outward in rings:
            cx = sum(x for x, _ in ring) / len(ring)
            cz = sum(z for _, z in ring) / len(ring)
            for (ax, az), (bx, bz) in zip(ring, ring[1:] + ring[:1]):
                # Perpendicular to the side in xz, away from the solid.
                nx, nz = bz - az, -(bx - ax)
                length = math.hypot(nx, nz)
                nx, nz = nx / length, nz / length
                if (nx * ((ax + bx) / 2 - cx) + nz * ((az + bz) / 2 - cz)) * outward < 0:
                    nx, nz = -nx, -nz
                faces.append(self.face((nx, 0, nz), [(ax, y0, az), (bx, y0, bz), (bx, y1, bz), (ax, y1, az)]))
        shell = self.add(f"CLOSED_SHELL('',({','.join(f'#{f}' for f in faces)}))")
        self.solids.append((self.add(f"MANIFOLD_SOLID_BREP('',#{shell})"), colour))

    def write(self, path: Path, name: str) -> None:
        add = self.add
        context = add("APPLICATION_CONTEXT('automotive design')")
        add(f"APPLICATION_PROTOCOL_DEFINITION('international standard','automotive_design',2000,#{context})")
        product_context = add(f"PRODUCT_CONTEXT('',#{context},'mechanical')")
        product = add(f"PRODUCT('{name}','{name}','',(#{product_context}))")
        formation = add(f"PRODUCT_DEFINITION_FORMATION('','',#{product})")
        definition_context = add(f"PRODUCT_DEFINITION_CONTEXT('part definition',#{context},'design')")
        definition = add(f"PRODUCT_DEFINITION('design','',#{formation},#{definition_context})")
        shape = add(f"PRODUCT_DEFINITION_SHAPE('','',#{definition})")
        mm = add("(LENGTH_UNIT()NAMED_UNIT(*)SI_UNIT(.MILLI.,.METRE.))")
        radian = add("(NAMED_UNIT(*)PLANE_ANGLE_UNIT()SI_UNIT($,.RADIAN.))")
        steradian = add("(NAMED_UNIT(*)SI_UNIT($,.STERADIAN.)SOLID_ANGLE_UNIT())")
        accuracy = add(f"UNCERTAINTY_MEASURE_WITH_UNIT(LENGTH_MEASURE(1.E-07),#{mm},'distance_accuracy_value',"
                       f"'confusion accuracy')")
        geometry = add(f"(GEOMETRIC_REPRESENTATION_CONTEXT(3)GLOBAL_UNCERTAINTY_ASSIGNED_CONTEXT((#{accuracy}))"
                       f"GLOBAL_UNIT_ASSIGNED_CONTEXT((#{mm},#{radian},#{steradian}))REPRESENTATION_CONTEXT('',''))")
        origin = add(f"AXIS2_PLACEMENT_3D('',#{self.point((0, 0, 0))},#{self.direction((0, 0, 1))},"
                     f"#{self.direction((1, 0, 0))})")
        items = ",".join(f"#{solid}" for solid, _ in self.solids)
        representation = add(f"ADVANCED_BREP_SHAPE_REPRESENTATION('{name}',(#{origin},{items}),#{geometry})")
        add(f"SHAPE_DEFINITION_REPRESENTATION(#{shape},#{representation})")
        styled = []
        for solid, (r, g, b) in self.solids:
            colour = add(f"COLOUR_RGB('',{self.real(r)},{self.real(g)},{self.real(b)})")
            fill_colour = add(f"FILL_AREA_STYLE_COLOUR('',#{colour})")
            fill = add(f"FILL_AREA_STYLE('',(#{fill_colour}))")
            fill_area = add(f"SURFACE_STYLE_FILL_AREA(#{fill})")
            side = add(f"SURFACE_SIDE_STYLE('',(#{fill_area}))")
            usage = add(f"SURFACE_STYLE_USAGE(.BOTH.,#{side})")
            style = add(f"PRESENTATION_STYLE_ASSIGNMENT((#{usage}))")
            styled.append(add(f"STYLED_ITEM('',(#{style}),#{solid})"))
        add(f"MECHANICAL_DESIGN_GEOMETRIC_PRESENTATION_REPRESENTATION('',({','.join(f'#{s}' for s in styled)}),"
            f"#{geometry})")
        body = "\n".join(f"#{i}={line};" for i, line in enumerate(self.lines, 1))
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(
            "ISO-10303-21;\nHEADER;\n"
            f"FILE_DESCRIPTION(('{name}: a plain stand-in drawn by make-demo-board.py'),'2;1');\n"
            f"FILE_NAME('{path.name}','',(''),(''),'make-demo-board.py','','');\n"
            "FILE_SCHEMA(('AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }'));\nENDSEC;\nDATA;\n"
            f"{body}\nENDSEC;\nEND-ISO-10303-21;\n")


def usb_c_model(package: Path) -> Path:
    """Writes the USB-C connector's model where its package in the project pool looks for it."""
    packages = [json.loads(f.read_text()) for f in (package / "pool" / "packages").rglob("*.json")]
    usb = next(p for p in packages if p["name"] == "USB4110-GF-A")
    # The project pool's copy names it in the pool's model cache.
    path = package / "pool" / usb["models"][usb["default_model"]]["filename"]
    width, height = USB_C_SHELL
    z = height / 2
    inside = stadium(width - 2 * USB_C_WALL, height - 2 * USB_C_WALL, z)
    step = Step()
    back_wall = USB_C_BACK - USB_C_WALL
    step.prism(stadium(width, height, z), USB_C_FRONT, back_wall, METAL, hole=inside)
    step.prism(stadium(width, height, z), back_wall, USB_C_BACK, METAL)
    # Dark inside, at the back of the opening and the tongue standing in it.
    step.prism(stadium(width - 2 * USB_C_WALL - 0.02, height - 2 * USB_C_WALL - 0.02, z), back_wall - 0.6, back_wall,
               BLACK)
    tw, tt = USB_C_TONGUE
    step.prism([(tw / 2, z - tt / 2), (tw / 2, z + tt / 2), (-tw / 2, z + tt / 2), (-tw / 2, z - tt / 2)],
               USB_C_FRONT + 0.6, back_wall - 0.6, BLACK)
    step.write(path, "USB4110-GF-A")
    return path


# Parts too small for a designator on the silkscreen: theirs stays on the
# assembly layer, as on most boards this dense.
NO_SILKSCREEN = ("C", "R", "D")


def omit_passive_silkscreen(package: Path) -> None:
    """Sets Horizon's Omit Silkscreen on the small parts. No edit op does, so
    it is set in board.json itself, changing only that key."""
    block = json.loads((package / "top_block.json").read_text())
    board_file = package / "board.json"
    text = board_file.read_text()
    for component, item in block["components"].items():
        if not item["refdes"].startswith(NO_SILKSCREEN):
            continue
        pattern = re.compile(r'("component": "%s",\n(?:\s+"\w+": \w+,\n)*?\s+)"omit_silkscreen": false'
                             % re.escape(component))
        text, count = pattern.subn(r'\1"omit_silkscreen": true', text)
        if count != 1:
            raise SystemExit(f"could not set omit_silkscreen on {item['refdes']}")
    board_file.write_text(text)


if __name__ == "__main__":
    main()
