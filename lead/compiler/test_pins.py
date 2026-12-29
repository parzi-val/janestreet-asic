"""Replay generated programs through the Tiny Tapeout host link and GPIOs."""

import argparse
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from ..lookahead_program import crc8_table
from .examples import i2c_read_target, onewire_presence, spi_target, uart_rx, uart_tx

ROOT = Path(__file__).resolve().parents[2]


def _pin_cases():
    table = bytes(((value * 73 + 19) ^ 0xA5) & 255 for value in range(256))
    for mode in range(4):
        settings = (f"+spi_mode={mode}", "+spi_half_ps=66664", "+pad_ps=5000")
        for lsb in (False, True):
            suffix = "lsb" if lsb else "msb"
            yield (f"spi-{mode}-{suffix}", "spi", (spi_target(mode, lsb_first=lsb),),
                   "SPI PASS", settings + (("+spi_lsb",) if lsb else ()))
        yield (f"lookup-{mode}", "spi",
               (spi_target(mode, responses=table, seed=0x96),
                spi_target(mode, lane=1, responses=crc8_table(), feedback=True)),
               "LOOKAHEAD PASS", settings + ("+lookahead", "+dual_lookup"))
    for baud, clocks in ((115_200, 521), (9600, 6250)):
        timing = (f"+uart_bit_clocks={clocks}",)
        tx = uart_tx(bytes.fromhex("4200a5ff"), baud)
        yield f"uart-rx-{baud}", "uart", (uart_rx(baud),), "UART PASS", timing + ("+uart_test",)
        yield (f"uart-start-{baud}", "uart", (uart_rx(baud),), "UART START PASS",
               timing + ("+uart_start_test",))
        yield f"uart-tx-{baud}", "uart", (tx,), "UART TX PASS", timing + ("+uart_tx_test",)
        yield (f"uart-echo-{baud}", "uart", (uart_rx(baud), uart_tx(baud=baud)),
               "UART ECHO PASS", timing + ("+uart_echo_test", "+short_host"))
    for high, low in ((300, 300), (71, 79)):
        settings = (f"+i2c_high_clocks={high}", f"+i2c_low_clocks={low}", "+i2c_test")
        yield (f"i2c-{high}", "i2c", (i2c_read_target(0x71, 0xA7),), "I2C PASS",
               settings + ("+i2c_address=71", "+i2c_byte=a7"))
    yield "onewire", "onewire", (onewire_presence(),), "ONEWIRE PASS", ("+onewire_test",)


def _simulate(workdir, name, models=(), *, hybrid=False):
    sources = [*sorted((ROOT / "lead/rtl").glob("*.v")),
               ROOT / "experiments/shifter/rtl/candidate_core.v"]
    wrapper = workdir / "combined.v"
    wrapper.write_text((ROOT / "shared/tt_um_js_protocol_emulator.v").read_text()
                       .replace("candidate_core core", "resident_controller core", 1))
    sim = workdir / f"{name}.vvp"
    defines = ["-DRESIDENT_CONTROLLER", "-DTT_HOST_BYTE_FRAMES", "-DTT_HOST_FIFO_EXCHANGE"]
    if hybrid:
        defines.append("-DHYBRID_SHARED_SRAM")
        sources.extend([ROOT / "experiments/resident-reactive/resident_controller.v",
                        ROOT / "experiments/reactive/rtl/reactive_candidate.v",
                        ROOT / "experiments/reactive/rtl/reactive_engine.v"])
    else:
        sources.extend(sorted((ROOT / "lead/link").glob("*.v")))
    if models:
        defines.extend(("-DRULES_IHP_SRAM", "-DFUNCTIONAL"))
    subprocess.run(["iverilog", "-g2012", "-s", "tb_rules", "-o", sim, *defines,
                    ROOT / "lead/tb_rules.sv", wrapper, *sources, *models], check=True, timeout=30)
    count = 0
    for case, protocol, programs, marker, options in _pin_cases():
        fixture = workdir / f"{case}.txt"
        fixture.write_text("".join(program.hex_writes() for program in programs))
        result = subprocess.run(["vvp", sim, f"+{protocol}_program={fixture}", *options],
                                capture_output=True, text=True, timeout=30)
        line = next((line for line in result.stdout.splitlines() if marker in line), None)
        if result.returncode or not line:
            raise RuntimeError(f"{name} {case} failed\n{result.stdout}{result.stderr}")
        print(f"{name} {case} {line}", flush=True)
        count += 1
    print(f"{name} passed {count} pin cases", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--models", type=Path, help="also test with the pinned SRAM model directory")
    parser.add_argument("--hybrid", action="store_true", help="use the Resident + Reactive top")
    args = parser.parse_args()
    models = []
    if args.models:
        from evaluation.fetch_sram_models import MODELS, fetch
        fetch(args.models)
        models = [args.models / name for name in MODELS]
    with TemporaryDirectory(prefix="resident-compiler-") as directory:
        workdir = Path(directory)
        _simulate(workdir, "portable", hybrid=args.hybrid)
        if models:
            _simulate(workdir, "sram", models, hybrid=args.hybrid)


if __name__ == "__main__":
    main()
