#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/rc5
for hz in 30000000 60000000; do
    python3 lead/rc5_program.py "$hz" > build/rc5/program
    iverilog -g2012 -Ptb_rc5.CLOCK_HZ="$hz" -DRESIDENT_RC5 -s tb_rc5 -o build/rc5/test experiments/reactive/holdout/tb_rc5.sv shared/tt_um_js_protocol_emulator.v lead/rtl/*.v
    vvp build/rc5/test +program=build/rc5/program > build/rc5/trace-$hz
    grep 'Resident trace complete' build/rc5/trace-$hz
    python3 lead/rc5_program.py build/rc5/trace-$hz
done
