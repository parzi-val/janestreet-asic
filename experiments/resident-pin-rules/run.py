#!/usr/bin/env python3
"""Check resident rules and compare both engines on identical pin traffic."""

import argparse
import json
from pathlib import Path
import re
import shutil
import sys


ROOT = Path(__file__).resolve().parents[2]
EXPERIMENT = Path("experiments/resident-pin-rules")
BUILD = Path("build/resident-pin-rules")
sys.path.insert(0, str(ROOT / "evaluation"))
from fetch_sram_models import MODELS, fetch
from run import TOP, WRAPPER, functional_cell_models, run
from spi_program import host_writes


HDL = ["evaluation/hdl"]
MACRO = "RM_IHPSG13_1P_256x16_c2_bm_bist"
CORNERS = {
    "typ": ("typ_1p20V_25C", "typ_1p20V_25C"),
    "slow": ("slow_1p08V_125C", "slow_1p08V_125C"),
    "fast": ("fast_1p32V_m40C", "fast_1p32V_m55C"),
}
HALVES = (1, 2, 3, 4, 5, 6, 8)
STREAM = re.compile(
    r"STREAM half=(\d+) bits=(\d+) expected=(\d+) edges=(\d+) first_latency_ps=(\d+)"
)


def compile_bench(name, sources):
    sim = BUILD / f"{name}.vvp"
    run([*HDL, "iverilog", "-g2012", "-s", "tb_rules", "-o", str(sim),
         str(EXPERIMENT / "tb_rules.sv"), *map(str, sources)], ROOT / BUILD / f"{name}-compile.log")
    return sim


def simulate(sim, label, *options):
    return run([*HDL, "vvp", str(sim), *options], ROOT / BUILD / f"{label}.log")


def stream_sweep(sim, label, incumbent=False, vcd=None):
    options = ["+incumbent", f"+program={BUILD / 'echo.hex'}"] if incumbent else []
    highest = 0
    for half in HALVES:
        trace = [f"+vcd={vcd}"] if vcd is not None and half == 8 else []
        output = simulate(sim, f"{label}-half-{half}", f"+half={half}", *options, *trace)
        matched = STREAM.search(output)
        if not matched:
            raise RuntimeError(f"Missing stream result for {label} half={half}")
        _, bits, expected, _, latency = map(int, matched.groups())
        print(label, matched[0], flush=True)
        if bits == expected:
            highest = max(highest, 60_000_000 / (2 * half + 1))
            if half == 8:
                print(f"{label} matched-rate first edge delay {latency / 1000:.3f} ns", flush=True)
        elif not incumbent or half == 8:
            raise RuntimeError(f"{label} lost or distorted bits at the required rate")
    print(f"{label} fastest verified pulse stream in sweep: {highest / 1_000_000:.3f} Mb/s",
          flush=True)


def spi_sweep(sim, label, short_host=False):
    for mode in range(4):
        program = BUILD / f"spi-mode-{mode}.txt"
        (ROOT / program).write_text("".join(f"{addr:02x} {data:08x}\n"
                                           for addr, data in host_writes(mode)))
        for half_ps, pad_ps in ((49_998, 0), (66_664, 5_000)):
            name = f"{label}-spi-{mode}-{half_ps}-{pad_ps}"
            output = simulate(sim, name, f"+spi_mode={mode}", f"+spi_program={program}",
                              f"+spi_half_ps={half_ps}", f"+pad_ps={pad_ps}")
            if "SPI PASS" not in output:
                raise RuntimeError(f"Missing SPI pass for {name}")
            print(label, output.splitlines()[0], flush=True)
        output = simulate(sim, f"{label}-spi-{mode}-continuous", f"+spi_mode={mode}",
                          f"+spi_program={program}", "+spi_continuous", "+spi_half_ps=116662",
                          "+pad_ps=5000")
        if "SPI STREAM PASS" not in output:
            raise RuntimeError(f"Missing continuous SPI pass for {label} mode {mode}")
        print(label, output.splitlines()[0], flush=True)
        if short_host:
            output = simulate(sim, f"{label}-spi-{mode}-short-host", f"+spi_mode={mode}",
                              f"+spi_program={program}", "+spi_continuous", "+short_host",
                              "+spi_half_ps=66664", "+pad_ps=5000")
            if "SPI STREAM PASS" not in output:
                raise RuntimeError(f"Missing byte-frame SPI pass for {label} mode {mode}")
            print(label, output.splitlines()[0], flush=True)
    program = BUILD / "spi-mode-0-lsb.txt"
    (ROOT / program).write_text("".join(f"{addr:02x} {data:08x}\n"
                                       for addr, data in host_writes(0, lsb_first=True)))
    output = simulate(sim, f"{label}-spi-lsb", "+spi_mode=0", f"+spi_program={program}",
                      "+spi_lsb", "+spi_half_ps=66664", "+pad_ps=5000")
    if "SPI PASS" not in output:
        raise RuntimeError(f"Missing LSB-first SPI pass for {label}")
    print(label, "LSB-first", output.splitlines()[0], flush=True)


def prepare_libraries(pdk):
    directory = ROOT / BUILD / "libraries"
    directory.mkdir(exist_ok=True)
    for corner, (standard, sram) in CORNERS.items():
        shutil.copyfile(pdk / f"sg13cmos5l_stdcell/lib/sg13cmos5l_stdcell_{standard}.lib",
                        directory / f"{corner}-cells.lib")
        shutil.copyfile(pdk / f"sg13cmos5l_sram/lib/{MACRO}_{sram}.lib",
                        directory / f"{corner}-sram.lib")
    for name in ("sg13cmos5l_stdcell.v", "sg13cmos5l_udp.v"):
        shutil.copyfile(pdk / "sg13cmos5l_stdcell/verilog" / name, directory / name)
    estimate = (ROOT / "evaluation/estimate.tcl").read_text()
    (ROOT / BUILD / "estimate.tcl").write_text(
        "read_liberty $::env(EVAL_MACRO_LIBERTY)\n" + estimate
    )
    return BUILD / "libraries", functional_cell_models(BUILD / "libraries", BUILD)


def map_design(label, sources, libraries):
    cells = libraries / "typ-cells.lib"
    sram = libraries / "typ-sram.lib"
    netlist = BUILD / f"{label}.v"
    stats = BUILD / f"{label}.json"
    script = (
        f"read_liberty -lib {cells}; read_liberty -lib {sram}; "
        f"read_verilog -sv {' '.join(map(str, sources))}; "
        f"synth -top {TOP} -flatten -noabc; dfflibmap -liberty {cells}; "
        f"abc -liberty {cells} -constr evaluation/abc.constr -D 16667; "
        f"clean; check -assert; tee -o {stats} stat -liberty {cells} -json; "
        f"write_verilog -noattr -noexpr {netlist}"
    )
    run([*HDL, "yosys", "-Q", "-p", script], ROOT / BUILD / f"{label}-map.log")
    design = json.loads((ROOT / stats).read_text())["design"]
    macro_count = design["num_cells_by_type"].get(MACRO, 0)
    if macro_count != 1:
        raise RuntimeError(f"Expected one SRAM in {label}, got {macro_count}")
    macro_area = re.search(r"\barea\s*:\s*([\d.]+)", (ROOT / sram).read_text())
    if macro_area is None:
        raise RuntimeError("Could not find macro area in the SRAM Liberty file")
    # The macro was unknown to the standard-cell-only stat command.
    area = design["area"] + float(macro_area[1])
    print(f"{label} mapped standard cells {design['area']:.1f} um², "
          f"including SRAM {area:.1f} um²", flush=True)
    for corner in CORNERS:
        timing = run(
            [*HDL, "env", f"EVAL_LIBERTY={libraries}/{corner}-cells.lib",
             f"EVAL_MACRO_LIBERTY={libraries}/{corner}-sram.lib",
             f"EVAL_NETLIST={netlist}", "sta", "-exit", str(BUILD / "estimate.tcl")],
            ROOT / BUILD / f"{label}-{corner}.log",
        )
        slack = re.search(r"worst slack\s+(-?[\d.]+)", timing)
        if not slack or re.search(r"^Error", timing, re.MULTILINE):
            raise RuntimeError(f"No valid STA result for {label} {corner}")
        print(f"{label} {corner} estimated setup slack at 60 MHz: {slack[1]} ns", flush=True)
    return netlist


def switching(path):
    """Count known-to-known output bit changes on unique mapped net IDs."""
    scopes = []
    outputs = {}
    values = {}
    measurement = None
    active = False
    counts = {"cell": 0, "sram": 0}
    with (ROOT / path).open() as trace:
        for line in trace:
            fields = line.split()
            if not fields:
                continue
            if fields[0] == "$enddefinitions":
                break
            if fields[0] == "$scope":
                scopes.append(fields[2])
            elif fields[0] == "$upscope":
                scopes.pop()
            elif fields[0] == "$var":
                width, symbol, name = fields[2:5]
                if scopes == ["tb_rules"] and name == "measure":
                    measurement = symbol
                if len(scopes) == 3 and scopes[:2] == ["tb_rules", "dut"]:
                    if name in ("Q", "Q_N", "X", "Y"):
                        outputs[symbol] = (int(width), "cell")
                    elif name == "A_DOUT":
                        outputs[symbol] = (int(width), "sram")
        if measurement is None or not outputs:
            raise RuntimeError(f"Missing mapped traces or measurement gate in {path}")
        for line in trace:
            change = line.strip()
            if change.startswith("b"):
                value, symbol = change[1:].split()
            elif change.startswith(("0", "1", "x", "z")):
                value, symbol = change[0], change[1:]
            else:
                continue
            if symbol == measurement:
                active = value == "1"
            if symbol not in outputs:
                continue
            width, kind = outputs[symbol]
            value = value.rjust(width, value[0] if value[0] in "xz" else "0")
            if active and symbol in values:
                counts[kind] += sum(
                    (a, b) in (("0", "1"), ("1", "0")) for a, b in zip(values[symbol], value)
                )
            values[symbol] = value
    if not counts["cell"]:
        raise RuntimeError(f"No output bit changes counted in {path}")
    return counts


def compare_host_switching(sim):
    for label, options in (("full", []), ("byte", ["+short_host"])):
        trace = BUILD / f"spi-host-{label}.vcd"
        output = simulate(sim, f"spi-host-{label}", "+spi_mode=0",
                          f"+spi_program={BUILD / 'spi-mode-0.txt'}", "+spi_continuous",
                          "+spi_half_ps=116662", "+pad_ps=5000", f"+vcd={trace}", *options)
        if "SPI STREAM PASS" not in output:
            raise RuntimeError(f"Missing matched-rate SPI pass for {label} host frames")
        print(f"{label} host matched 32-byte full-duplex cell output transitions: "
              f"{switching(trace)['cell']}", flush=True)


def check_routed(netlist, pdk, sram_model, short_host):
    _, models = prepare_libraries(pdk)
    top = netlist.name.removesuffix(".nl.v").removesuffix(".v")
    sim = compile_bench("routed", [f"-DRULES_TOP={top}", netlist, "-DFUNCTIONAL", *models, *sram_model])
    output = simulate(sim, "routed")
    if "PASS 16 phases" not in output:
        raise RuntimeError("Missing routed collision pass")
    print("routed", output.splitlines()[0], flush=True)
    spi_sweep(sim, "routed", short_host)
    stream_sweep(sim, "routed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pdk-libs", type=Path, help="CMOS5L libs.ref path for mapping and gate tests")
    parser.add_argument("--short-host", action="store_true", help="enable and test 8-bit host frames")
    parser.add_argument("--netlist", type=Path, help="test a routed unpowered netlist inside the workspace")
    args = parser.parse_args()
    if args.netlist and not args.pdk_libs:
        parser.error("--netlist requires --pdk-libs for the IHP functional gate models")
    (ROOT / BUILD).mkdir(parents=True, exist_ok=True)
    models = BUILD / "models"
    fetch(ROOT / models)
    sram_model = [models / name for name in MODELS]
    if args.netlist:
        check_routed(args.netlist.resolve().relative_to(ROOT), args.pdk_libs.resolve(),
                     sram_model, args.short_host)
        return
    prototype = [WRAPPER, *sorted((ROOT / EXPERIMENT / "rtl").glob("*.v"))]
    if args.short_host:
        prototype.insert(0, "-DTT_HOST_BYTE_FRAMES")
    top = BUILD / "top-reactive.v"
    (ROOT / top).write_text((ROOT / WRAPPER).read_text()
                           .replace("candidate_core core", "reactive_candidate core", 1))
    incumbent = [top, *sorted((ROOT / "reactive/rtl").glob("*.v")),
                 ROOT / "experiments/shifter/rtl/candidate_core.v"]
    assemble_path = ROOT / "reactive/tools/assemble.py"
    run([sys.executable, str(assemble_path), str(EXPERIMENT / "echo.asm"),
         "-o", str(BUILD / "echo.hex")], ROOT / BUILD / "assemble.log")

    prototype_sram = ["-DRULES_IHP_SRAM", *prototype]
    incumbent_sram = ["-DREACTIVE_IHP_SRAM", *incumbent]
    for label, sources in (("portable", prototype), ("sram", [*prototype_sram, "-DFUNCTIONAL", *sram_model])):
        sim = compile_bench(label, sources)
        output = simulate(sim, label)
        if "PASS 16 phases" not in output:
            raise RuntimeError(f"Missing collision pass for {label}")
        print(label, output.splitlines()[0], flush=True)
        stream_sweep(sim, label)
        spi_sweep(sim, label, args.short_host)
    sim = compile_bench("incumbent", [*incumbent_sram, "-DFUNCTIONAL", *sram_model])
    stream_sweep(sim, "incumbent", incumbent=True)

    if args.pdk_libs:
        libraries, models = prepare_libraries(args.pdk_libs.resolve())
        for label, sources in (("rule-gates", prototype_sram), ("incumbent-gates", incumbent_sram)):
            netlist = map_design(label, sources, libraries)
            sim = compile_bench(label, [netlist, "-DFUNCTIONAL", *models, *sram_model])
            is_incumbent = label == "incumbent-gates"
            if not is_incumbent:
                output = simulate(sim, label)
                if "PASS 16 phases" not in output:
                    raise RuntimeError("Missing mapped collision pass")
                print(label, output.splitlines()[0], flush=True)
                spi_sweep(sim, label, args.short_host)
                if args.short_host:
                    compare_host_switching(sim)
            trace = BUILD / f"{label}.vcd"
            stream_sweep(sim, label, incumbent=is_incumbent, vcd=trace)
            print(f"{label} matched 128-bit stream output transitions: {switching(trace)}", flush=True)


if __name__ == "__main__":
    main()
