#!/usr/bin/env python3
"""Run the resident target's full-duplex streaming peer against candidate firmware."""

import argparse
from pathlib import Path

from fetch_sram_models import MODELS, fetch
from run import EXPERIMENTS, ROOT, WRAPPER, assemble, run


BUILD = Path("build/spi-target-ports")
TICK_PS = 16_666
PAD_PS = 5_000
FRAME_BYTES = 32


def assemble_target(candidate, mode, folder, half_clocks):
    cpol, cpha = divmod(mode, 2)
    examples = EXPERIMENTS / candidate / "examples"
    source = folder / f"mode-{mode}.asm"
    image = folder / f"mode-{mode}.hex"
    template = (ROOT / examples / "spi_target.asm.in").read_text()
    if candidate == "pio":
        levels = ("low", "high")
        text = template.format(cpha=cpha, frame_bytes=FRAME_BYTES,
                               leading=levels[cpol ^ 1], trailing=levels[cpol])
    elif candidate == "pru":
        branch = ("bc", "bnc")
        text = template.format(frame_bytes=FRAME_BYTES, first_edge=f"leading{cpha}",
                               preload_shift="nop" if cpha else "shl r0",
                               preload_pin="nop" if cpha else "putc 1",
                               leading=branch[cpol ^ 1], trailing=branch[cpol])
    else:
        # SCK feedback observes the leading edge. Sample inside the active
        # half-cell for CPHA 0 and just after the trailing edge for CPHA 1.
        text = template.format(frame_bytes=FRAME_BYTES, polarity="invert" if cpol else "",
                               first=4 if cpha else half_clocks - 1,
                               second=half_clocks + 2 if cpha else 3)
    source.write_text(text)
    assemble(candidate, source, image, 60_000_000, folder / f"mode-{mode}-assemble.log")
    program = folder / f"mode-{mode}.txt"
    program.write_text("02 00000000\n" + "".join(f"03 {word}\n" for word in image.read_text().splitlines()))
    return program


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("candidate", choices=("pio", "pru", "shifter", "reactive-portable", "reactive-sram"))
    parser.add_argument("--half-clocks", type=int, default=15)
    args = parser.parse_args()
    reactive = args.candidate.startswith("reactive-")
    candidate = "shifter" if reactive else args.candidate
    if args.half_clocks < (12 if candidate == "shifter" else 1):
        parser.error("--half-clocks is too short for the chosen target program")
    folder = ROOT / BUILD / args.candidate
    folder.mkdir(parents=True, exist_ok=True)
    sim = folder / "spi-target.vvp"
    sources = [WRAPPER, *sorted((ROOT / EXPERIMENTS / candidate / "rtl").glob("*.v"))]
    if reactive:
        wrapper = folder / "top.v"
        wrapper.write_text((ROOT / WRAPPER).read_text().replace("candidate_core core", "reactive_candidate core", 1))
        sources[0] = wrapper
        sources.extend(sorted((ROOT / "reactive/rtl").glob("*.v")))
        if args.candidate == "reactive-sram":
            models = ROOT / "build/sram-models"
            fetch(models)
            sources.extend(("-DREACTIVE_IHP_SRAM", "-DFUNCTIONAL", *(models / model for model in MODELS)))
    select_clocks = {"pio": 6, "pru": 8, "shifter": args.half_clocks}[candidate]
    run(["evaluation/hdl", "iverilog", "-g2012", "-s", "tb_rules", "-Ptb_rules.FIRMWARE_TARGET=1",
         f"-Ptb_rules.SPI_SELECT_CLOCKS={select_clocks}",
         "-o", str(sim), "experiments/resident-pin-rules/tb_rules.sv", *map(str, sources)],
        folder / "compile.log")
    for mode in range(4):
        program = assemble_target(candidate, mode, folder, args.half_clocks)
        result = run(["evaluation/hdl", "vvp", str(sim), f"+spi_mode={mode}", f"+spi_program={program}",
                      f"+spi_half_ps={args.half_clocks*TICK_PS}", f"+pad_ps={PAD_PS}", "+spi_phase_sweep"],
                     folder / f"mode-{mode}.log")
        for line in result.splitlines():
            if line.startswith("SPI "):
                print(line, flush=True)


if __name__ == "__main__":
    main()
