#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build=$(mktemp -d .test.XXXXXXXX)
trap 'rm -rf "$build"' EXIT

hdl() {
    if [ -n "${HDL_RUNNER:-}" ]; then
        "$HDL_RUNNER" "$@"
    else
        "$@"
    fi
}

hdl iverilog -g2012 -Wall -Wno-timescale -s protocols_tb -o "$build/test.vvp" \
    rtl/candidate_core.v tests/protocols_tb.v
for clock_mhz in 60 30; do
    clock_hz=$((clock_mhz * 1000000))
    bit_clocks=$(((clock_hz + 57600) / 115200))
    run() {
        python3 tools/assemble.py "examples/$1.asm" -o "$build/image.hex" --clock-hz "$clock_hz"
        local words
        words=$(wc -l < "$build/image.hex" | tr -d '[:space:]')
        hdl vvp "$build/test.vvp" "+scenario=$2" "+mode=$3" "+clock_mhz=$clock_mhz" \
            "+bit_clocks=$bit_clocks" "+words=$words" "+image=$build/image.hex"
    }
    run uart_tx 0 0
    run uart_rx 1 0
    for mode in 0 1 2 3; do
        run "spi_mode$mode" 2 "$mode"
    done
    for scenario in 3 4 5; do
        run i2c_read "$scenario" 0
    done
done
