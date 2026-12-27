#!/usr/bin/env python3
"""Run matching pin-level benchmarks and synthesis on the three candidates."""

import argparse
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys

from fetch_pdk import CORNERS, LIBRARIES, MODELS, REVISION, fetch

ROOT = Path(__file__).resolve().parents[1]
EXPERIMENTS = Path("experiments")
CANDIDATES = ("pio", "shifter", "pru")
TOP = "tt_um_js_protocol_emulator"
WRAPPER = Path("shared") / f"{TOP}.v"
BENCH = Path("evaluation/tb_protocols.sv")
PDK = Path("build/pdk") / REVISION
TRIALS = (
    ("uart_tx", "uart_tx", ()),
    ("uart_rx", "uart_rx", ()),
    *((f"spi_mode{i}", "spi", (f"+mode={i}",)) for i in range(4)),
    ("i2c_read", "i2c_read", ()),
    ("i2c_read", "i2c_nack", ()),
)


def run(command, log, *, timeout=120):
    result = subprocess.run(command, cwd=ROOT, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True, timeout=timeout)
    log.write_text(result.stdout)
    if result.returncode:
        raise RuntimeError(f"{shlex.join(command)}\n{result.stdout.rstrip()}\nLog: {log}")
    return result.stdout


def simulate(candidate, clocks, hdl, build, sources, label, top=TOP, setup_options=()):
    failures = 0
    for clock in clocks:
        clock_dir = build / str(clock)
        (ROOT / clock_dir).mkdir(parents=True, exist_ok=True)
        sim = clock_dir / "protocols.vvp"
        run([*hdl, "iverilog", "-g2012", "-s", "tb_protocols",
             f"-DPROTOCOL_TOP={top}",
             f"-Ptb_protocols.CLOCK_HZ={clock}", "-o", str(sim),
             *map(str, [BENCH, *sources])], ROOT / clock_dir / "compile.log")
        trials = [(ROOT / EXPERIMENTS / candidate / "examples" / f"{fixture}.asm", trial, options)
                  for fixture, trial, options in TRIALS]
        if candidate in ("pio", "pru"):
            options = ()
            if candidate == "pio":
                block = clock_dir / "pio_block.hex"
                assemble(candidate, ROOT / "evaluation/programs/pio_block.asm", block, clock,
                         ROOT / clock_dir / "pio_block.assemble.log")
                options = (f"+block={block}",)
            trials.append((ROOT / "evaluation/programs" / f"{candidate}_pulse.asm", "pulse", options))
        if candidate == "shifter":
            trials.append((ROOT / "evaluation/programs/shifter_framed.asm", "framed", ()))
            target = ROOT / EXPERIMENTS / "shifter/examples/i2c_target_read.asm"
            trials.extend((target, trial, ()) for trial in
                          ("i2c_target_read", "i2c_target_nack", "i2c_target_write"))
            trials.append((ROOT / EXPERIMENTS / "shifter/examples/onewire_presence.asm", "onewire_presence", ()))
            if clock == 60_000_000:
                trials.append((ROOT / EXPERIMENTS / "shifter/examples/usb_nak_tx.asm", "usb_nak_tx", ()))
            if "+resident_controller" in setup_options:
                trials.append((ROOT / EXPERIMENTS / "shifter/examples/uart_tx.asm", "controller_switch", ()))
        for assembly, trial, options in trials:
            fixture = assembly.stem
            image = clock_dir / f"{fixture}.hex"
            name = fixture if trial == "spi" else trial
            try:
                assemble(candidate, assembly, image, clock, ROOT / clock_dir / f"{name}.assemble.log")
                text = run([*hdl, "vvp", str(sim), f"+trial={trial}", f"+program={image}",
                            *setup_options, *options], ROOT / clock_dir / f"{name}.log")
                for line in text.splitlines():
                    if line.startswith(("PASS ", "METRIC ")):
                        print(f"{candidate:7} {label} {name:10} {line}", flush=True)
                if "PASS " not in text:
                    raise RuntimeError("No PASS marker")
            except (RuntimeError, subprocess.TimeoutExpired) as exc:
                failures += 1
                print(f"{candidate:7} {label} {name:10} FAIL at {clock} Hz\n{exc}", flush=True)
    return failures


def assemble(candidate, assembly, image, clock, log):
    run([sys.executable, str(ROOT / EXPERIMENTS / candidate / "tools/assemble.py"),
         str(assembly), "-o", str(ROOT / image), "--clock-hz", str(clock)], log)


def functional_cell_models(model_dir=PDK, output_dir=PDK, *, strip_specify=False):
    # Icarus does not drive the timing-check outputs of $setuphold/$recrem.
    # Bind them to the original pins for zero-delay simulation, preserving the
    # foundry's gates and sequential tables. Do not use this copy for SDF.
    source = (ROOT / model_dir / MODELS[0]).read_text()
    declaration = r"(?m)^(\s*wire (delayed_\w+(?:, delayed_\w+)*);)"

    def alias_pins(match):
        delayed = match[2].split(", ")
        aliases = "".join(f"\n    assign {pin} = {pin.removeprefix('delayed_')};" for pin in delayed)
        return match[1] + aliases

    functional, count = re.subn(declaration, alias_pins, source)
    if not count:
        raise RuntimeError("No IHP timing-check outputs found for functional simulation")
    if strip_specify:
        functional = re.sub(r"(?ms)^\s*specify\b.*?^\s*endspecify\b", "", functional)
    path = output_dir / "functional_cells.v"
    (ROOT / output_dir).mkdir(parents=True, exist_ok=True)
    (ROOT / path).write_text(functional)
    return [path, model_dir / MODELS[1]]


def mapped(candidate, hdl, build, sources, simulation_clocks):
    liberty = PDK / LIBRARIES[0]
    stat_path = build / "mapped.json"
    netlist = build / "mapped.v"
    verilog = " ".join(map(str, sources))
    script = (f"read_liberty -lib {liberty}; read_verilog -sv {verilog}; "
              f"synth -top {TOP} -flatten -noabc; dfflibmap -liberty {liberty}; "
              f"abc -liberty {liberty} -constr evaluation/abc.constr -D 16667; clean; check -assert; "
              f"tee -o {stat_path} stat -json -liberty {liberty}; "
              f"write_verilog -noattr -noexpr {netlist}")
    run([*hdl, "yosys", "-Q", "-p", script], ROOT / build / "mapped.log")
    stats = json.loads((ROOT / stat_path).read_text())["design"]
    print(f"{candidate:7} CMOS5L cells={stats['num_cells']} cell_area={stats['area']:.1f} um^2", flush=True)
    for corner, library in zip(CORNERS, LIBRARIES):
        log = ROOT / build / f"sta-{corner}.log"
        text = run([*hdl, "env", f"EVAL_LIBERTY={PDK / library}", f"EVAL_NETLIST={netlist}",
                    "sta", "-exit", "evaluation/estimate.tcl"], log)
        slack = re.search(r"worst slack\s+(-?[0-9]+\.[0-9]+)\s*$", text, re.MULTILINE)
        if not slack or re.search(r"^Error", text, re.MULTILINE):
            raise RuntimeError(f"No valid timing estimate for {corner}, see {log}")
        print(f"{candidate:7} {corner} estimated setup slack @ 60 MHz = {slack[1]} ns", flush=True)
    if simulation_clocks:
        return simulate(candidate, simulation_clocks, hdl, build / "gate",
                        [netlist, *functional_cell_models()], "gate")
    return 0


def evaluate(candidate, clocks, hdl, do_sim, do_synth, do_map):
    build = Path("build/evaluation") / candidate
    (ROOT / build).mkdir(parents=True, exist_ok=True)
    sources = sorted(path.relative_to(ROOT) for path in (ROOT / EXPERIMENTS / candidate / "rtl").glob("*.v"))
    if not sources:
        raise RuntimeError(f"No Verilog sources for {candidate}")
    sources = [WRAPPER, *sources]
    failures = 0
    if do_sim:
        failures += simulate(candidate, clocks, hdl, build / "rtl", sources, "rtl ")
    if do_synth:
        stat_path = build / "stat.json"
        verilog = " ".join(map(str, sources))
        script = (f"read_verilog -sv {verilog}; synth -top {TOP} -flatten; "
                  f"check -assert; tee -o {stat_path} stat -json")
        run([*hdl, "yosys", "-Q", "-p", script], ROOT / build / "yosys.log")
        stats = json.loads((ROOT / stat_path).read_text())["design"]
        flops = sum(count for name, count in stats["num_cells_by_type"].items() if "DFF" in name)
        print(f"{candidate:7} Yosys generic cells={stats['num_cells']} flip_flops={flops}", flush=True)
    if do_map:
        failures += mapped(candidate, hdl, build, sources, clocks if do_sim else [])
    return failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("candidates", nargs="*", metavar="CANDIDATE", default=list(CANDIDATES))
    parser.add_argument("--clock-hz", type=int, action="append", dest="clocks")
    parser.add_argument("--mapped", action="store_true",
                        help="also map to pinned IHP cells, estimate setup slack and run gate simulations")
    parser.add_argument("--hdl", default=os.environ.get("HDL_RUNNER", "evaluation/hdl"),
                        help="tool command prefix, or an empty string for locally installed tools")
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument("--sim-only", action="store_true")
    selection.add_argument("--synth-only", action="store_true")
    args = parser.parse_args()
    invalid = set(args.candidates) - set(CANDIDATES)
    if invalid:
        parser.error(f"unknown candidates: {', '.join(sorted(invalid))}")
    if args.clocks and any(clock <= 0 for clock in args.clocks):
        parser.error("clock frequency must be positive")
    if args.mapped:
        fetch(ROOT / PDK)
    failed = 0
    for candidate in args.candidates:
        try:
            failed += evaluate(candidate, args.clocks or [60_000_000, 30_000_000],
                               shlex.split(args.hdl), not args.synth_only, not args.sim_only, args.mapped)
        except (RuntimeError, subprocess.TimeoutExpired) as exc:
            failed += 1
            print(f"{candidate}: {exc}", flush=True)
    return bool(failed)


if __name__ == "__main__":
    sys.exit(main())
