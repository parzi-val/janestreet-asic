#!/usr/bin/env python3
"""Test the PRU's DS18B20 firmware with the unmodified Arduino OneWire driver."""

import os
from pathlib import Path
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[4]
EXPERIMENT = Path("experiments/pru")
BUILD = Path("build/pru-onewire")
HERE = Path(__file__).resolve().parent.relative_to(ROOT)


def main():
    build = ROOT / BUILD
    build.mkdir(parents=True, exist_ok=True)
    filelist = build / "rtl.f"
    filelist.write_text("shared/tt_um_js_protocol_emulator.v\n" + "".join(
        f"{path.relative_to(ROOT)}\n" for path in sorted((ROOT / EXPERIMENT / "rtl").glob("*.v"))
    ))
    subprocess.run(["sh", "experiments/reactive/tests/arduino/build_peer.sh", "portable", str(BUILD),
                    "experiments/reactive/tests/arduino_peer.cpp", f"-I{HERE}", '-DDEMO_BOARD_ADAPTER="board_adapter.h"'],
                   cwd=ROOT, env={**os.environ, "DEMO_RTL_FILELIST": str(BUILD / filelist.name)},
                   check=True, timeout=120)
    template = (ROOT / EXPERIMENT / "examples/onewire_sensor.asm.in").read_text()
    for mhz in (60, 30):
        for bad_crc in (False, True):
            source = build / f"sensor-{mhz}-{int(bad_crc)}.asm"
            image = source.with_suffix(".hex")
            source.write_text(template.format(crc=0x1d if bad_crc else 0x1c, reset_interval=2*mhz-4,
                                              presence_offset=30*mhz, presence_half=60*mhz,
                                              sample_data=25*mhz, slot_hold=45*mhz))
            subprocess.run([sys.executable, str(EXPERIMENT / "tools/assemble.py"), str(source),
                            "-o", str(image), "--clock-hz", str(mhz*1_000_000)], cwd=ROOT,
                           check=True, timeout=30)
            subprocess.run(["evaluation/hdl", str(BUILD / "arduino_peer"), str(image), str(mhz),
                            str(int(bad_crc))], cwd=ROOT, check=True, timeout=60)


if __name__ == "__main__":
    main()
