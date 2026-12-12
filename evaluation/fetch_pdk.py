"""Fetch the pinned IHP standard-cell files used for comparative mapping."""

from pathlib import Path
from urllib.request import urlopen

REVISION = "1deb10be0fc4dcf7e0e96db6dc8cf40b1f51b838"
LIBRARY = "sg13cmos5l_stdcell"
CORNERS = ("typ_1p20V_25C", "slow_1p08V_125C", "fast_1p32V_m40C")
MODELS = (f"{LIBRARY}.v", "sg13cmos5l_udp.v")
LIBRARIES = tuple(f"{LIBRARY}_{corner}.lib" for corner in CORNERS)
DOWNLOAD = (
    f"https://raw.githubusercontent.com/IHP-GmbH/IHP-Open-PDK/{REVISION}"
    f"/ihp-sg13cmos5l/libs.ref/{LIBRARY}"
)


def fetch(destination):
    destination.mkdir(parents=True, exist_ok=True)
    for folder, names in (("lib", LIBRARIES), ("verilog", MODELS)):
        for name in names:
            path = destination / name
            if not path.is_file():
                with urlopen(f"{DOWNLOAD}/{folder}/{name}", timeout=30) as response:
                    data = response.read()
                staged = path.with_suffix(f"{path.suffix}.download")
                staged.write_bytes(data)
                staged.replace(path)


if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1]
    fetch(root / "build/pdk" / REVISION)
