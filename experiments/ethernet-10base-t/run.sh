#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# -gt 1 || (${1:-} != "" && ${1:-} != "--synth") ]]; then
    echo "Usage: $0 [--synth]" >&2
    exit 2
fi
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT
python3 vectors.py "$build_dir"
sources=(ethernet_tx.v ethernet_rx.v)
if [[ ${1:-} == "--synth" ]]; then
    sources=()
    for module in ethernet_tx ethernet_rx; do
        yosys -Q -T -q -p "read_verilog -I. $module.v; synth -top $module; check -assert; clean" \
            -o "$build_dir/$module.v"
        sources+=("$build_dir/$module.v")
    done
fi
iverilog -g2012 -Wall -Wno-timescale -I . -s tb_ethernet -o "$build_dir/tb" \
    "${sources[@]}" tb_ethernet.sv
cd "$build_dir"
vvp ./tb
