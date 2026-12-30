#!/usr/bin/env python3
"""Check resident rules and compare both engines on identical pin traffic."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import shutil
import sys


ROOT = Path(__file__).resolve().parents[1]
EXPERIMENT = Path("lead")
BUILD = Path("build/resident-pin-rules")
sys.path.insert(0, str(ROOT / "evaluation"))
from fetch_sram_models import MODELS, fetch
from run import TOP, WRAPPER, functional_cell_models, run
from run import simulate as simulate_shared
from spi_program import host_writes
from lookahead_program import crc8_table, host_writes as lookup_writes
from uart_program import CLOCK_HZ, host_writes as uart_writes
from uart_tx_program import host_writes as uart_tx_writes
from concurrent_program import echo_writes, i2c_uart_writes
from onewire_program import host_writes as onewire_writes
from i2c_program import host_writes as i2c_writes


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
    defines = [str(source) for source in sources if str(source).startswith("-D")]
    files = [str(source) for source in sources if not str(source).startswith("-D")]
    run([*HDL, "iverilog", "-g2012", "-s", "tb_rules", "-o", str(sim),
         *defines, str(EXPERIMENT / "tb_rules.sv"), *files], ROOT / BUILD / f"{name}-compile.log")
    return sim


def simulate(sim, label, *options):
    timeout = 480 if sim.stem == "routed" else 120
    return run([*HDL, "vvp", str(sim), *options], ROOT / BUILD / f"{label}.log", timeout=timeout)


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


def uart_sweep(sim, label):
    for baud, test_bytes in ((115_200, (0x00, 0xA5, 0xFF, 0x42)), (9600, (0xA5,))):
        program = BUILD / f"uart-{baud}.txt"
        (ROOT / program).write_text("".join(f"{addr:02x} {data:08x}\n"
                                            for addr, data in uart_writes(baud)))
        for byte_val in test_bytes:
            name = f"{label}-uart-{baud}-{byte_val:02x}"
            output = simulate(sim, name, f"+uart_program={program}",
                              f"+uart_byte={byte_val:02x}", "+uart_test",
                              f"+uart_bit_clocks={round(CLOCK_HZ / baud)}")
            if "UART PASS" not in output:
                raise RuntimeError(f"Missing UART pass for {name}")
            print(label, output.splitlines()[-2], flush=True)
        name = f"{label}-uart-start-{baud}"
        output = simulate(sim, name, f"+uart_program={program}", "+uart_start_test",
                          f"+uart_bit_clocks={round(CLOCK_HZ / baud)}")
        if "UART START PASS" not in output:
            raise RuntimeError(f"Missing UART start pass for {name}")
        print(label, output.splitlines()[-2], flush=True)


def uart_tx_sweep(sim, label):
    for baud in (115_200, 9600):
        program = BUILD / f"uart-tx-{baud}.txt"
        writes = uart_tx_writes(bytes.fromhex("4200a5ff"), baud)
        (ROOT / program).write_text("".join(f"{addr:02x} {data:08x}\n" for addr, data in writes))
        name = f"{label}-uart-tx-{baud}"
        output = simulate(sim, name, f"+uart_program={program}", "+uart_tx_test",
                          f"+uart_bit_clocks={round(CLOCK_HZ / baud)}")
        if "UART TX PASS" not in output:
            raise RuntimeError(f"Missing UART TX pass for {name}")
        print(label, output.splitlines()[-2], flush=True)


def i2c_sweep(sim, label):
    for high, low in ((300, 300), (71, 79)):
        for address, data_byte in ((0x42, 0x28), (0x71, 0xA7)):
            program = BUILD / f"i2c-{data_byte:02x}.txt"
            (ROOT / program).write_text("".join(f"{addr:02x} {data:08x}\n"
                                                for addr, data in i2c_writes(data_byte, address)))
            name = f"{label}-i2c-{high}-{low}-{data_byte:02x}"
            output = simulate(sim, name, f"+i2c_program={program}",
                              f"+i2c_byte={data_byte:02x}", "+i2c_test",
                              f"+i2c_address={address:02x}",
                              f"+i2c_high_clocks={high}", f"+i2c_low_clocks={low}")
            if "I2C PASS" not in output:
                raise RuntimeError(f"Missing I2C pass for {name}")
            print(label, output.splitlines()[-2], flush=True)


def onewire_sweep(sim, label):
    program = BUILD / "onewire.txt"
    (ROOT / program).write_text("".join(f"{addr:02x} {data:08x}\n"
                                        for addr, data in onewire_writes()))
    name = f"{label}-onewire"
    output = simulate(sim, name, f"+onewire_program={program}", "+onewire_test")
    if "ONEWIRE PASS" not in output:
        raise RuntimeError(f"Missing 1-Wire pass for {name}")
    print(label, output.splitlines()[-2], flush=True)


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


def lookahead_sweep(sim, label):
    table = bytes(((value * 73 + 19) & 255) ^ 0xA5 for value in range(256))
    for mode in range(4):
        for dual in (False, True):
            name = f"lookup-{mode}-{'dual' if dual else 'cold'}"
            writes = lookup_writes(mode, table, seed=0x96)
            if dual:
                # Poison separated pairs, then patch the retained bank through the pins.
                old = bytearray(table)
                for key in (0, 3, 32, 254, 255):
                    old[key] ^= 0xff
                writes = (lookup_writes(mode, old) +
                          lookup_writes(mode, crc8_table(), feedback=True, lane=1) +
                          lookup_writes(mode, table, seed=0x96, previous=old))
            program = BUILD / f"{name}.txt"
            (ROOT / program).write_text("".join(f"{addr:02x} {data:08x}\n" for addr, data in writes))
            options = ["+dual_lookup", "+compact_load"] if dual else []
            output = simulate(sim, f"{label}-{name}", f"+spi_mode={mode}", f"+spi_program={program}",
                              "+spi_half_ps=66664", "+pad_ps=5000", "+lookahead", *options)
            if "LOOKAHEAD PASS" not in output:
                raise RuntimeError(f"Missing response table pass for {name}")
            print(label, output.splitlines()[0], flush=True)


def exchange_sweep(sim, label):
    guards = simulate(sim, f"{label}-exchange-guards", "+exchange_guards",
                      f"+spi_program={BUILD / 'spi-mode-0.txt'}")
    if "EXCHANGE GUARDS PASS" not in guards:
        raise RuntimeError(f"Missing FIFO boundary checks for {label}")
    print(label, guards.splitlines()[0], flush=True)
    trace = BUILD / "exchange.hex"
    run([sys.executable, str(EXPERIMENT / "board/generate_demos.py"), str(BUILD / "resident_data.py"),
         "--spi-trace", str(trace), "--exchange"], ROOT / BUILD / "generate-exchange.log")
    for phase, stall in ((0, 0), (4100, 3)):
        output = simulate(sim, f"{label}-exchange-{phase}-{stall}",
                          "+spi_mode=0", f"+spi_program={BUILD / 'spi-mode-0.txt'}",
                          "+spi_continuous", "+short_host", "+spi_half_ps=66664", "+pad_ps=5000",
                          f"+board_host={trace}", "+exchange", f"+rp_phase={phase}", f"+board_stall={stall}")
        if "SPI STREAM PASS" not in output or "beats=132" not in output:
            raise RuntimeError(f"Missing FIFO stream pass for {label}")
        print(label, output.splitlines()[0], flush=True)


def protocol_sweep(sim, label, short_host=False, fifo_exchange=False, lookahead=False):
    output = simulate(sim, label)
    if "PASS 16 phases" not in output:
        raise RuntimeError(f"Missing collision pass for {label}")
    print(label, output.splitlines()[0], flush=True)
    spi_sweep(sim, label, short_host)
    if lookahead:
        lookahead_sweep(sim, label)
    if fifo_exchange:
        exchange_sweep(sim, label)
    uart_sweep(sim, label)
    uart_tx_sweep(sim, label)
    onewire_sweep(sim, label)
    i2c_sweep(sim, label)
    concurrent_sweep(sim, label, short_host)


def concurrent_sweep(sim, label, short_host):
    i2c_uart = i2c_uart_writes(0x42, 0xA7, bytes.fromhex("4200a5ff"))
    cases = (
        ("uart-echo-115200", echo_writes(), "UART ECHO PASS",
         ["+uart_echo_test", "+uart_bit_clocks=521"]),
        ("uart-echo-9600", echo_writes(9600), "UART ECHO PASS",
         ["+uart_echo_test", "+uart_bit_clocks=6250"]),
        ("i2c-uart-100k", i2c_uart, "I2C UART PASS",
         ["+i2c_uart_test", "+i2c_high_clocks=300", "+i2c_low_clocks=300"]),
        ("i2c-uart-400k", i2c_uart, "I2C UART PASS",
         ["+i2c_uart_test", "+i2c_high_clocks=71", "+i2c_low_clocks=79"]),
    )
    if short_host:
        cases += (("uart-echo-115200-byte", echo_writes(), "UART ECHO PASS",
                   ["+uart_echo_test", "+uart_bit_clocks=521", "+short_host"]),)
    for name, writes, marker, options in cases:
        program = BUILD / f"{name}.txt"
        (ROOT / program).write_text("".join(f"{address:02x} {value:08x}\n" for address, value in writes))
        output = simulate(sim, f"{label}-{name}", f"+uart_program={program}", *options)
        if marker not in output:
            raise RuntimeError(f"Missing {name} pass for {label}")
        print(label, output.splitlines()[-2], flush=True)


def controller_sweep(sources, label, top=TOP):
    failures = simulate_shared("shifter", (60_000_000, 30_000_000), HDL,
                               BUILD / f"{label}-controller", sources, label, top,
                               setup_options=("+resident_controller",))
    if failures:
        raise RuntimeError(f"{failures} controller checks failed for {label}")


def replay(netlist, model_dir, sram_model, short_host, fifo_exchange=False, lookahead=False, controller=False):
    payload = netlist.read_bytes()
    match = re.search(rb"(?m)^module\s+(tt_um_js_protocol_emulator(?:_resident_pin_rules)?)\s*\(", payload)
    if not match:
        raise RuntimeError(f"No resident top module found in {netlist}")
    local_netlist = BUILD / "netlist.v"
    (ROOT / local_netlist).write_bytes(payload)
    print(f"Netlist SHA-256 {sha256(payload).hexdigest()}", flush=True)

    model_stage = BUILD / "cells"
    (ROOT / model_stage).mkdir(exist_ok=True)
    for name in ("sg13cmos5l_stdcell.v", "sg13cmos5l_udp.v"):
        shutil.copyfile(model_dir / name, ROOT / model_stage / name)
    cells = functional_cell_models(model_stage, BUILD, strip_specify=True)
    define = f"-DRESIDENT_TOP={match[1].decode('ascii')}"
    sim = compile_bench("routed", [define, "-DFUNCTIONAL", local_netlist, *cells, *sram_model])
    protocol_sweep(sim, "routed", short_host, fifo_exchange, lookahead)
    stream_sweep(sim, "routed")
    if controller:
        controller_sweep(["-DFUNCTIONAL", local_netlist, *cells, *sram_model],
                         "routed", match[1].decode("ascii"))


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


def switching(path, *, split_clock=False):
    """Count known-to-known output bit changes on unique mapped net IDs."""
    scopes = []
    outputs = {}
    values = {}
    measurement = None
    active = False
    counts = {"cell": 0, "sram": 0}
    load_ids = set()
    load_changes = 0
    clock_ids = set()
    clock_changes = 0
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
                        # Instance names from OpenROAD CTS and resident_buffers.tcl.
                        if scopes[2].startswith(("clkbuf_", "resident_clock_")):
                            clock_ids.add(symbol)
                        elif scopes[2].startswith("clkload"):
                            # CTS adds input loads whose simulated X/Y outputs are unconnected.
                            load_ids.add(symbol)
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
                changes = sum(
                    (a, b) in (("0", "1"), ("1", "0")) for a, b in zip(values[symbol], value)
                )
                counts[kind] += changes
                if symbol in clock_ids:
                    clock_changes += changes
                elif symbol in load_ids:
                    load_changes += changes
            values[symbol] = value
    if not counts["cell"]:
        raise RuntimeError(f"No output bit changes counted in {path}")
    if split_clock:
        counts["clock_outputs"] = len(clock_ids)
        counts["clock"] = clock_changes
        counts["dummy_loads"] = len(load_ids)
        counts["dummy_clock"] = load_changes
        counts["other_cell"] = counts["cell"] - clock_changes - load_changes
    return counts


def compare_host_switching(sim):
    for label, options in (("full", []), ("byte", ["+short_host"])):
        trace = BUILD / f"spi-host-{label}.vcd"
        output = simulate(sim, f"spi-host-{label}", "+spi_mode=0",
                          f"+spi_program={BUILD / 'spi-mode-0.txt'}", "+spi_continuous", "+measure_spi",
                          "+spi_half_ps=116662", "+pad_ps=5000", f"+vcd={trace}", *options)
        if "SPI STREAM PASS" not in output:
            raise RuntimeError(f"Missing matched-rate SPI pass for {label} host frames")
        print(f"{label} host matched 32-byte full-duplex cell output transitions: "
              f"{switching(trace)['cell']}", flush=True)


def main():
    global BUILD, HDL
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pdk-libs", type=Path, help="CMOS5L libs.ref path for mapping and gate tests")
    parser.add_argument("--netlist", type=Path, help="replay the suite on a mapped or routed resident netlist")
    parser.add_argument("--cell-models", type=Path, help="CMOS5L standard-cell Verilog directory for replay")
    parser.add_argument("--short-host", action="store_true", help="enable and test 8-bit host frames")
    parser.add_argument("--fifo-exchange", action="store_true", help="test Resident four-beat FIFO service")
    parser.add_argument("--lookahead", action="store_true", help="exercise autonomous response tables")
    parser.add_argument("--native", action="store_true", help="use HDL tools on PATH")
    parser.add_argument("--controller", action="store_true", help="test selectable shifter")
    parser.add_argument("--hybrid", action="store_true", help="select programmable Reactive instead of Link")
    args = parser.parse_args()
    if args.hybrid:
        args.controller = True
        BUILD /= "hybrid"
    if args.cell_models and not args.netlist:
        parser.error("--cell-models requires --netlist")
    if args.netlist and bool(args.pdk_libs) == bool(args.cell_models):
        parser.error("use --netlist with either --pdk-libs or --cell-models")
    if args.lookahead:
        BUILD /= "lookahead"
    if args.fifo_exchange:
        args.short_host = True
        BUILD /= "fifo-exchange"
    if args.native:
        HDL = []
    if args.short_host:
        BUILD /= "short-host"
    if args.netlist:
        BUILD /= "replay"
    (ROOT / BUILD).mkdir(parents=True, exist_ok=True)
    models = BUILD / "models"
    fetch(ROOT / models)
    sram_model = [models / name for name in MODELS]
    if args.netlist:
        cell_path = args.cell_models or args.pdk_libs / "sg13cmos5l_stdcell/verilog"
        replay(args.netlist.resolve(), cell_path.resolve(), sram_model, args.short_host, args.fifo_exchange, args.lookahead, args.controller)
        return
    prototype = [WRAPPER, *sorted((ROOT / EXPERIMENT / "rtl").glob("*.v"))]
    if args.short_host:
        prototype.insert(0, "-DTT_HOST_BYTE_FRAMES")
    if args.fifo_exchange:
        prototype.insert(0, "-DTT_HOST_FIFO_EXCHANGE")
    top = BUILD / "top-reactive.v"
    (ROOT / top).write_text((ROOT / WRAPPER).read_text()
                           .replace("candidate_core core", "reactive_candidate core", 1))
    incumbent = [top, *sorted((ROOT / "experiments/reactive/rtl").glob("*.v")),
                 ROOT / "experiments/shifter/rtl/candidate_core.v"]
    assemble_path = ROOT / "experiments/reactive/tools/assemble.py"
    run([sys.executable, str(assemble_path), str(EXPERIMENT / "echo.asm"),
         "-o", str(BUILD / "echo.hex")], ROOT / BUILD / "assemble.log")

    if args.controller:
        wrapper = BUILD / "combined.v"
        (ROOT / wrapper).write_text((ROOT / WRAPPER).read_text().replace(
            "candidate_core core", "resident_controller core", 1))
        prototype[prototype.index(WRAPPER)] = wrapper
        prototype.insert(0, "-DRESIDENT_CONTROLLER")
        prototype.append("experiments/shifter/rtl/candidate_core.v")
        if args.hybrid:
            prototype.insert(0, "-DHYBRID_SHARED_SRAM")
            prototype.extend(["experiments/resident-reactive/resident_controller.v",
                              "experiments/reactive/rtl/reactive_candidate.v",
                              "experiments/reactive/rtl/reactive_engine.v"])
        else:
            prototype.extend(["lead/link/link_rx.v", "lead/link/resident_controller.v"])
    prototype_sram = ["-DRULES_IHP_SRAM", *prototype]
    incumbent_sram = ["-DREACTIVE_IHP_SRAM", *incumbent]
    for label, sources in (("portable", prototype), ("sram", [*prototype_sram, "-DFUNCTIONAL", *sram_model])):
        sim = compile_bench(label, sources)
        protocol_sweep(sim, label, args.short_host, args.fifo_exchange, args.lookahead)
        stream_sweep(sim, label)
        if args.controller:
            controller_sweep(sources, label)
    sim = compile_bench("incumbent", [*incumbent_sram, "-DFUNCTIONAL", *sram_model])
    stream_sweep(sim, "incumbent", incumbent=True)

    if args.pdk_libs:
        libraries, models = prepare_libraries(args.pdk_libs.resolve())
        for label, sources in (("rule-gates", prototype_sram), ("incumbent-gates", incumbent_sram)):
            netlist = map_design(label, sources, libraries)
            sim = compile_bench(label, [netlist, "-DFUNCTIONAL", *models, *sram_model])
            is_incumbent = label == "incumbent-gates"
            if not is_incumbent:
                protocol_sweep(sim, label, args.short_host, args.fifo_exchange, args.lookahead)
                if args.short_host:
                    compare_host_switching(sim)
            trace = BUILD / f"{label}.vcd"
            stream_sweep(sim, label, incumbent=is_incumbent, vcd=trace)
            print(f"{label} matched 128-bit stream output transitions: {switching(trace)}", flush=True)


if __name__ == "__main__":
    main()
