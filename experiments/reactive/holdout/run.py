#!/usr/bin/env python3
"""Load and test a firmware-only RC-5 receiver on the combined RTL."""

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[3]
HERE = Path(__file__).resolve().parent
SRAM = Path(os.environ.get("REACTIVE_SRAM_MODELS",
                          ROOT / "build/physical-pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_sram/verilog"))
SRAM_MODELS = ("RM_IHPSG13_1P_256x16_c2_bm_bist.v",
               "RM_IHPSG13_1P_core_behavioral_bm_bist.v")


def run(args):
    return subprocess.run(args, cwd=ROOT, check=True, text=True, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, timeout=300).stdout


def test(clock, folder, wrapper, compiler_args):
    image = folder / "rc5.hex"
    compiled = folder / "rc5.vvp"
    run([sys.executable, "experiments/reactive/tools/assemble.py", HERE / "rc5_rx.asm",
         "--clock-hz", str(clock), "-o", image])
    files = [wrapper, "experiments/shifter/rtl/candidate_core.v",
             "experiments/reactive/rtl/reactive_engine.v", "experiments/reactive/rtl/reactive_candidate.v", *compiler_args]
    if os.getenv("HYBRID_FILELIST"):
        files = ["-DHYBRID_BENCH", "-f", os.environ["HYBRID_FILELIST"]]
    run(["evaluation/hdl", "iverilog", "-g2012", "-s", "tb_rc5",
         f"-Ptb_rc5.CLOCK_HZ={clock}", "-o", compiled, *files, HERE / "tb_rc5.sv"])
    output = run(["evaluation/hdl", "vvp", compiled, f"+program={image}"])
    if not any(line.startswith(f"PASS RC-5 core={clock} Hz") for line in output.splitlines()):
        raise RuntimeError(output)
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sram", action="store_true", help="use the IHP SRAM functional model")
    args = parser.parse_args()
    compiler_args = []
    if args.sram:
        models = [SRAM / name for name in SRAM_MODELS]
        for model in models:
            if not model.is_file():
                parser.error(f"Missing IHP SRAM model {model}")
        compiler_args = ["-DREACTIVE_IHP_SRAM", "-DFUNCTIONAL", *models]

    with TemporaryDirectory(prefix=".rc5-", dir=HERE) as temp:
        folder = Path(temp)
        source = (ROOT / "shared/tt_um_js_protocol_emulator.v").read_text()
        wrapper = folder / "top.v"
        wrapper.write_text(source.replace("candidate_core core", "reactive_candidate core", 1))
        with ThreadPoolExecutor() as executor:
            tests = []
            for clock in (60_000_000, 30_000_000):
                run_dir = folder / str(clock)
                run_dir.mkdir()
                tests.append(executor.submit(test, clock, run_dir, wrapper, compiler_args))
            for result in as_completed(tests):
                print(result.result(), end="", flush=True)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        print(error.stdout, file=sys.stderr, end="")
        sys.exit(error.returncode)
