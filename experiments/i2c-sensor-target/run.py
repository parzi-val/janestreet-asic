#!/usr/bin/env python3
"""Exercise the I2C firmware with the stock CircuitPython MCP9808 driver."""

import argparse
import os
from pathlib import Path
import subprocess
import sys
from urllib.request import urlopen


EXPERIMENT = Path(__file__).resolve().parent
ROOT = EXPERIMENT.parents[1]
BUILD = ROOT / "build/i2c-sensor-target"
sys.path.insert(0, str(ROOT / "evaluation"))
from fetch_sram_models import MODELS, fetch

DRIVER_SOURCES = {
    "adafruit_mcp9808.py": (
        "Adafruit_CircuitPython_MCP9808/48abed6a8613031e6becd2ef9f4e7eba8d3e16f5"
    ),
    "adafruit_bus_device/i2c_device.py": (
        "Adafruit_CircuitPython_BusDevice/3abe3b753fbcd960a77d30682d0654f708a14e83"
    ),
}


class SimulatedI2C:
    """CircuitPython's I2C calls translated into commands for the pin bench."""

    def __init__(self, process):
        self.process = process
        self.locked = False
        self.nacks = []

    def try_lock(self):
        if self.locked:
            return False
        self.locked = True
        return True

    def unlock(self):
        self.locked = False

    def receive(self):
        line = self.process.stdout.readline()
        if not line or line.startswith("FATAL:"):
            raise RuntimeError(f"I2C simulator stopped: {line.strip()}")
        return line.strip()

    def command(self, command):
        print(command, file=self.process.stdin, flush=True)
        response = self.receive()
        if command in ("S", "P", "B") and response != "OK":
            raise RuntimeError(f"Unexpected simulator response to {command}: {response}")
        return response

    def send_byte(self, value):
        if self.command(f"W {value:02x}") == "1":
            return
        self.nacks.append(value)
        self.command("P")
        raise OSError(f"I2C NACK on byte 0x{value:02x}")

    def writeto(self, address, buf, *, start=0, end=None, stop=True):
        self.command("S")
        self.send_byte(address << 1)
        for byte in buf[start:end]:
            self.send_byte(byte)
        if stop:
            self.command("P")

    def readfrom_into(self, address, buf, *, start=0, end=None):
        self.command("S")
        self.send_byte((address << 1) | 1)
        indices = range(start, len(buf) if end is None else end)
        for index in indices:
            acknowledge = int(index != indices.stop - 1)
            buf[index] = int(self.command(f"R {acknowledge}"), 16)
        self.command("P")


def load_driver():
    destination = BUILD / "driver"
    for filename, source in DRIVER_SOURCES.items():
        path = destination / filename
        if not path.is_file():
            path.parent.mkdir(parents=True, exist_ok=True)
            url = f"https://raw.githubusercontent.com/adafruit/{source}/{filename}"
            with urlopen(url, timeout=30) as response:
                contents = response.read()
            staged = path.with_suffix(".download")
            staged.write_bytes(contents)
            staged.replace(path)
    sys.path.insert(0, str(destination))
    from adafruit_mcp9808 import MCP9808
    return MCP9808


def test_driver(process, driver, fault_read):
    bus = SimulatedI2C(process)
    if bus.receive() != "READY":
        raise RuntimeError("I2C simulator did not start")
    try:
        bus.writeto(0x19, b"")
    except OSError:
        if bus.nacks != [0x32]:
            raise RuntimeError(f"Wrong byte NACKed during foreign-address probe: {bus.nacks}")
        bus.nacks.clear()
    else:
        raise RuntimeError("Target acknowledged a foreign address")

    sensor = driver(bus)
    bus.command("B")
    temperatures = []
    for _ in range(5):
        try:
            temperatures.append(sensor.temperature)
        except OSError:
            temperatures.append(None)
    expected = [25.0] * 5
    if fault_read:
        expected[fault_read - 1] = None
    if temperatures != expected or bus.nacks != ([0x31] if fault_read else []):
        raise RuntimeError(f"Unexpected readings or NACKs: {temperatures}, {bus.nacks}")

    result = bus.command("Q").split()
    if len(result) != 3 or result[0] != "PASS":
        raise RuntimeError(f"Pin bench did not pass: {result}")
    print(f"PASS {int(result[1]) // 1_000_000} MHz, injected NACK #{fault_read}, "
          f"readings {temperatures}, {result[2]} I2C clock rises during the 32-bit SPI burst",
          flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sram", action="store_true", help="use the IHP SRAM functional model")
    args = parser.parse_args()

    output = BUILD / ("sram" if args.sram else "portable")
    output.mkdir(parents=True, exist_ok=True)
    driver = load_driver()
    wrapper = output / "top.v"
    wrapper.write_text((ROOT / "shared/tt_um_js_protocol_emulator.v").read_text()
                       .replace("candidate_core core", "reactive_candidate core", 1))
    sources = [
        wrapper,
        *sorted((ROOT / "experiments/reactive/rtl").glob("*.v")),
        ROOT / "experiments/shifter/rtl/candidate_core.v",
        EXPERIMENT / "tb_target.sv",
    ]
    if args.sram:
        models = BUILD / "models"
        fetch(models)
        sources.extend(models / name for name in MODELS)
    defines = ["-DREACTIVE_IHP_SRAM", "-DFUNCTIONAL"] if args.sram else []

    if os.getenv("HYBRID_FILELIST"):
        defines = ["-DHYBRID_BENCH", "-f", os.environ["HYBRID_FILELIST"]]
        sources = [EXPERIMENT / "tb_target.sv"]
    for clock in (60_000_000, 30_000_000):
        simulation = output / f"target-{clock}.vvp"
        subprocess.run(
            [ROOT / "evaluation/hdl", "iverilog", "-g2012", "-s", "tb_target", *defines,
             f"-Ptb_target.CLOCK_HZ={clock}", "-o", simulation, *sources],
            cwd=ROOT, check=True, timeout=120,
        )
        spi = output / f"spi-{clock}.hex"
        subprocess.run(
            [sys.executable, "experiments/shifter/tools/assemble.py",
             "experiments/shifter/examples/spi_mode0.asm", "--clock-hz", str(clock), "-o", spi],
            cwd=ROOT, check=True,
        )
        for fault_read in (0, 3):
            image = output / f"target-{clock}-{fault_read}.hex"
            subprocess.run(
                [sys.executable, "experiments/reactive/tools/assemble.py", EXPERIMENT / "sensor.asm",
                 "--clock-hz", str(clock), "-D", f"FAULT_TEMP_READ={fault_read}", "-o", image],
                cwd=ROOT, check=True,
            )
            # Keep stdin open for the driver's synchronous requests.
            with subprocess.Popen(
                [ROOT / "evaluation/hdl", "vvp", simulation, f"+program={image}", f"+spi={spi}"] if os.getenv("HDL_NATIVE") == "1" else
                ["docker", "run", "--rm", "-i", "--network", "none",
                 "--mount", f"type=bind,source={ROOT},target={ROOT}", "--workdir", ROOT,
                 "janestreet-asic-hdl", "vvp", simulation, f"+program={image}", f"+spi={spi}"],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
            ) as process:
                try:
                    test_driver(process, driver, fault_read)
                    if process.wait(timeout=30):
                        raise RuntimeError("I2C simulator exited with an error")
                finally:
                    process.stdin.close()


if __name__ == "__main__":
    main()
