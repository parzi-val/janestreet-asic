"""Replay firmware against the hybrid netlist prepared by lead/run.py."""
import os
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parents[2]
os.chdir(root)
replay = Path("build/resident-pin-rules/hybrid/lookahead/fifo-exchange/short-host/replay")
top = "tt_um_js_protocol_emulator_resident_pin_rules"
models = sorted((replay / "models").glob("*.v"))
if len(models) != 2:
    raise SystemExit("Expected two verified SRAM models in the hybrid replay directory")
filelist = replay / "reactive.f"
files = [replay / "netlist.v", replay / "functional_cells.v",
         replay / "cells/sg13cmos5l_udp.v", *models]
filelist.write_text("+define+FUNCTIONAL\n" + "".join(f"{path}\n" for path in files))
os.environ["HYBRID_FILELIST"] = str(filelist)
os.environ["HYBRID_TOP"] = top
subprocess.run([sys.executable, "experiments/reactive/tests/verify.py",
                "--no-baseline", "--output", str(replay / "firmware")], check=True)
