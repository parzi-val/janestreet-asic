#!/usr/bin/env python3
"""Compare fixed and edge-aligned sampling, optionally on mapped IHP cells."""

import argparse
import json
from pathlib import Path
import sys


ROOT = Path(__file__).resolve().parents[2]
EXPERIMENT = Path(__file__).resolve().parent.relative_to(ROOT)
BUILD = Path("build/edge-recovery")
sys.path.insert(0, str(ROOT / "evaluation"))
from fetch_pdk import CORNERS, LIBRARIES, fetch
from run import PDK, functional_cell_models, run


HDL = ["evaluation/hdl"]
RTL = EXPERIMENT / "edge_sampler.v"


def simulate(label, sources):
    sim = BUILD / f"{label}.vvp"
    run([*HDL, "iverilog", "-g2012", "-s", "tb_edge_sampler", "-o", str(sim),
         str(EXPERIMENT / "tb_edge_sampler.sv"), *map(str, sources)], ROOT / BUILD / f"{label}-compile.log")
    output = run([*HDL, "vvp", str(sim)], ROOT / BUILD / f"{label}.log")
    for line in output.splitlines():
        if line.startswith("PASS "):
            print(label, line, flush=True)


def map_cells():
    fetch(ROOT / PDK)
    library = PDK / LIBRARIES[0]
    stats = BUILD / "mapped.json"
    netlist = BUILD / "edge_sampler.v"
    script = (f"read_liberty -lib {library}; read_verilog {RTL}; "
              f"synth -top edge_sampler -flatten -noabc; dfflibmap -liberty {library}; "
              f"abc -liberty {library} -constr evaluation/abc.constr -D 16667; clean; check -assert; "
              f"tee -o {stats} stat -json -liberty {library}; write_verilog -noattr -noexpr {netlist}")
    run([*HDL, "yosys", "-Q", "-p", script], ROOT / BUILD / "map.log")
    design = json.loads((ROOT / stats).read_text())["design"]
    print(f"Mapped {design['num_cells']} cells, {design['area']:.1f} µm²", flush=True)
    for corner, name in zip(CORNERS, LIBRARIES):
        output = run([*HDL, "env", f"EVAL_LIBERTY={PDK / name}", f"EVAL_NETLIST={netlist}",
                      "sta", "-exit", str(EXPERIMENT / "estimate.tcl")], ROOT / BUILD / f"sta-{corner}.log")
        slack = [line for line in output.splitlines() if line.startswith("worst slack ")]
        if not slack or any(line.startswith("Error") for line in output.splitlines()):
            raise RuntimeError(f"No timing result for {corner}")
        print(f"{corner} estimated {slack[0]} ns at 60 MHz", flush=True)
    return netlist


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mapped", action="store_true", help="also map to IHP cells and run a gate replay")
    args = parser.parse_args()
    (ROOT / BUILD).mkdir(parents=True, exist_ok=True)
    simulate("rtl", [RTL])
    if args.mapped:
        netlist = map_cells()
        simulate("mapped", ["-DFUNCTIONAL", netlist, *functional_cell_models(PDK, BUILD)])


if __name__ == "__main__":
    main()
