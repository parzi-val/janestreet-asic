"""Run host-assisted and sparse fixtures on a downloaded combined submission."""
import argparse
from pathlib import Path
import subprocess
import sys

from compare_spi import bench


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("netlist", type=Path)
    parser.add_argument("cells", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--case", choices=("rc5", "dual", "sparse"), required=True)
    args = parser.parse_args()
    dest = args.output.resolve() / args.case
    dest.mkdir(parents=True, exist_ok=True)
    bench.HDL = []
    bench.BUILD = dest
    bench.fetch(dest / "models")
    sources = [args.netlist.resolve(), *bench.functional_cell_models(
        args.cells.resolve(), dest, strip_specify=True),
        *(dest / "models" / model for model in bench.MODELS)]
    top = args.netlist.stem
    if args.case == "sparse":
        sim = bench.compile_bench("routed", ["-DFUNCTIONAL", f"-DRESIDENT_TOP={top}", *sources])
        bench.lookahead_sweep(sim, "routed")
        return
    tb, folder, flag, generator, decoder = {
        "rc5": ("tb_rc5", "holdout", "RC5", "rc5_program", "rc5_program"),
        "dual": ("tb_reactive", "tests", "DUAL_RATE", "dual_rate", "check_dual_rate"),
    }[args.case]
    for hz in ("60000000", "30000000"):
        program = dest / f"{hz}.txt"
        trace = dest / f"{hz}.log"
        sim = dest / f"{hz}.vvp"
        with program.open("w") as output:
            subprocess.run([sys.executable, f"lead/{generator}.py", hz], stdout=output, check=True)
        subprocess.run(["iverilog", "-g2012", "-DFUNCTIONAL", f"-DREACTIVE_TOP={top}",
                        f"-DRESIDENT_{flag}", f"-P{tb}.CLOCK_HZ={hz}", "-s", tb, "-o", sim,
                        f"experiments/reactive/{folder}/{tb}.sv", *sources], check=True)
        with trace.open("w") as output:
            subprocess.run(["vvp", sim, f"+program={program}"], stdout=output, check=True)
        subprocess.run([sys.executable, f"lead/{decoder}.py", trace, hz], check=True)


if __name__ == "__main__":
    main()
