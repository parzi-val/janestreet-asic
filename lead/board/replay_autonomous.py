#!/usr/bin/env python3
"""Replay the assembled RP2350 Autonomous Link transmitter against routed gates."""

import argparse
from hashlib import sha256
from pathlib import Path
import subprocess
import sys
import time
from types import SimpleNamespace
from unittest.mock import patch

from replay_board import BOARD, MODELS, fetch, functional_cell_models
from replay_crc import ASSEMBLER


def pin_trace(program, words, idle):
    """Execute the transmitter's PIO instructions with ready DMA."""
    pc = x = y = osr = 0
    tx = iter(words)
    pin = idle
    runs = []
    for _ in range(10_000):
        instruction = program[pc]
        pc += 1
        if instruction == 0x80A0:  # pull(block)
            osr = next(tx)
        elif instruction == 0x6040:  # out(y, 32)
            y = osr
        elif instruction == 0x6001:  # out(pins, 1), left shift
            pin = osr >> 31
        elif instruction == 0x603F:  # out(x, 31), after out(pins, 1)
            x = osr & 0x7FFFFFFF
        elif instruction & 0xFFE0 == 0x0040:  # jmp(x_dec, ...)
            if x:
                pc = instruction & 31
            x = (x - 1) & 0xFFFFFFFF
        elif instruction & 0xFFE0 == 0x0080:  # jmp(y_dec, ...)
            if y:
                pc = instruction & 31
            y = (y - 1) & 0xFFFFFFFF
        elif instruction == 0x8020:  # push(block), completion marker
            if next(tx, None) is not None or pin != idle:
                raise ValueError("Transmitter ended before returning to idle")
            return runs
        else:
            raise ValueError(f"Unsupported PIO instruction {instruction:#06x}")
        if runs and runs[-1][0] == pin:
            runs[-1] = (pin, runs[-1][1] + 1)
        else:
            runs.append((pin, 1))
    raise ValueError("Transmitter never issued the completion marker")


def replay(args, demo):
    program = demo._transmit
    if program[4] != 0 or program[5] != demo.rp2.PIO.OUT_HIGH:
        raise ValueError("Unexpected transmitter shift or output initialization")
    runs = pin_trace(program[0], demo._test_words(), idle=1)
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    fetch(output / "models")
    cells = functional_cell_models(args.cell_models.resolve(), output, strip_specify=True)
    executable = output / "autonomous.vvp"
    subprocess.run(["iverilog", "-g2012", "-s", "tb_rules", "-DFUNCTIONAL",
                    f"-DRESIDENT_TOP={args.top}", "-o", executable,
                    BOARD.parent / "tb_rules.sv", args.netlist, *cells,
                    *(output / "models" / name for name in MODELS)], check=True)
    trace = output / "autonomous.txt"
    trace.write_text("".join(f"{pin:d} {cycles:d}\n" for pin, cycles in runs))
    report_file = output / "reports.txt"
    (_, config), (_, timeout) = demo.link.setup(clock_hz=60_000_000, pin=0)
    extra = []
    if args.hybrid:
        from generate_hybrid import images
        image = output / "hybrid.txt"
        image.write_text("".join(f"{a:x} {v:x}\n" for a, v in demo.hybrid_config(images(), 60_000_000)))
        extra.append(f"+hybrid_image={image}")
    subprocess.run(["vvp", executable, *extra, "+autonomous_link", "+pad_ps=5000",
                    f"+link_trace={trace}", f"+link_reply={report_file}",
                    f"+link_cycle_ps={10**12 // demo._PIO_HZ}",
                    f"+link_config={config:08x}", f"+link_timeout={timeout:08x}"],
                   timeout=480, check=True)
    dropped, *report_lines = report_file.read_text().splitlines()
    reports = []
    for line in report_lines:
        stamp, word = (int(value, 16) for value in line.split())
        reports.append((stamp, demo.link.decode(word)))
    demo._check(reports, int(dropped, 16), 60_000_000)
    print("Hybrid" if args.hybrid else "Autonomous Link", f"replay PASS, {len(reports)} reports, zero dropped")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("netlist", "cell_models", "assembler", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--hybrid", action="store_true")
    parser.add_argument("--top", default="tt_um_js_protocol_emulator_resident_pin_rules")
    args = parser.parse_args()
    if sha256(args.assembler.read_bytes()).hexdigest() != ASSEMBLER:
        raise ValueError("Use ports/rp2/modules/rp2.py from MicroPython v1.24.1")
    sys.path.insert(0, str(args.assembler.resolve().parent))
    pio = SimpleNamespace(OUT_HIGH=3, SHIFT_LEFT=0, SHIFT_RIGHT=1)
    with patch.dict(sys.modules, {
        "_rp2": SimpleNamespace(PIO=pio),
        "micropython": SimpleNamespace(const=lambda x: x),
        "machine": SimpleNamespace(Pin=None, freq=None, mem32=None),
    }), patch.multiple(time, ticks_ms=None, ticks_diff=None, create=True):
        import autonomous_selftest

        replay(args, autonomous_selftest)
    print("Verified transmitter replay against", sha256(args.netlist.read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
