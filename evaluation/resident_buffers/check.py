"""Require positive timing margin, electrical limits and final rail connectivity."""

import json
import math
from pathlib import Path
import sys


def check(flow):
    metrics = json.loads((flow / "final/metrics.json").read_text())
    errors = []
    for kind in ("fanout", "cap", "slew"):
        key = f"design__max_{kind}_violation__count"
        corners = [name for name in metrics if name.startswith(key + "__corner:")]
        if len(corners) < 3 or any(metrics[name] != 0 for name in [key, *corners]):
            errors.append(f"{kind} violations or missing corners")
    for kind in ("setup", "hold"):
        slack = metrics[f"timing__{kind}__ws"]
        if not math.isfinite(slack) or slack <= 0:
            errors.append(f"{kind} slack {slack}")
    for key in ("design__lvs_error__count", "route__drc_errors", "route__antenna_violation__count"):
        if metrics[key] != 0:
            errors.append(key)
    # Initial PDN generation precedes ExtendPowerStripes. Check the final grid.
    report, = flow.glob("*-openroad-irdropreport/openroad-irdropreport.log")
    text = report.read_text()
    for rail in ("VPWR", "VGND"):
        if f"All shapes on net {rail} are connected." not in text:
            errors.append(f"{rail} connectivity unconfirmed")
    if errors:
        raise SystemExit(", ".join(errors))
    print("Resident electrical, timing, routing, LVS and power connectivity checks passed")


if __name__ == "__main__":
    check(Path(sys.argv[1]))
