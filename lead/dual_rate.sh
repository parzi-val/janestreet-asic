#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/dual
for hz in 30000000 60000000; do
    python3 lead/dual_rate.py "$hz" > build/dual/program
    iverilog -g2012 -DRESIDENT_DUAL_RATE -Ptb_reactive.CLOCK_HZ="$hz" -s tb_reactive -o build/dual/test experiments/reactive/tests/tb_reactive.sv shared/tt_um_js_protocol_emulator.v lead/rtl/*.v
    vvp build/dual/test +program=build/dual/program > build/dual/trace-$hz
    grep 'Trace complete' build/dual/trace-$hz
    python3 lead/check_dual_rate.py build/dual/trace-$hz "$hz"
done
