#!/usr/bin/env bash
# Export from the tracked sources without requiring the HDL tool image.
set -euo pipefail
cd "$(dirname "$0")/.."
out=${1:-build/final}
python3 evaluation/export_tt.py resident-pin-rules --sram --byte-frames --fifo-exchange \
  --repair --author parzi-val --output "$out"
python3 lead/link/stage.py --hybrid "$out"
python3 lead/hybrid/check_export.py "$out"
