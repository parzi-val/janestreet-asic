#!/usr/bin/env python3
"""Compare identical 32-byte SPI traffic on one FIFO and table capable netlist."""

import argparse
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent / "board"))
from generate_demos import demo_data
from resident_frames import encode, write
from lookahead_program import host_writes


# The experiment and the common evaluation helpers both use run.py.
spec = importlib.util.spec_from_file_location("resident_run", Path(__file__).with_name("run.py"))
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("netlist", type=Path)
    parser.add_argument("cells", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--top", default="tt_um_js_protocol_emulator_resident_pin_rules")
    parser.add_argument("--keep-vcd", action="store_true")
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    bench.HDL = []
    bench.BUILD = output
    bench.fetch(output / "models")
    cells = bench.functional_cell_models(args.cells.resolve(), output, strip_specify=True)
    sim = bench.compile_bench("spi", ["-DFUNCTIONAL", f"-DRESIDENT_TOP={args.top}",
                                     args.netlist.resolve(), *cells,
                                     *(output / "models" / name for name in bench.MODELS)])

    data = demo_data()
    tx, rx = data["SPI_TX"], data["SPI_RX"]
    if len(tx) != 32 or len(set(rx)) != 32:
        raise ValueError("Expected 32 distinct input keys")
    # First reply is the seed. Each subsequent reply uses the previous command.
    table = bytearray(256)
    for key, value in zip(rx, tx[1:]):
        table[key] = value
    results = {"netlist_sha256": sha256(args.netlist.read_bytes()).hexdigest()}
    for name, writes in (("fifo", data["SPI_CONFIG"]), ("table", host_writes(0, table, tx[0]))):
        program = output / f"{name}.txt"
        program.write_text("".join(f"{a:02x} {v:08x}\n" for a, v in writes))
        options = ["+table_stream"]
        if name == "fifo":
            trace = output / "exchange.hex"
            subprocess.run([sys.executable, str(bench.ROOT / bench.EXPERIMENT / "board/generate_demos.py"),
                            str(output / "resident_data.py"), "--spi-trace", str(trace),
                            "--exchange"], check=True)
            options = ["+short_host", "+exchange", f"+board_host={trace}"]
        vcd = output / f"{name}.vcd"
        log = bench.simulate(sim, name, "+spi_continuous", "+spi_mode=0", "+spi_half_ps=66664",
                             "+pad_ps=5000", "+measure_spi", f"+spi_program={program}",
                             f"+vcd={vcd}", *options)
        if ("SPI STREAM PASS mode=0 half_ps=66664 pad_ps=5000 bytes=32" not in log or
                (name == "fifo" and "beats=132" not in log)):
            raise RuntimeError(f"Missing stream result for {name}")
        results[name] = bench.switching(vcd, split_clock=True)
        setup = [write(a, value) for a, value in writes]
        if name == "fifo":
            setup.extend(write(6, byte, 8) for byte in tx[:4])
        results[name]["setup_beats"] = len(encode(setup)[0])
        results[name]["service_beats"] = len(trace.read_text().splitlines()) if name == "fifo" else 0
        if not args.keep_vcd:
            vcd.unlink()
    print(json.dumps(results, indent=2))
    (output / "counts.json").write_text(json.dumps(results, indent=2) + "\n")


if __name__ == "__main__":
    main()
