#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/../../../.." && pwd -P)
cd "$root"
if [ "$#" -lt 3 ]; then
    echo "usage: $0 portable|sram output-directory peer-source [compiler arguments]" >&2
    exit 2
fi
store=$1
output=$2
shift 2
library=build/reactive/OneWire
revision=72249e22ef9092b0750e303d266199965a89e500

mkdir -p "$output" "$(dirname -- "$library")"
if [ ! -d "$library/.git" ]; then
    git clone --depth 1 --branch v2.3.8 https://github.com/PaulStoffregen/OneWire.git "$library"
fi
[ "$(git -C "$library" rev-parse HEAD)" = "$revision" ]
git -C "$library" diff --exit-code HEAD -- OneWire.cpp OneWire.h util

verilate() {
    evaluation/hdl verilator --cc --top-module tt_um_js_protocol_emulator --Mdir "$output/obj" "$@"
}
if [ -n "${HYBRID_FILELIST:-}" ]; then
    verilate -DSYNTHESIS -Wno-TIMESCALEMOD -f "$HYBRID_FILELIST"
    set -- -DHYBRID_BENCH "$@"
elif [ -n "${DEMO_RTL_FILELIST:-}" ]; then
    verilate -f "$DEMO_RTL_FILELIST"
else
    sed 's/candidate_core core/reactive_candidate core/' \
        shared/tt_um_js_protocol_emulator.v > "$output/top.v"
    case "$store" in
        portable)
            verilate "$output/top.v" experiments/reactive/rtl/*.v experiments/shifter/rtl/candidate_core.v
            ;;
        sram)
            models=${REACTIVE_SRAM_MODELS:-build/physical-pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_sram/verilog}
            verilate -DREACTIVE_IHP_SRAM -DFUNCTIONAL -DSYNTHESIS -Wno-TIMESCALEMOD \
                "$output/top.v" experiments/reactive/rtl/*.v experiments/shifter/rtl/candidate_core.v \
                "$models/RM_IHPSG13_1P_256x16_c2_bm_bist.v" "$models/RM_IHPSG13_1P_core_behavioral_bm_bist.v"
            ;;
        *) echo "Unknown program store: $store" >&2; exit 2 ;;
    esac
fi

evaluation/hdl c++ -std=c++17 -O1 -DARDUINO=100 \
    -Iexperiments/reactive/tests/arduino -I"$library" -I"$output/obj" \
    -I/usr/share/verilator/include -I/usr/share/verilator/include/vltstd \
    experiments/reactive/tests/arduino/board.cpp "$library/OneWire.cpp" "$output"/obj/*.cpp \
    /usr/share/verilator/include/verilated.cpp /usr/share/verilator/include/verilated_threads.cpp \
    "$@" -pthread -o "$output/arduino_peer"
