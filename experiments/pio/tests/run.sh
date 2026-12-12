#!/bin/sh
set -eu

pio_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
workspace=$(CDPATH='' cd -- "$pio_dir/../.." && pwd -P)
build="$pio_dir/tests/.build"
runner=${HDL_RUNNER-"$workspace/evaluation/hdl"}
cd "$workspace"
mkdir -p "$build"

hdl() {
    if [ -n "$runner" ]; then
        "$runner" "$@"
    else
        "$@"
    fi
}

for fixture in respond block; do
    python3 "$pio_dir/tools/assemble.py" "$pio_dir/tests/programs/$fixture.asm" \
        -o "$build/$fixture.hex"
done
hdl iverilog -g2012 -s tb_lanes -o "$build/lanes.vvp" \
    "$pio_dir"/rtl/*.v "$pio_dir/tests/tb_lanes.sv"
hdl vvp "$build/lanes.vvp" "+respond=$build/respond.hex" "+block=$build/block.hex"
