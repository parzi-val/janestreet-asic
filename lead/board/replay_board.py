#!/usr/bin/env python3
"""Exercise the packed RP2350 service batch against the routed mode-0 target."""

import argparse
from pathlib import Path
import subprocess
import sys

from generate_demos import demo_data

BOARD = Path(__file__).resolve().parent
ROOT = BOARD.parents[1]
sys.path.insert(0, str(ROOT / "evaluation"))
from fetch_sram_models import MODELS, fetch
from run import functional_cell_models


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("netlist", type=Path)
    parser.add_argument("cell_models", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--exchange", action="store_true", help="require the combined exchange at both rates")
    parser.add_argument("--top", default="tt_um_js_protocol_emulator_resident_pin_rules")
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    model_dir = output / "models"
    fetch(model_dir)
    cells = functional_cell_models(args.cell_models.resolve(), output, strip_specify=True)
    trace = output / "spi.hex"
    subprocess.run([sys.executable, str(BOARD / "generate_demos.py"), str(output / "resident_data.py"),
                    "--spi-trace", str(trace)] + (["--exchange"] if args.exchange else []), check=True)
    program = output / "spi-program.txt"
    program.write_text("".join(f"{address:02x} {data:08x}\n"
                               for address, data in demo_data()["SPI_CONFIG"]))
    executable = output / "routed-board.vvp"
    subprocess.run(["iverilog", "-g2012", "-s", "tb_rules", "-DFUNCTIONAL",
                    f"-DRESIDENT_TOP={args.top}",
                    "-o", str(executable), str(BOARD.parent / "tb_rules.sv"),
                    str(args.netlist.resolve()), *map(str, cells),
                    *(str(model_dir / name) for name in MODELS)], check=True)
    for name, half_ps in (("board-5mhz", 100000), ("board-7_5mhz", 66664)):
        result = subprocess.run(["vvp", str(executable), "+spi_mode=0", f"+spi_program={program}",
                                 "+spi_continuous", "+short_host", f"+spi_half_ps={half_ps}",
                                 "+pad_ps=5000", f"+board_host={trace}"] + (["+exchange"] if args.exchange else []), timeout=90,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        (output / f"{name}.log").write_text(result.stdout)
        print(name, result.stdout.splitlines()[0], flush=True)
        if half_ps == 100000 or args.exchange:
            result.check_returncode()
            if "SPI STREAM PASS" not in result.stdout:
                raise RuntimeError(f"{name} did not finish the 32-byte stream")
        elif result.returncode not in (0, 1) or (
                "SPI STREAM PASS" not in result.stdout and "MISO=" not in result.stdout):
            raise RuntimeError("7.5 MHz replay did not report data or a pin mismatch")


if __name__ == "__main__":
    main()
