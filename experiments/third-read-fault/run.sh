#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd -P)
cd "$root"
case "$#:${1:-}" in
    0:) store=portable ;;
    1:--sram) store=sram ;;
    *) echo "usage: $0 [--sram]" >&2; exit 2 ;;
esac

experiment=experiments/third-read-fault
build=build/third-read-fault
output="$build/$store"
library="$build/DallasTemperature"
revision=b548703ee8587482e3bb872454c616a3b0c27b1f
mkdir -p "$output"
if [ ! -d "$library/.git" ]; then
    git clone --depth 1 --branch v4.0.5 \
        https://github.com/milesburton/Arduino-Temperature-Control-Library.git "$library"
fi
[ "$(git -C "$library" rev-parse HEAD)" = "$revision" ]
git -C "$library" diff --exit-code HEAD -- DallasTemperature.cpp DallasTemperature.h

sh reactive/tests/arduino/build_peer.sh "$store" "$output" \
    -I"$library" "$experiment/dallas_peer.cpp" "$library/DallasTemperature.cpp"

for clock in 60 30; do
    for fault in 0 3 5; do
        python3 reactive/tools/assemble.py "$experiment/sensor.asm" --clock-hz "${clock}000000" \
            -D "FAIL_ON_READ=$fault" -o "$output/$clock-$fault.hex"
        evaluation/hdl "$output/arduino_peer" "$output/$clock-$fault.hex" "$clock" "$fault" 0
    done
    evaluation/hdl "$output/arduino_peer" "$output/$clock-3.hex" "$clock" 3 1
done
