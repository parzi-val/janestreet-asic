#!/usr/bin/env python3
"""Sum extracted wire load on the same buffer outputs counted by compare_spi."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re


def clock_load(netlist, spef, activity):
    data = netlist.read_bytes()
    if sha256(data).hexdigest() != activity["netlist_sha256"]:
        raise ValueError("Activity belongs to another netlist")
    outputs = set()
    for pins in re.findall(r"\bsg13cmos5l_buf_\d+\s+(?:clkbuf_|resident_clock_)\w+\s*\(([^;]+)\);",
                           data.decode()):
        outputs.add(re.search(r"\.X\((\w+)\)", pins)[1])
    if not outputs:
        raise ValueError("Expected a routed Resident clock tree")
    dummy_loads = len(re.findall(r"\bclkload\d+\s*\(\.A\([^)]+\)\);", data.decode()))
    names, loads = {}, {}
    units = False
    with spef.open() as source:
        for line in source:
            if line.startswith("*C_UNIT"):
                units = True
                if line.split()[1:] != ["1", "PF"]:
                    raise ValueError("Expected SPEF capacitances in pF")
            elif line.startswith("*D_NET "):
                _, symbol, cap = line.split()
                if names.get(symbol) in outputs:
                    loads[names[symbol]] = float(cap)
            elif line.startswith("*") and line[1:2].isdigit():
                fields = line.split()
                if len(fields) == 2 and fields[1] in outputs:
                    names[fields[0]] = fields[1]
    if not units:
        raise ValueError("Missing capacitance units")
    if loads.keys() != outputs:
        raise ValueError(f"Missing clock wires: {outputs - loads.keys()}")
    for mode in ("fifo", "table"):
        counts = activity[mode]
        if (counts["clock_outputs"] != len(outputs) or counts["clock"] != 4358 * len(outputs)
                or counts["dummy_loads"] != dummy_loads or counts["dummy_clock"] != 4358 * dummy_loads
                or counts["clock"] + counts["dummy_clock"] + counts["other_cell"] != counts["cell"]):
            raise ValueError(f"Unexpected measurement window or buffer count for {mode}")
    return {"clock_buffers": len(outputs), "clock_wire_pf": round(sum(loads.values()), 6)}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for field in ("netlist", "spef", "counts"):
        parser.add_argument(field, type=Path)
    args = parser.parse_args()
    print(json.dumps(clock_load(args.netlist, args.spef, json.loads(args.counts.read_text()))))
