#!/usr/bin/env python3
"""Test independent PIO lanes with the existing concurrent 1-Wire and SPI peer."""

from pathlib import Path
import sys


ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "evaluation"))
from run import WRAPPER, assemble, run


EXPERIMENT = Path("experiments/pio")
BUILD = Path("build/pio-onewire")
ADAPTER = Path(__file__).resolve().with_name("host_adapter.svh").relative_to(ROOT)


def main():
    sources = sorted(path.relative_to(ROOT) for path in (ROOT / EXPERIMENT / "rtl").glob("*.v"))
    for clock in (60_000_000, 30_000_000):
        folder = BUILD / str(clock)
        (ROOT / folder).mkdir(parents=True, exist_ok=True)
        program = folder / "presence.hex"
        spi = folder / "spi.hex"
        for name, image in (("onewire_presence", program), ("spi_mode0_once", spi)):
            assemble("pio", EXPERIMENT / "examples" / f"{name}.asm", image, clock,
                     ROOT / folder / f"{name}-assemble.log")
        sim = folder / "concurrent.vvp"
        run(["evaluation/hdl", "iverilog", "-g2012", "-s", "tb_reactive", f"-Ptb_reactive.CLOCK_HZ={clock}",
             f'-DDEMO_HOST_ADAPTER="{ADAPTER}"', "-o", str(sim), "experiments/reactive/tests/tb_reactive.sv",
             str(WRAPPER), *map(str, sources)], ROOT / folder / "compile.log")
        result = run(["evaluation/hdl", "vvp", str(sim), "+scenario=concurrent", f"+program={program}",
                      f"+spi={spi}"], ROOT / folder / "concurrent.log")
        for line in result.splitlines():
            if line.startswith(("METRIC ", "PASS ")):
                print(line)


if __name__ == "__main__":
    main()
