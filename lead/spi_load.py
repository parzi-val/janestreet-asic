"""Estimate routed load switching from matched SPI traces, SPEF and Liberty."""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import re


def pin_caps(paths):
    pins = {}
    for path in paths:
        text = path.read_text()
        if not re.search(r"capacitive_load_unit\s*\(1,\s*pf\)", text, re.I):
            raise ValueError("Expected pF Liberty units")
        for cell in re.split(r"(?m)^\s*cell\s*\(", text)[1:]:
            name = cell.split(")", 1)[0]
            for port in re.split(r"(?m)^\s*(?:pin|bus)\s*\(", cell)[1:]:
                cap = re.search(r"(?m)^\s*capacitance\s*:\s*([\d.eE+-]+)", port.split("}", 1)[0])
                if cap:
                    pins[name, port.split(")", 1)[0]] = float(cap[1])
    return pins


def loads(path, pins):
    names, wire, inputs, clocks = {}, {}, Counter(), set()
    units = False
    with path.open() as spef:
        for line in spef:
            if line.startswith("*C_UNIT"):
                units = line.split()[1:] == ["1", "PF"]
            elif line.startswith("*D_NET "):
                _, code, value = line.split()
                net = names[code]
                wire[net] = float(value)
            elif line.startswith("*I "):
                _, instance, role, _, cell = line.split()
                symbol, port = instance.split(":")
                if role == "I":
                    if (cell, port) not in pins:
                        port = port.split("[")[0]  # Shared bus default, per bit.
                    if (cell, port) in pins:
                        inputs[net] += pins[cell, port]
                    else:
                        inputs[net] = float("nan")
                if role == "O" and names[symbol].startswith(("clkbuf_", "resident_clock_")):
                    clocks.add(net)
                if port == "GCLK":
                    clocks.add(net)
            elif line.startswith("*") and line[1:2].isdigit():
                fields = line.split()
                if len(fields) == 2:
                    names[fields[0]] = fields[1].replace("\\", "")
    if not units or not clocks:
        raise ValueError("Missing clock tree or pF units")
    return wire, inputs, clocks


def activity(path):
    scope, ids, previous = [], {}, {}
    marker = None
    edges = Counter()
    active = False
    with path.open() as trace:
        for line in trace:
            if line.startswith("$enddefinitions"):
                break
            if line.startswith("$scope"):
                scope.append(line.split()[2])
            elif line.startswith("$upscope"):
                scope.pop()
            elif line.startswith("$var") and len(scope) <= 2:
                width, symbol, name = line.split()[2:5]
                if scope == ["tb_rules"] and name == "measure":
                    marker = symbol
                if scope == ["tb_rules", "dut"]:
                    ids[symbol] = (int(width), name.lstrip("\\"))
        for line in trace:
            if line[0] == "b":
                value, symbol = line[1:].split()
            elif line[0] in "01xz":
                value, symbol = line[0], line[1:-1]
            else:
                continue
            if symbol == marker:
                active = value == "1"
            if symbol not in ids:
                continue
            width, name = ids[symbol]
            value = value.rjust(width, value[0] if value[0] in "xz" else "0")
            if active and symbol in previous:
                old = previous[symbol]
                for i, (a, b) in enumerate(zip(old, value)):
                    if a + b in ("01", "10"):
                        edges[name if width == 1 else f"{name}[{width-i-1}]"] += 1
            previous[symbol] = value
    if edges["clk"] != 4358:
        raise ValueError(f"Unexpected SPI measurement length {edges['clk']}")
    return edges


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("netlist", type=Path)
    parser.add_argument("directory", type=Path)
    parser.add_argument("liberty", type=Path, nargs="+")
    args = parser.parse_args()
    counts = json.loads((args.directory / "counts.json").read_text())
    if counts["netlist_sha256"] != sha256(args.netlist.read_bytes()).hexdigest():
        raise ValueError("Mismatched netlist")
    spef = args.netlist.with_suffix(".nom.spef")
    wire, inputs, clocks = loads(spef, pin_caps(args.liberty))
    result = {
        "netlist_sha256": counts["netlist_sha256"],
        "spef_sha256": sha256(spef.read_bytes()).hexdigest(),
        "liberty_sha256": sorted(sha256(lib.read_bytes()).hexdigest() for lib in args.liberty),
        "volts": 1.2, "bytes": 32, "clock_cycles": 2179,
    }
    for mode in ("fifo", "table"):
        edges = activity(args.directory / f"{mode}.vcd")
        missing = edges.keys() - wire.keys()
        if missing:
            raise ValueError(f"Missing extracted nets {missing}")
        energy = Counter()
        for net, count in edges.items():
            if net in ("clk", "ena", "rst_n") or net.startswith(("ui_in[", "uio_in[")):
                continue
            if inputs[net] != inputs[net]:
                raise ValueError(f"Uncharacterized load on {net}")
            group = "clock" if net in clocks else "signal"
            energy[group] += 0.5 * 1.2**2 * count * (wire[net] + inputs[net])
        # A gated tree can have inactive branches, but no extra clock edges.
        if any(edges[n] not in (0, 4358) for n in clocks):
            raise ValueError("Unexpected clock activity in steady-state SPI window")
        if sum(edges[n] for n in clocks) != counts[mode]["clock"]:
            raise ValueError("Clock activity disagrees with independent cell count")
        result[mode] = {
            "total_clock_nets": len(clocks),
            "active_clock_nets": sum(edges[n] > 0 for n in clocks),
            "cell_transitions": counts[mode]["cell"],
            "clock_load_pj": round(energy["clock"], 3),
            "signal_load_pj": round(energy["signal"], 3),
            "load_pj_per_byte": round(sum(energy.values()) / result["bytes"], 3),
            "average_load_mw": round(sum(energy.values()) * 60e-3 / result["clock_cycles"], 6),
        }
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
