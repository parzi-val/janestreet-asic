"""Stage a selectable controller or the hybrid from a fresh Resident export."""
import argparse
import json
from pathlib import Path
import shutil

here = Path(__file__).resolve().parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("project", type=Path)
parser.add_argument("--hybrid", action="store_true", help="pair Resident with Reactive instead of Link")
args = parser.parse_args()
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
experiments = here.parents[1] / "experiments"
if args.hybrid:
    data["VERILOG_DEFINES"].append("HYBRID_SHARED_SRAM")
    sources = [here.parent / "hybrid/resident_controller.v",
               experiments / "reactive/rtl/reactive_candidate.v",
               experiments / "reactive/rtl/reactive_engine.v"]
else:
    sources = [here / "link_rx.v", here / "resident_controller.v"]
config.write_text(json.dumps(data, indent=2) + "\n")
for source in sources:
    shutil.copy2(source, src)
shutil.copy2(experiments / "shifter/rtl/candidate_core.v", src / "shifter_core.v")
replace(project / "info.yaml", "  source_files:\n",
        "  source_files:\n" + "".join(f"    - {source.name}\n" for source in sources) +
        "    - shifter_core.v\n")

if args.hybrid:
    # Replace only hybrid metadata. Standalone Resident retains its own page.
    info = project / "info.yaml"
    replace(info, 'title: "Programmable pin-event rules and serial target"',
            'title: "Resident + Reactive protocol emulator"')
    replace(info, 'description: "Reloadable digital serial protocol emulator"',
            'description: "Two event lanes or a firmware engine and shifter sharing one SRAM"')
    shutil.copy2(here.parent / "hybrid/info.md", project / "docs/info.md")
