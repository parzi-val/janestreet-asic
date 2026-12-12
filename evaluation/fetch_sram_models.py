#!/usr/bin/env python3
"""Fetch the two functional models used by the SRAM-backed pin tests."""

import argparse
from hashlib import sha256
from pathlib import Path
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]
REVISION = "e73adb4045731ddec21634146d536380057f6a26"
SOURCE = (f"https://raw.githubusercontent.com/IHP-GmbH/IHP-Open-PDK/{REVISION}"
          "/ihp-sg13g2/libs.ref/sg13g2_sram/verilog")
DESTINATION = ROOT / "build/sram-models"
MODELS = {
    "RM_IHPSG13_1P_256x16_c2_bm_bist.v":
        "645c475787b077da4dbd15856c68bbae46aa9846a155239eb895ed2de7511053",
    "RM_IHPSG13_1P_core_behavioral_bm_bist.v":
        "d0a6258f8e9c93d1d5b1f78c0a1d66f30d28b1ad8037e5e07f53d1a4e3670b12",
}


def fetch(destination):
    destination.mkdir(parents=True, exist_ok=True)
    for name, expected in MODELS.items():
        path = destination / name
        if path.is_file():
            if sha256(path.read_bytes()).hexdigest() != expected:
                raise ValueError(f"Existing SRAM model has an unexpected checksum: {path}")
            continue
        with urlopen(f"{SOURCE}/{name}", timeout=30) as response:
            data = response.read()
        if sha256(data).hexdigest() != expected:
            raise ValueError(f"Downloaded SRAM model has an unexpected checksum: {name}")
        staged = path.with_suffix(".v.download")
        staged.write_bytes(data)
        staged.replace(path)
        print(f"Downloaded {name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=DESTINATION)
    fetch(parser.parse_args().output)
