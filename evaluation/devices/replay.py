"""Compare driver pin traces against the routed 8x4 hybrid."""
import argparse
from hashlib import sha256
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'evaluation'))
from fetch_sram_models import MODELS, fetch
from run import functional_cell_models


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("netlist", type=Path)
    parser.add_argument("cells", type=Path)
    parser.add_argument("--clock", type=int, choices=(30, 60), default=60)
    args = parser.parse_args()
    net = args.netlist.resolve()
    if sha256(net.read_bytes()).hexdigest() != "c8cc92e503e6b41c3e7856057fe4053d95acf99534518b046a885d6d0595c835":
        raise ValueError("Expected the hybrid submission from run 52702554854")
    out = ROOT / "build/active/sram"
    models = ROOT / "build/sram-models"
    fetch(models)
    cells = functional_cell_models(args.cells.resolve(), out, strip_specify=True)
    image = out / "replay.vvp"
    subprocess.run(["iverilog", "-g2012", "-DFUNCTIONAL", "-s", "device_replay",
                    "-o", image, net, *cells, *(models / name for name in MODELS),
                    Path(__file__).with_name("replay.sv")], check=True)
    for name in ("fast", "both"):
        trace = out / f"{name}-{args.clock}.trace"
        subprocess.run(["vvp", image, f"+trace={trace}"], check=True, timeout=2400)


if __name__ == '__main__':
    main()
