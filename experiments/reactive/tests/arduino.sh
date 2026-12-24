#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../../.." && pwd -P)
cd "$root"
output=build/reactive/arduino
store=portable
if [ "${1:-}" = "--sram" ]; then
    output=build/reactive/arduino-sram
    store=sram
elif [ "$#" -ne 0 ]; then
    echo "usage: $0 [--sram]" >&2
    exit 2
fi
sh experiments/reactive/tests/arduino/build_peer.sh "$store" "$output" experiments/reactive/tests/arduino_peer.cpp
for clock in 60 30; do
    python3 experiments/reactive/tools/assemble.py experiments/reactive/examples/onewire_sensor.asm \
        -o "$output/normal.hex" --clock-hz "${clock}000000"
    python3 experiments/reactive/tools/assemble.py experiments/reactive/examples/onewire_sensor.asm \
        -o "$output/bad.hex" --clock-hz "${clock}000000" -D SCRATCH_CRC=0x1d
    evaluation/hdl "$output/arduino_peer" "$output/normal.hex" "$clock" 0
    evaluation/hdl "$output/arduino_peer" "$output/bad.hex" "$clock" 1
done
