#!/usr/bin/env python3
"""Verify the shifter pin interface against a routed, unpowered netlist."""

import argparse
from pathlib import Path
import sys

from run import ROOT, functional_cell_models, simulate


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("netlist", type=Path)
    parser.add_argument("--pdk-root", type=Path, default=ROOT / "build/physical-pdk")
    parser.add_argument("--output", type=Path, default=ROOT / "build/evaluation/shifter/routed")
    args = parser.parse_args()
    if not args.netlist.name.endswith(".nl.v"):
        parser.error("choose the final unpowered '*.nl.v' netlist")
    top = args.netlist.name.removesuffix(".nl.v")
    pdk = args.pdk_root.resolve().relative_to(ROOT)
    build = args.output.resolve().relative_to(ROOT)
    netlist = args.netlist.resolve().relative_to(ROOT)
    model_dir = pdk / "ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog"
    models = functional_cell_models(model_dir, build)
    return bool(simulate("shifter", [60_000_000, 30_000_000], ["evaluation/hdl"],
                         build, [netlist, *models], "routed", top=top))


if __name__ == "__main__":
    sys.exit(main())
