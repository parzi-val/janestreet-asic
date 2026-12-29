#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

if (($# > 1)); then
    echo "Usage: $0 [standard-cell-liberty]" >&2
    exit 2
fi
ethernet=experiments/ethernet-10base-t
experiment=experiments/shared-usb-ethernet
build_dir=build/shared-usb-ethernet-results
mkdir -p "$build_dir"
python3 "$ethernet/vectors.py" "$build_dir"

sources=("$experiment/dual_receiver.v" "$ethernet/ethernet_rx.v"
         experiments/autonomous-usb/usb_in_nak.v experiments/edge-recovery/edge_sampler.v)
bench_sources=("$ethernet/ethernet_tx.v" "$ethernet/tb_ethernet.sv")
abc=abc
if [[ -n ${YOSYS_ABC:-} ]]; then
    abc="abc -exe \"$YOSYS_ABC\""
fi

for variant in independent shared; do
    sources_rtl=("${sources[@]}")
    parameter=1
    if [[ $variant == independent ]]; then
        sources_rtl+=(-DDUAL_RECEIVER_INDEPENDENT_CRC)
        parameter=0
    fi

    echo "$variant RTL"
    iverilog -g2012 -Wall -Wno-timescale -DDUAL_RECEIVER -I "$ethernet" -I "$experiment" -s tb_ethernet \
        -o "$build_dir/$variant-rtl.vvp" "${sources_rtl[@]}" "${bench_sources[@]}"
    (cd "$build_dir" && vvp "$variant-rtl.vvp")

    synth="read_verilog -I$ethernet ${sources[*]}; chparam -set SHARED_CRC $parameter dual_receiver; synth -top dual_receiver -flatten -noabc; delete t:\$scopeinfo"
    yosys -Q -T -p "$synth; $abc; clean; check -assert; stat; write_verilog -noattr $build_dir/$variant.v" \
        > "$build_dir/$variant-generic.log"

    echo "$variant generic netlist"
    iverilog -g2012 -Wall -Wno-timescale -DDUAL_RECEIVER -I "$ethernet" -I "$experiment" -s tb_ethernet \
        -o "$build_dir/$variant-netlist.vvp" "$build_dir/$variant.v" "${bench_sources[@]}"
    (cd "$build_dir" && vvp "$variant-netlist.vvp")

    if (($#)); then
        liberty=$1
        yosys -Q -T -p "$synth; dfflibmap -liberty \"$liberty\"; $abc -liberty \"$liberty\"; clean; read_liberty -lib \"$liberty\"; check -assert; stat -liberty \"$liberty\"" \
            > "$build_dir/$variant-mapped.log"
    fi
done
