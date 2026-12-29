#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../.."
experiment=experiments/usb-ls-in-nak
model=portable
compiler_args=(-g2012)
if [[ "${1:-}" == --sram && $# == 1 ]]; then
    model=sram
    macro=RM_IHPSG13_1P_256x16_c2_bm_bist
    model_dir=build/sram-models
    compiler_args+=(-DREACTIVE_IHP_SRAM -DFUNCTIONAL
        "$model_dir/$macro.v" "$model_dir/RM_IHPSG13_1P_core_behavioral_bm_bist.v")
elif (( $# != 0 )); then
    echo "Usage: $0 [--sram]" >&2
    exit 2
fi

output="build/usb-ls-in-nak/$model"
mkdir -p "$output"
python3 experiments/reactive/tools/assemble.py "$experiment/receive.asm" -o "$output/receive.hex"
python3 experiments/shifter/tools/assemble.py "$experiment/nak.asm" -o "$output/nak.hex"
sed 's/candidate_core core/reactive_candidate core/' shared/tt_um_js_protocol_emulator.v > "$output/top.v"
if [[ -n ${HYBRID_FILELIST:-} ]]; then
    evaluation/hdl iverilog -g2012 -DHYBRID_BENCH -s tb_usb_reply -o "$output/usb.vvp" \
        -f "$HYBRID_FILELIST" "$experiment/tb_usb_reply.sv"
else
evaluation/hdl iverilog "${compiler_args[@]}" -s tb_usb_reply -o "$output/usb.vvp" \
    "$experiment/tb_usb_reply.sv" "$output/top.v" \
    experiments/reactive/rtl/reactive_candidate.v experiments/reactive/rtl/reactive_engine.v \
    experiments/shifter/rtl/candidate_core.v
fi
for rate in -500 0 500; do
    evaluation/hdl vvp "$output/usb.vvp" "+ppm=$rate" \
        "+receive=$output/receive.hex" "+nak=$output/nak.hex"
done
