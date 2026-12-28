"""Add the optional shifter to a fresh Resident electrical export."""
import json
from pathlib import Path
import shutil
import sys

here = Path(__file__).resolve().parent
project = Path(sys.argv[1])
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
config.write_text(json.dumps(data, indent=2) + "\n")
shutil.copy2(here / "resident_controller.v", src)
shutil.copy2(here / "link_rx.v", src)
shutil.copy2(here.parents[1] / "experiments/shifter/rtl/candidate_core.v", src / "shifter_core.v")
replace(project / "info.yaml", "  source_files:\n",
        "  source_files:\n    - link_rx.v\n    - resident_controller.v\n    - shifter_core.v\n")
