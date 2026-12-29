#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

output=build/resident-formal
mkdir -p "$output"

run_check() {
    local name=$1 query=$2
    local log="$output/$name.log"
    if ! "${YOSYS:-yosys}" -Q -T -s lead/formal/resident.ys \
        -p "$query -show-ports -dump_vcd $output/$name.vcd" > "$log" 2>&1; then
        tail -n 60 "$log" >&2
        printf 'FAIL %s (%s)\n' "$name" "$log" >&2
        return 1
    fi
    printf 'PASS %s\n' "$name"
}

cover() {
    local name=$1 steps=$2
    # A counterexample to a perpetually false cover signal is a witness.
    run_check "$name" "sat -falsify -prove $name 0 -seq $steps -set-assumes \
        -set rst_n 1 -set-at 1 rst_n 0 -timeout 30"
}

run_check safety 'sat -verify -prove-asserts -set-assumes -seq 1 -tempinduct -maxsteps 6 -timeout 30'
cover cover_tx_full 6
cover cover_stop_0 6
cover cover_stop_1 6
cover cover_contention 8
cover cover_rx_byte 14
