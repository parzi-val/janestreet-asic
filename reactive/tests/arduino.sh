#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd -P)
cd "$root"
output=build/reactive/arduino
library=build/reactive/OneWire
revision=72249e22ef9092b0750e303d266199965a89e500
if [ "${1:-}" = "--sram" ]; then
    models=${REACTIVE_SRAM_MODELS:-build/physical-pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_sram/verilog}
    set -- -DREACTIVE_IHP_SRAM -DFUNCTIONAL -DSYNTHESIS -Wno-TIMESCALEMOD \
        "$models/RM_IHPSG13_1P_256x16_c2_bm_bist.v" "$models/RM_IHPSG13_1P_core_behavioral_bm_bist.v"
    output=build/reactive/arduino-sram
elif [ "$#" -ne 0 ]; then
    echo "usage: $0 [--sram]" >&2
    exit 2
fi
mkdir -p "$output"
if [ ! -d "$library/.git" ]; then
    git clone --depth 1 --branch v2.3.8 https://github.com/PaulStoffregen/OneWire.git "$library"
fi
[ "$(git -C "$library" rev-parse HEAD)" = "$revision" ]
git -C "$library" diff --exit-code HEAD -- OneWire.cpp OneWire.h util
sed 's/candidate_core core/reactive_candidate core/' \
    shared/tt_um_js_protocol_emulator.v > "$output/top.v"
evaluation/hdl verilator --cc --top-module tt_um_js_protocol_emulator --Mdir "$output/obj" \
    "$output/top.v" reactive/rtl/*.v experiments/shifter/rtl/candidate_core.v "$@"
evaluation/hdl c++ -std=c++17 -O1 -DARDUINO=100 \
    -Ireactive/tests/arduino -I"$library" -I"$output/obj" \
    -I/usr/share/verilator/include -I/usr/share/verilator/include/vltstd \
    reactive/tests/arduino_peer.cpp "$library/OneWire.cpp" "$output"/obj/*.cpp \
    /usr/share/verilator/include/verilated.cpp /usr/share/verilator/include/verilated_threads.cpp \
    -pthread -o "$output/arduino_peer"
for clock in 60 30; do
    python3 reactive/tools/assemble.py reactive/examples/onewire_sensor.asm \
        -o "$output/normal.hex" --clock-hz "${clock}000000"
    python3 reactive/tools/assemble.py reactive/examples/onewire_sensor.asm \
        -o "$output/bad.hex" --clock-hz "${clock}000000" -D SCRATCH_CRC=0x1d
    evaluation/hdl "$output/arduino_peer" "$output/normal.hex" "$clock" 0
    evaluation/hdl "$output/arduino_peer" "$output/bad.hex" "$clock" 1
done
