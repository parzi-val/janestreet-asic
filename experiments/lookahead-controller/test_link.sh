#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dir=build/auto
mkdir -p "$dir"
sed 's/candidate_core core/resident_controller core/' shared/tt_um_js_protocol_emulator.v > "$dir/top.v"
for model in portable sram; do
    args=(-DRESIDENT_CONTROLLER -DTT_HOST_BYTE_FRAMES -DTT_HOST_FIFO_EXCHANGE)
    files=("$dir/top.v" lead/rtl/*.v experiments/lookahead-controller/*.v experiments/shifter/rtl/*.v)
    if [[ $model == sram ]]; then
        python3 evaluation/fetch_sram_models.py --output "$dir/models"
        args+=(-DRULES_IHP_SRAM -DFUNCTIONAL)
        files+=("$dir"/models/*.v)
    fi
    for hz in 60000000 30000000; do
        iverilog -g2012 -DAUTONOMOUS_LINK -Ptb_reactive.CLOCK_HZ="$hz" "${args[@]}" -s tb_reactive -o "$dir/$model.vvp" experiments/reactive/tests/tb_reactive.sv "${files[@]}"
        for test in adaptive training range; do
            vvp "$dir/$model.vvp" "+scenario=$test" +program=none
        done
    done
done
