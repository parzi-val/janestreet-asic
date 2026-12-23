#!/usr/bin/env python3
"""Replay the assembled MicroPython CRC controller against a Resident netlist."""

import argparse
from hashlib import sha256
from pathlib import Path
import subprocess
import sys
import time
from types import SimpleNamespace
from unittest.mock import Mock, patch

from generate_demos import demo_data
from replay_board import BOARD, MODELS, fetch, functional_cell_models

ASSEMBLER = "fe17d577920d9ac166c70b71aeaa77606c1d97304667c009b5483f8b386d21b7"


def pin_trace(program, words):
    """Decode the subset of PIO used here, assuming ready DMA and 8-bit pulls."""
    if words[0] != 2127 or len(words) != 267:
        raise ValueError("Expected a length header and 266 SPI bytes")
    bits = iter((v >> i) & 1 for v in words[1:] for i in range(31, 23, -1))
    pc = clk = mosi = remaining = 0
    cs = 1
    samples, clocks, rows = [], [], []
    for _ in range(10000):
        opcode = program[pc]
        pc += 1
        delay = (opcode >> 8) & 15
        next_clk = (opcode >> 12) & 1
        if next_clk and not clk:
            clocks.append(len(rows))
        clk = next_clk
        sample = 0
        instr = opcode & 0xE0FF
        if instr == 0x6040:  # out(y, 32)
            remaining = words[0]
        elif instr == 0x6001:
            mosi = next(bits)
        elif instr in (0xE000, 0xE001):
            cs = instr & 1
        elif instr == 0x4001:
            samples.append(len(rows))
            sample = 1
        elif instr & 0xFFE0 == 0x0080:  # jmp(y_dec, target)
            if remaining:
                pc = opcode & 31
            remaining -= 1
        elif instr == 0x8020 and cs and not clk:  # push(block)
            break
        elif instr != 0xA042:  # nop
            raise ValueError(f"Unsupported PIO instruction {opcode:#06x}")
        pins = (cs << 3) | (mosi << 2) | clk
        rows.extend([pins | (sample << 4)] + [pins] * delay)
    else:
        raise ValueError("Controller never issued the completion marker")
    if (len(samples) != 2128 or len(clocks) != 2128 or
            any(i - j != 2 for i, j in zip(samples, clocks)) or
            any(i - j != 16 for i, j in zip(clocks[1:], clocks)) or
            any(row & 8 for row in rows[clocks[0]:clocks[-1]+1])):
        raise ValueError("Unexpected clock, sample or chip-select timing")
    return rows


def compile_target(args):
    output = args.output
    output.mkdir(parents=True, exist_ok=True)
    fetch(output / "models")
    cells = functional_cell_models(args.cell_models.resolve(), output, strip_specify=True)
    subprocess.run(["iverilog", "-g2012", "-s", "tb_rules", "-DFUNCTIONAL",
                    f"-DRESIDENT_TOP={args.top}", "-o", output / "crc.vvp",
                    BOARD.parent / "tb_rules.sv", args.netlist, *cells,
                    *(output / "models" / name for name in MODELS)], check=True)


def replay(output, config, program, tx, rx):
    rows = pin_trace(program, tx)
    (output / "pins.hex").write_text("".join(f"{p:02x}\n" for p in rows))
    (output / "config.txt").write_text("".join(f"{a:02x} {v:08x}\n" for a, v in config))
    subprocess.run(["vvp", "crc.vvp", "+controller", "+pad_ps=5000",
                    "+spi_program=config.txt", f"+pio_cycles={len(rows)}",
                    "+pio_trace=pins.hex", "+pio_reply=miso.txt"], cwd=output,
                   timeout=120, check=True)
    payload = bytes.fromhex((output / "miso.txt").read_text())
    if len(payload) != 266 or len(rx) != 267:
        raise ValueError("Incorrect response length")
    for i, value in enumerate(payload):
        rx[i] = value


def run_controller(args):
    # Replace peripheral access only. The PIO assembler, DMA buffers, register
    # image and independent bitwise CRC checker come from the board program.
    if sha256(args.assembler.read_bytes()).hexdigest() != ASSEMBLER:
        raise ValueError("Use ports/rp2/modules/rp2.py from MicroPython v1.24.1")
    sys.path.insert(0, str(args.assembler.resolve().parent))
    pio = SimpleNamespace(OUT_LOW=2, OUT_HIGH=3, SHIFT_LEFT=0, SHIFT_RIGHT=1)
    modules = {
        "_rp2": SimpleNamespace(PIO=pio),
        "micropython": SimpleNamespace(const=lambda x: x),
        "machine": SimpleNamespace(Pin=Mock(side_effect=lambda n, *a, **kw: n),
                                   freq=lambda: 120000000, mem32={0x50300008: 0}),
        "resident_data": SimpleNamespace(**demo_data()),
    }
    with patch.dict(sys.modules, modules), patch.multiple(
            time, ticks_us=Mock(), ticks_ms=lambda: 0, ticks_diff=lambda x, y: x-y,
            sleep_us=Mock(), create=True):
        import resident_selftest as demo
        from resident_host import _host_link

        program = demo._mode0[0]
        if len(program) + len(_host_link[0]) > 32 or demo._mode0[4] != 0x10830000:
            raise ValueError("Unexpected PIO size or shift configuration")
        host = Mock(usable=True, watcher=None)
        host.read.return_value = 0x3135
        host.exchange.return_value = (0, 4256)
        rx, tx, sm = Mock(), Mock(), Mock()
        rx.active.return_value = False
        sm.tx_fifo.return_value = 4

        def activate(on):
            if not on:
                return
            # Write-one-to-clear debug register. No DMA stalls in this model.
            demo.mem32[demo._FDEBUG] = 0
            replay(args.output, host.load.call_args.args[0], program,
                   tx.config.call_args.kwargs["read"], rx.config.call_args.kwargs["write"])

        sm.active.side_effect = activate
        demo.rp2.StateMachine = Mock(return_value=sm)
        demo.rp2.DMA = Mock(side_effect=[rx, tx])
        demo.crc_selftest(host)
        demo.rp2.StateMachine.assert_called_once_with(
            6, demo._mode0, freq=120000000, out_base=27, in_base=26, set_base=28, sideset_base=25)
        for dma, request in ((rx, 14), (tx, 10)):
            if dma.pack_ctrl.call_args.kwargs["treq_sel"] != request:
                raise ValueError("Incorrect DMA request")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("netlist", "cell_models", "assembler", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--top", default="tt_um_js_protocol_emulator_resident_pin_rules")
    args = parser.parse_args()
    compile_target(args)
    run_controller(args)
    print("Verified controller replay against", sha256(args.netlist.read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
