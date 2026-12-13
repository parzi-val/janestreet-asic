#!/usr/bin/env python3
"""Test the reactive USB firmware with the edge-aligned receive port."""

import argparse
from pathlib import Path
import sys


ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent.relative_to(ROOT)
sys.path.insert(0, str(ROOT / "evaluation"))
from fetch_sram_models import MODELS, fetch
from run import WRAPPER, run


PEER = Path("experiments/usb-ls-in-nak")
BUILD = Path("build/edge-recovery-usb")
SAMPLER = Path("experiments/edge-recovery/edge_sampler.v")
HDL = ["evaluation/hdl"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sram", action="store_true", help="use the IHP SRAM model")
    parser.add_argument("--ppm", type=int, action="append", help="select peer clock offsets")
    parser.add_argument("--eop-ps", type=int, action="append", help="select accepted delimiter durations")
    parser.add_argument("--address", type=int, choices=(0, 1), default=0, help="USB address the firmware answers")
    args = parser.parse_args()
    if args.eop_ps and any(eop <= 0 for eop in args.eop_ps):
        parser.error("--eop-ps must be positive")
    store = "sram" if args.sram else "portable"
    folder = BUILD / f"{store}-address-{args.address}"
    (ROOT / folder).mkdir(parents=True, exist_ok=True)

    fifo_sim = folder / "fifo.vvp"
    run([*HDL, "iverilog", "-g2012", "-s", "tb_edge_rx_port", "-o", str(fifo_sim),
         str(HERE / "tb_edge_rx_port.sv"), str(HERE / "edge_rx_port.v"), str(SAMPLER)], ROOT / folder / "fifo-compile.log")
    fifo = run([*HDL, "vvp", str(fifo_sim)], ROOT / folder / "fifo.log")
    for line in fifo.splitlines():
        if line.startswith("PASS "):
            print(line, flush=True)

    receive = folder / "receive.hex"
    nak = folder / "nak.hex"
    run([sys.executable, "reactive/tools/assemble.py", str(HERE / "receive.asm"),
         "-D", f"TOKEN_ADDR_ENDP={args.address}", "-o", str(receive)],
        ROOT / folder / "receive-assemble.log")
    run([sys.executable, "experiments/shifter/tools/assemble.py", str(PEER / "nak.asm"), "-o", str(nak)],
        ROOT / folder / "nak-assemble.log")
    wrapper = folder / "top.v"
    (ROOT / wrapper).write_text((ROOT / WRAPPER).read_text().replace("candidate_core core", "reactive_candidate core", 1))
    sources = [wrapper, SAMPLER, HERE / "edge_rx_port.v", "experiments/shifter/rtl/candidate_core.v",
               "reactive/rtl/reactive_candidate.v", "reactive/rtl/reactive_engine.v"]
    if args.sram:
        models = Path("build/sram-models")
        fetch(ROOT / models)
        sources.extend(["-DREACTIVE_IHP_SRAM", "-DFUNCTIONAL", *(models / model for model in MODELS)])
    sim = folder / "usb.vvp"
    run([*HDL, "iverilog", "-g2012", "-DREACTIVE_EDGE_RX", "-s", "tb_usb_reply", "-o", str(sim),
         str(PEER / "tb_usb_reply.sv"), *map(str, sources)], ROOT / folder / "compile.log")
    for eop in args.eop_ps or (None, 680_000):
        for ppm in args.ppm or (-15_000, -500, 0, 500, 15_000):
            opts = [f"+valid_eop_ps={eop}"] if eop is not None else []
            if args.address == 1:
                opts.append("+reply_address_1")
            result = run([*HDL, "vvp", str(sim), "+edge_rx", f"+receive={receive}", f"+nak={nak}",
                          f"+ppm={ppm}", *opts], ROOT / folder / f"usb-{ppm}-{eop}.log")
            if f"PASS low-speed IN/NAK at {ppm} ppm. 128 packets, 16 replies, 80 malformed packets rejected" not in result:
                raise RuntimeError(f"Incomplete USB replay for {store}, rate {ppm}, EOP {eop}")
            for line in result.splitlines():
                if line.startswith(("PASS ", "Turnaround range")):
                    print(f"{folder.name} EOP {eop or 'nominal'}: {line}", flush=True)


if __name__ == "__main__":
    main()
