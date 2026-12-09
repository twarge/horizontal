#!/usr/bin/env python3
"""Builds the demo project the screenshots show: scripts/screenshots/demo/sensor-node.horizontal.

    python3 -I scripts/screenshots/make-demo-board.py [--pool <horizon-pool>] [--out <package>]

The demo is a small, made-up USB data logger: a USB-C input with ESD
protection and a 3.3 V regulator, an STM32H503 with its crystal, decoupling
and a Tag-Connect debug footprint, and a 24-bit ADC behind an op-amp buffer
and a 2.048 V reference. Nobody's real design, nothing private: every part is
a public horizon-pool part, cached in the project's own pool so the project
opens with no pool installed. Those pool files keep horizon-pool's licence
(CC BY-SA 4.0 with its exception for designs), whose text sits beside them in
the project pool; the design itself is this repository's.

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
    "USBLC6": "diode/tvs/USBLC6-2SC6Y.json",
    "RT9193": "ic/regulator/richtek/RT9193-33GB.json",
    "XTAL12M": "passive/crystal/ndk/NX3225SA-12.000M-STD-CRS-2.json",
    "TC2050": "connector/tag-connect/TC2050-IDC-NL.json",
    "LTC2400": "ic/adc/ltc/LTC2400CS8.json",
    "ADR440": "ic/regulator/analog/ADR440BRZ.json",
    "OPA1612": "ic/opamp/opa16xx/OPA1612AIDR.json",
    "LED-R": "opto/led/LTST-C191KRKT.json",
    "LED-G": "opto/led/LTST-C190KGKT.json",
    "HDR1x2": "connector/header/pin/2.54/1x2-vertical.json",
    "HDR1x4": "connector/header/pin/2.54/1x4-vertical.json",
    "100n-0402": "passive/capacitor/cpl/CPL-CAP-X7R-0402-100NF-16V.json",
    "1u-0402": "passive/capacitor/cpl/CPL-CAP-X5R-0402-1UF-6.3V.json",
    "10p-0402": "passive/capacitor/cpl/CPL-CAP-C0G-0402-10PF-50V.json",
    "100n-0603": "passive/capacitor/cpl/CPL-CAP-X7R-0603-100NF-50V.json",
    "1u-0603": "passive/capacitor/cpl/CPL-CAP-X7R-0603-1UF-25V.json",
    "4u7-0603": "passive/capacitor/cpl/CPL-CAP-X5R-0603-4.7UF-10V.json",
    "22n-0603": "passive/capacitor/cpl/CPL-CAP-X7R-0603-22NF-50V.json",
    "1n-0603": "passive/capacitor/cpl/CPL-CAP-C0G-0603-1NF-50V.json",
    "10u-0805": "passive/capacitor/cpl/CPL-CAP-X5R-0805-10UF-16V.json",
    "1k": "passive/resistor/cpl/CPL-RES-0603-1K-0.1W.json",
    "5k6": "passive/resistor/cpl/CPL-RES-0603-5.6K-0.1W.json",
    "10k": "passive/resistor/cpl/CPL-RES-0603-10K-0.1W.json",
    "100R": "passive/resistor/cpl/CPL-RES-0603-100-0.1W.json",
}

SHEETS = ["Power", "MCU", "Analog"]

# refdes: (part, sheet, {pin: net}). A pin left out is marked not connected.
# Pins with a gate are "Gate/pin". A net whose name starts with "_" is a local
# one with no name, made by the wires that join its pins.
COMPONENTS: dict[str, tuple[str, str, dict[str, str]]] = {
    # Power
    "J101": ("USB-C", "Power", {"VBUS": "VBUS", "GND": "GND", "Shield": "GND", "CC1": "CC1", "CC2": "CC2",
                                "D+": "USB_DP", "D-": "USB_DM"}),
    "U101": ("USBLC6", "Power", {"IO1A": "USB_DP", "IO1B": "USB_DP", "IO2A": "USB_DM", "IO2B": "USB_DM",
                                 "VDD": "VBUS", "VSS": "GND"}),
    "R101": ("5k6", "Power", {"A": "CC1", "B": "GND"}),
    "R102": ("5k6", "Power", {"A": "CC2", "B": "GND"}),
    "C101": ("10u-0805", "Power", {"A": "VBUS", "B": "GND"}),
    "C102": ("1u-0603", "Power", {"A": "VBUS", "B": "GND"}),
    "U102": ("RT9193", "Power", {"VIN": "VBUS", "EN": "VBUS", "GND": "GND", "BP": "_LDO_BP", "VOUT": "+3V3"}),
    "C103": ("22n-0603", "Power", {"A": "_LDO_BP", "B": "GND"}),
    "C104": ("1u-0603", "Power", {"A": "+3V3", "B": "GND"}),
    "R103": ("1k", "Power", {"A": "+3V3", "B": "_PWR_LED"}),
    "D101": ("LED-G", "Power", {"A": "_PWR_LED", "K": "GND"}),
    # MCU
    "U201": ("STM32H503", "MCU", {
        "VBAT": "+3V3", "VDD": "+3V3", "VDDA/VREF+": "+3V3", "VSS": "GND", "VSSA/VREF-": "GND",
        "VCAP1": "VCAP1", "VCAP2": "VCAP2", "PH0-OSC_IN": "HSE_IN", "PH1-OSC_OUT": "HSE_OUT",
        "NRST": "NRST", "BOOT0": "BOOT0", "PA11": "USB_DM", "PA12": "USB_DP",
        "PA13": "SWDIO", "PA14": "SWCLK", "PB3": "SWO",
        "PA4": "ADC_CS", "PA5": "ADC_SCK", "PA6": "ADC_SDO",
        "PB0": "LED1", "PB1": "LED2", "PB6": "I2C_SCL", "PB7": "I2C_SDA"}),
    "C201": ("100n-0402", "MCU", {"A": "+3V3", "B": "GND"}),
    "C202": ("100n-0402", "MCU", {"A": "+3V3", "B": "GND"}),
    "C203": ("100n-0402", "MCU", {"A": "+3V3", "B": "GND"}),
    "C204": ("4u7-0603", "MCU", {"A": "+3V3", "B": "GND"}),
    "C205": ("100n-0402", "MCU", {"A": "+3V3", "B": "GND"}),
    "C206": ("1u-0402", "MCU", {"A": "+3V3", "B": "GND"}),
    "C207": ("4u7-0603", "MCU", {"A": "VCAP1", "B": "GND"}),
    "C208": ("4u7-0603", "MCU", {"A": "VCAP2", "B": "GND"}),
    "C209": ("100n-0402", "MCU", {"A": "NRST", "B": "GND"}),
    "R201": ("10k", "MCU", {"A": "BOOT0", "B": "GND"}),
    "Y201": ("XTAL12M", "MCU", {"A": "HSE_IN", "B": "HSE_OUT", "SHIELD": "GND"}),
    "C210": ("10p-0402", "MCU", {"A": "HSE_IN", "B": "GND"}),
    "C211": ("10p-0402", "MCU", {"A": "HSE_OUT", "B": "GND"}),
    "J201": ("TC2050", "MCU", {"1": "+3V3", "2": "SWDIO", "3": "GND", "4": "SWCLK", "5": "GND", "6": "SWO",
                               "9": "GND", "10": "NRST"}),
    "R202": ("1k", "MCU", {"A": "LED1", "B": "_LED1_A"}),
    "D201": ("LED-R", "MCU", {"A": "_LED1_A", "K": "GND"}),
    "R203": ("1k", "MCU", {"A": "LED2", "B": "_LED2_A"}),
    "D202": ("LED-G", "MCU", {"A": "_LED2_A", "K": "GND"}),
    # Analog
    "J301": ("HDR1x2", "Analog", {"1": "AIN", "2": "GND"}),
    "J302": ("HDR1x4", "Analog", {"1": "+3V3", "2": "I2C_SCL", "3": "I2C_SDA", "4": "GND"}),
    "R301": ("10k", "Analog", {"A": "AIN", "B": "_AIN_F"}),
    "C301": ("1n-0603", "Analog", {"A": "_AIN_F", "B": "GND"}),
    "U301": ("OPA1612", "Analog", {"A/+": "_AIN_F", "A/-": "_AIN_BUF", "A/Out": "_AIN_BUF",
                                   "B/+": "_VREF", "B/-": "VREF_BUF", "B/Out": "VREF_BUF",
                                   "Power/Vcc": "VBUS", "Power/GND": "GND"}),
    "C302": ("100n-0603", "Analog", {"A": "VBUS", "B": "GND"}),
    "R302": ("100R", "Analog", {"A": "_AIN_BUF", "B": "_ADC_IN"}),
    "C303": ("1n-0603", "Analog", {"A": "_ADC_IN", "B": "GND"}),
    "U302": ("ADR440", "Analog", {"VIN": "VBUS", "GND": "GND", "VOUT": "_VREF"}),
    "C304": ("100n-0603", "Analog", {"A": "VBUS", "B": "GND"}),
    "C305": ("1u-0603", "Analog", {"A": "_VREF", "B": "GND"}),
    "U303": ("LTC2400", "Analog", {"Vcc": "+3V3", "Vref": "VREF_BUF", "Vin": "_ADC_IN", "GND": "GND",
                                   "SCK": "ADC_SCK", "SDO": "ADC_SDO", "~CS": "ADC_CS", "Fo": "GND"}),
    "C306": ("100n-0603", "Analog", {"A": "+3V3", "B": "GND"}),
    "C307": ("100n-0603", "Analog", {"A": "VREF_BUF", "B": "GND"}),
}

POWER_NETS = {"GND", "+3V3", "VBUS"}

# --- The schematic ----------------------------------------------------------------
#
# Where each symbol goes: sheet, x, y (mm), angle, and the symbol's name where
# its unit has several. A gate is "U301/A".

SYMBOLS: dict[str, tuple] = {
    # Power: USB-C and ESD on the left, the regulator on the right
    "J101": ("Power", 0, 0, 0),
    "U101": ("Power", 57.5, 5, 0),
    "R101": ("Power", 25, -27.5, 270),
    "R102": ("Power", 40, -27.5, 270),
    "C101": ("Power", 85, 21.25, 0),
    "C102": ("Power", 95, 21.25, 0),
    "U102": ("Power", 120, 22.5, 0),
    "C103": ("Power", 140, 7.5, 0),
    "C104": ("Power", 147.5, 21.25, 0),
    "R103": ("Power", 167.5, 18.75, 270),
    "D101": ("Power", 167.5, 7.5, 90),
    # MCU: the part in the middle, its decoupling above, small parts round it
    "U201": ("MCU", 0, 0, 0),
    "C201": ("MCU", -30, 65, 0),
    "C202": ("MCU", -20, 65, 0),
    "C203": ("MCU", -10, 65, 0),
    "C204": ("MCU", 0, 65, 0),
    "C205": ("MCU", 10, 65, 0),
    "C206": ("MCU", 20, 65, 0),
    "C207": ("MCU", -30, -70, 0),
    "C208": ("MCU", -17.5, -70, 0),
    "C209": ("MCU", -5, -70, 0),
    "R201": ("MCU", 15, -70, 270),
    "Y201": ("MCU", 75, -25, 90),
    "C210": ("MCU", 62.5, -32.5, 0),
    "C211": ("MCU", 87.5, -32.5, 0),
    "J201": ("MCU", -75, -5, 0, "Generic 10 pin connector (2\u00d75)"),
    "R202": ("MCU", 55, 27.5, 0),
    "D201": ("MCU", 62.5, 22.5, 90),
    "R203": ("MCU", 55, 10, 0),
    "D202": ("MCU", 62.5, 5, 90),
    # Analog: input filter and buffer, reference, ADC, decoupling, expansion
    "J301": ("Analog", 0, 0, 0, "Generic 2 pin connector (1\u00d72)"),
    "R301": ("Analog", 22.5, 1.25, 0),
    "C301": ("Analog", 32.5, -5, 0),
    "U301/A": ("Analog", 52.5, -1.25, 0),
    "R302": ("Analog", 70, -1.25, 0),
    "C303": ("Analog", 80, -7.5, 0),
    "U303": ("Analog", 105, 2.5, 0),
    "U302": ("Analog", 10, -31.25, 0),
    "C305": ("Analog", 27.5, -33.75, 0),
    "U301/B": ("Analog", 45, -30, 0),
    "U301/Power": ("Analog", 107.5, -30, 0),
    "C302": ("Analog", 125, -30, 0),
    "C304": ("Analog", 135, -30, 0),
    "C306": ("Analog", 152.5, -30, 0),
    "C307": ("Analog", 165, -30, 0),
    "J302": ("Analog", 0, -60, 0, "Generic 4 pin connector (1\u00d74)"),
}

# What a symbol's value text draws instead, where the part's value is long.
CUSTOM_VALUES = {"J301": "Analog in", "J302": "I2C"}

# Wires: each a path of pins ("R103.B", "U301/A.Out") and corners (x, y) on
# one sheet. A path may end in ("power", orientation), a power symbol on its
# last corner, or ("label", orientation), a net label there. A corner two
# paths share is one junction.
WIRES: list[list] = [
    # Power
    ["J101.VBUS", (12.5, 13.75), (12.5, 17.5), ("power", "up")],
    ["J101.GND", (17.5, -13.75), (17.5, -17.5), ("power", "down")],
    ["U101.VDD", (57.5, 17.5), ("power", "up")],
    ["C101.A", "C102.A", (105, 25), "U102.VIN"],
    ["U102.EN", (105, 20), (105, 25)],
    ["C101.A", (80, 25), (80, 30), ("power", "up")],
    ["C101.B", "C102.B"],
    ["C101.B", (80, 17.5), (80, 15), ("power", "down")],
    ["U102.VOUT", "C104.A", (167.5, 25), "R103.A"],
    [(167.5, 25), (167.5, 30), ("power", "up")],
    ["R103.B", "D101.A"],
    ["U102.BP", (140, 20), "C103.A"],
    # MCU
    ["U201.VDDA/VREF+", (-7.5, 40), (3.75, 40), (10, 40), "U201.VBAT"],
    ["U201.VDD", (3.75, 40)],
    [(-7.5, 40), (-12.5, 40), (-12.5, 42.5), ("power", "up")],
    ["C201.A", "C202.A", "C203.A", "C204.A", "C205.A", "C206.A"],
    ["C201.B", "C202.B", "C203.B", "C204.B", "C205.B", "C206.B"],
    ["C201.A", (-35, 68.75), (-35, 73.75), ("power", "up")],
    ["C201.B", (-35, 61.25), (-35, 58.75), ("power", "down")],
    ["Y201.A", (62.5, -25), "C210.A"],
    ["Y201.B", (87.5, -25), "C211.A"],
    [(62.5, -25), (57.5, -25), ("label", "left")],
    [(87.5, -25), (92.5, -25), ("label", "right")],
    ["J201.1", (-92.5, 0), (-92.5, 5), ("power", "up")],
    ["J201.3", (-92.5, -2.5), (-92.5, -5), (-92.5, -10), (-92.5, -12.5), ("power", "down")],
    ["J201.5", (-92.5, -5)],
    ["J201.9", (-92.5, -10)],
    ["R202.B", (62.5, 27.5), "D201.A"],
    ["R203.B", (62.5, 10), "D202.A"],
    # Analog
    ["J301.1", "R301.A"],
    ["J301.2", (8.75, -1.25), (8.75, -5), ("power", "down")],
    ["R301.B", (32.5, 1.25), "U301/A.+"],
    ["C301.A", (32.5, 1.25)],
    ["U301/A.Out", (62.5, -1.25), "R302.A"],
    [(62.5, -1.25), (62.5, -8.75), (42.5, -8.75), (42.5, -3.75), "U301/A.-"],
    ["R302.B", (80, -1.25), "U303.Vin"],
    ["C303.A", (80, -1.25)],
    ["U303.GND", (92.5, -3.75), (92.5, -7.5), ("power", "down")],
    ["U303.Vcc", (92.5, 8.75), (92.5, 17.5), ("power", "up")],
    ["U302.VIN", (-5, -27.5), (-5, -22.5), ("power", "up")],
    ["U302.VOUT", (27.5, -27.5), "U301/B.+"],
    ["C305.A", (27.5, -27.5)],
    ["U301/B.Out", (55, -30), (55, -37.5), (35, -37.5), (35, -32.5), "U301/B.-"],
    [(55, -30), (60, -30), ("label", "right")],
    ["C302.A", "C304.A"],
    ["C302.B", "C304.B"],
    ["C302.A", (120, -26.25), (120, -21.25), ("power", "up")],
    ["C302.B", (120, -33.75), (120, -36.25), ("power", "down")],
    ["C306.A", (147.5, -26.25), (147.5, -21.25), ("power", "up")],
    ["J302.1", (10, -56.25), (10, -52.5), ("power", "up")],
    ["J302.4", (10, -63.75), (10, -67.5), ("power", "down")],
]

# Net labels on wires: sheet, net, x, y, the way the text runs.
LABELS = [("Analog", "AIN", 10, 1.25, "right")]

# Pins a wire reaches that still get a label or power symbol of their own.
# Every connected pin no wire reaches gets one anyway.
TERMINATE_TOO: list[str] = []

# Headings on the sheets: sheet, x, y, text.
TEXTS = [
    ("Power", -5, 27.5, "USB-C input and ESD protection"),
    ("Power", 77.5, 37.5, "3.3 V regulator"),
    ("MCU", -37.5, 80, "Decoupling"),
    ("MCU", -20, 50, "STM32H503 microcontroller"),
    ("MCU", 55, -12.5, "12 MHz crystal"),
    ("MCU", -97.5, 12.5, "SWD (Tag-Connect TC2050)"),
    ("MCU", 50, 37.5, "Status LEDs"),
    ("MCU", -35, -48.75, "Core supply, reset, boot"),
    ("Analog", -5, 12.5, "Input filter and buffer"),
    ("Analog", 90, 27.5, "24-bit ADC"),
    ("Analog", -7.5, -15, "2.048 V reference"),
    ("Analog", 102.5, -16.25, "Decoupling"),
    ("Analog", -5, -47.5, "Expansion (I2C)"),
]


# --- The board ----------------------------------------------------------------------
#
# Two layers, 54 x 34 mm, the origin at the bottom left corner. USB-C on the
# left edge, the microcontroller in the middle with its decoupling at its
# supply pins, the analog chain and the headers on the right.

BOARD_W, BOARD_H, CHAMFER = 54.0, 34.0, 1.0

# refdes: x, y (mm), angle
PLACEMENT: dict[str, tuple[float, float, float]] = {
    "J101": (3.1, 17.0, 270),
    "U101": (13.0, 17.0, 180),
    "R101": (10.4, 23.4, 90),
    "R102": (10.4, 10.6, 90),
    "U102": (15.0, 28.0, 0),
    "C101": (9.6, 28.5, 90),
    "C102": (11.7, 28.5, 90),
    "C103": (18.5, 26.6, 90),
    "C104": (18.5, 30.0, 90),
    "R103": (4.0, 28.4, 0),
    "D101": (4.0, 30.8, 0),
    "U201": (26.0, 17.0, 180),
    "C201": (23.25, 22.4, 90),
    "C202": (20.5, 14.5, 0),
    "C203": (30.4, 12.0, 90),
    "C204": (20.5, 12.6, 0),
    "C205": (31.5, 14.0, 0),
    "C206": (31.5, 18.6, 0),
    "C207": (25.0, 22.6, 90),
    "C208": (28.0, 11.6, 0),
    "C209": (12.6, 8.4, 0),
    "R201": (31.2, 10.0, 0),
    "Y201": (34.6, 16.5, 90),
    "C210": (37.6, 18.2, 90),
    "C211": (37.6, 14.8, 90),
    "J201": (15.5, 5.0, 0),
    "R202": (22.0, 28.4, 0),
    "D201": (22.0, 30.8, 0),
    "R203": (26.0, 28.4, 0),
    "D202": (26.0, 30.8, 0),
    "J301": (51.2, 25.5, 0),
    "R301": (47.0, 24.4, 0),
    "C301": (44.4, 22.0, 90),
    "U301": (44.0, 15.0, 0),
    "C302": (49.4, 16.4, 90),
    "R302": (40.6, 21.6, 90),
    "C303": (38.6, 21.6, 90),
    "U303": (36.0, 27.0, 180),
    "C306": (40.8, 28.6, 0),
    "C307": (40.8, 30.4, 0),
    "U302": (43.5, 6.0, 0),
    "C304": (39.2, 8.6, 90),
    "C305": (47.8, 8.6, 90),
    "J302": (51.2, 6.5, 0),
}

# Text on the top silkscreen (layer 20): x is where it starts, y its middle;
# then size, angle and the text. The connectors' names go below J301 and
# beside J302, clear of their designators above them.
BOARD_TEXTS = [  # layer, x, y, size, angle, text
    (20, 34.5, 32.5, 1.0, 0, "SENSOR NODE  REV A"),
    (20, 50.1, 22.1, 1.0, 0, "AIN"),
    (20, 49.2, 3.0, 1.0, 90, "I2C"),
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
    ops: list[dict] = [{"op": "rename_sheet", "sheet": 1, "name": SHEETS[0]}]
    ops += [{"op": "add_sheet", "name": name} for name in SHEETS[1:]]
    for refdes, (part, _sheet, _pins) in COMPONENTS.items():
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
    pin_ends: dict[str, tuple[str, float, float]] = {}  # "U301/A.Out" -> sheet, x, y
    ops: list[dict] = []
    for key, (sheet, x, y, angle, *name) in SYMBOLS.items():
        refdes, _, gate = key.partition("/")
        part = pool_uuid(pool, PARTS[COMPONENTS[refdes][0]])
        symbol, pins = project_pool.symbol(part, gate or None, name[0] if name else None)
        op = {"op": "place_symbol", "component": refdes, "sheet": sheet, "x_mm": x, "y_mm": y,
              "angle_deg": angle, "symbol": symbol}
        if gate:
            op["gate"] = gate
        ops.append(op)
        turn = math.radians(angle)
        for pin, (px, py) in pins.items():
            pin_ends[f"{key}.{pin}"] = (sheet, round(x + px * math.cos(turn) - py * math.sin(turn), 4),
                                        round(y + px * math.sin(turn) + py * math.cos(turn), 4))
    # Every pin on its net first, so the wires and labels know theirs.
    gated = {key.split("/")[0] for key in SYMBOLS if "/" in key}
    local_nets: set[str] = set()
    for refdes, (_part, _sheet, pins) in COMPONENTS.items():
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
        pins = COMPONENTS[refdes][2]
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
        sheet = pin_ends[pins_here[0]][0] if pins_here else None
        net = net_of(pins_here[0]) if pins_here else None
        if net is None:
            for n in nodes:
                for (s, x, y), found in corner_nets.items():
                    if (x, y) == n:
                        sheet, net = s, found
        if net is None:
            raise SystemExit(f"wire {number} reaches no pin and no earlier corner")
        ends = []
        for node in nodes:
            if isinstance(node, str):
                if pin_ends[node][0] != sheet:
                    raise SystemExit(f"wire {number}: {node} is on another sheet")
                wired.add(node)
                ends.append(end(node))
            else:
                key = (sheet, float(node[0]), float(node[1]))
                if key not in junctions:
                    junctions[key] = f"j{len(junctions)}"
                    corner_nets[key] = net
                    ops.append({"op": "place_junction", "id": junctions[key], "net": net, "sheet": sheet,
                                "x_mm": node[0], "y_mm": node[1]})
                ends.append({"kind": "junction", "junction": junctions[key]})
        for a, b in zip(ends, ends[1:]):
            ops.append({"op": "draw_net_line", "sheet": sheet, "from": a, "to": b})
        if tail:
            x, y = nodes[-1]
            if tail[0] == "power":
                ops.append({"op": "place_power_symbol", "net": net, "sheet": sheet, "x_mm": x, "y_mm": y,
                            "orientation": tail[1]})
            else:
                ops.append({"op": "place_net_label", "net": net, "sheet": sheet, "x_mm": x, "y_mm": y,
                            "orientation": tail[1]})
    for reference in pin_ends:
        refdes, gate, pin = split_pin(reference)
        if refdes not in COMPONENTS:
            continue
        connected = COMPONENTS[refdes][2]
        if connected.get(f"{gate}/{pin}" if gate else pin, "_").startswith("_"):
            continue
        if reference in wired and reference not in TERMINATE_TOO:
            continue
        op = {"op": "terminate_pin", "component": refdes, "pin": pin, "length_mm": 2.5}
        if gate:
            op["gate"] = gate
        ops.append(op)
    for refdes in COMPONENTS:
        ops.append({"op": "set_no_connect", "component": refdes, "all": True})
    for sheet, net, x, y, orientation in LABELS:
        ops.append({"op": "place_net_label", "net": net, "sheet": sheet, "x_mm": x, "y_mm": y,
                    "orientation": orientation})
    for refdes, text in CUSTOM_VALUES.items():
        ops.append({"op": "set_custom_value", "component": refdes, "custom_value": text})
    for sheet, x, y, text in TEXTS:
        ops.append({"op": "place_text", "sheet": sheet, "x_mm": x, "y_mm": y, "text": text, "size_mm": 2.5})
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
ROUTE_FIRST = ["USB_DP", "USB_DM", "HSE_IN", "HSE_OUT"]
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


# The microcontroller's ground pins, tied to its exposed pad by a short track
# to a point inside the pad: pin, then that point.
QFN_GROUND = {"23": (23.75, 19.0), "35": (24.0, 14.75), "47": (28.25, 15.0), "8": (28.0, 17.75)}


def qfn_ground(engine: Engine) -> None:
    x0, y0 = PLACEMENT["U201"][:2]
    ops: list[dict] = []
    for pin, (x, y) in QFN_GROUND.items():
        ops.append({"op": "place_track", "layer": 0, "net": "GND", "width_mm": 0.2,
                    "from": {"component": "U201", "pad": pin}, "to": {"x_mm": x, "y_mm": y}})
        ops.append({"op": "place_track", "layer": 0, "net": "GND", "width_mm": 0.2,
                    "from": {"x_mm": x, "y_mm": y}, "to": {"component": "U201", "pad": "PAD"}})
    for dx in (-1.5, 0, 1.5):
        for dy in (-1.5, 0, 1.5):
            ops.append({"op": "place_via", "net": "GND", "x_mm": x0 + dx, "y_mm": y0 + dy})
    engine.apply(ops)


# The I2C pins sit between BOOT0 and the exposed pad, too close together for
# the router to bring both out: each leaves by a short track to a via of its
# own, staggered, before anything else is routed. Pin, then the track's
# corners; the via is at the last.
ESCAPES = {"42": ("I2C_SCL", [(25.75, 12.95), (25.3, 12.5)]),
           "43": ("I2C_SDA", [(26.25, 11.75)])}


def escape(engine: Engine) -> None:
    ops: list[dict] = []
    for pin, (net, corners) in ESCAPES.items():
        start: dict = {"component": "U201", "pad": pin}
        for x, y in corners:
            ops.append({"op": "place_track", "layer": 0, "net": net, "width_mm": 0.2,
                        "from": start, "to": {"x_mm": x, "y_mm": y}})
            start = {"x_mm": x, "y_mm": y}
        ops.append({"op": "place_via", "net": net, "x_mm": corners[-1][0], "y_mm": corners[-1][1]})
    engine.apply(ops)


# Designators moved off the pads round them: refdes, x, y (mm).
DESIGNATORS = {"U201": (28.2, 22.3), "Y201": (33.2, 19.8), "J201": (14.0, 1.0)}


def move_designators(engine: Engine) -> None:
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
        if pad["through_hole"] or (pad["refdes"] == "U201" and (pad["pad"] in QFN_GROUND or pad["pad"] == "PAD")):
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
    parser.add_argument("--out", default=str(ROOT / "scripts/screenshots/demo/sensor-node.horizontal"))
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
        project = engine.call("new_project", path=str(out), name="sensor-node", blank_board=True)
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
    qfn_ground(engine)
    escape(engine)
    failed = route(engine) + ground(engine)
    move_designators(engine)
    engine.call("pour_planes")
    engine.call("close_project")
    omit_passive_silkscreen(out)
    credit_pool(out, pool)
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
        "its exception for designs that use them.\n")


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
