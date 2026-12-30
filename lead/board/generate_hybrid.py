"""Build the two MicroPython images for the single-board hybrid test."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from experiments.reactive.tools.assemble import assemble


def images():
    source = (ROOT / "experiments/reactive/examples/adaptive_link.asm").read_text()
    # MicroPython may take longer than the 900 us idle window to start DMA.
    # Wait for the first break before enabling normal inactivity reports.
    delay = "input RX_PIN\nfirst_break: sample r0\nbbit first_break\n"
    source = source.replace("input RX_PIN", delay, 1)
    return {hz: tuple(assemble(source, hz, {"RX_PIN": "0"}))
            for hz in (30_000_000, 60_000_000)}


if __name__ == "__main__":
    Path(sys.argv[1]).write_text("IMAGES = " + repr(images()) + "\n")
