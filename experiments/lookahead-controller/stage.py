"""Add the controller and selected link engines to a fresh Resident export."""
import argparse
import json
from pathlib import Path
import shutil

here = Path(__file__).resolve().parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("project", type=Path)
parser.add_argument("--usb", action="store_true",
                    help="include the experimental low-speed USB IN-to-NAK mode")
parser.add_argument("--ethernet", action="store_true",
                    help="include USB and the experimental digital 10BASE-T mode")
args = parser.parse_args()
include_usb = args.usb or args.ethernet
project = args.project
src = project / "src"


def replace(path, old, new):
    text = path.read_text()
    if old not in text:
        raise ValueError(f"Missing {old} in {path}")
    path.write_text(text.replace(old, new))


replace(src / "tt_um_js_protocol_emulator_resident_pin_rules.v",
        "candidate_core core", "resident_controller core")
for path in (src / "config.json", project / "resident_buffers.tcl"):
    replace(path, "core.sram", "core.resident.sram")
config = src / "config.json"
data = json.loads(config.read_text())
data["VERILOG_DEFINES"].extend(["RESIDENT_CONTROLLER", "IHP_CONTROLLER_GATE"])
if include_usb:
    data["VERILOG_DEFINES"].append("AUTONOMOUS_USB")
if args.ethernet:
    data["VERILOG_DEFINES"].append("AUTONOMOUS_ETHERNET")
config.write_text(json.dumps(data, indent=2) + "\n")
shutil.copy2(here / "resident_controller.v", src)
shutil.copy2(here / "link_rx.v", src)
shutil.copy2(here.parent / "shifter/rtl/candidate_core.v", src / "shifter_core.v")
replace(project / "info.yaml", "  source_files:\n",
        "  source_files:\n    - link_rx.v\n    - resident_controller.v\n    - shifter_core.v\n")
if include_usb:
    shutil.copy2(here.parent / "edge-recovery/edge_sampler.v", src)
    shutil.copy2(here.parent / "autonomous-usb/usb_in_nak.v", src)
    replace(project / "info.yaml", "  source_files:\n",
            "  source_files:\n    - edge_sampler.v\n    - usb_in_nak.v\n")

if args.ethernet:
    ethernet = here.parent / "ethernet-10base-t"
    sources = ("ethernet_host.v", "ethernet_rx.v", "ethernet_tx.v")
    for name in sources:
        shutil.copy2(ethernet / name, src)
    # Export self-contained Verilog sources for Tiny Tapeout's source list.
    crc = (ethernet / "ethernet_crc32.vh").read_text().rstrip()
    for name in ("ethernet_rx.v", "ethernet_tx.v"):
        replace(src / name, '`include "ethernet_crc32.vh"', crc)
    replace(project / "info.yaml", "  source_files:\n",
            "  source_files:\n" + "".join(f"    - {name}\n" for name in sources))
