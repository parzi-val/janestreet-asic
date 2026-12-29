#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dir=build/auto
mkdir -p "$dir"
sed 's/candidate_core core/resident_controller core/' shared/tt_um_js_protocol_emulator.v > "$dir/top.v"
models=(portable sram)
if [[ ${1:-} == --routed ]]; then models=(routed); fi
for model in "${models[@]}"; do
    args=(-DRESIDENT_CONTROLLER -DTT_HOST_BYTE_FRAMES -DTT_HOST_FIFO_EXCHANGE)
    files=("$dir/top.v" lead/rtl/*.v experiments/lookahead-controller/*.v experiments/shifter/rtl/*.v)
    if [[ $model == routed ]]; then
        replay=build/resident-pin-rules/lookahead/fifo-exchange/short-host/replay
        top=tt_um_js_protocol_emulator_resident_pin_rules
        args=(-DFUNCTIONAL -DREACTIVE_TOP=$top)
        files=("$replay/netlist.v" "$replay/functional_cells.v" "$replay/cells/sg13cmos5l_udp.v" "$replay"/models/*.v)
    elif [[ $model == sram ]]; then
        python3 evaluation/fetch_sram_models.py --output "$dir/models"
        args+=(-DRULES_IHP_SRAM -DFUNCTIONAL)
        files+=("$dir"/models/*.v)
    fi
    for hz in 60000000 30000000; do
        python3 lead/board/autonomous_link.py "$hz" > "$dir/$hz.cfg"
        iverilog -g2012 -DAUTONOMOUS_LINK -Ptb_reactive.CLOCK_HZ="$hz" "${args[@]}" -s tb_reactive -o "$dir/$model.vvp" experiments/reactive/tests/tb_reactive.sv "${files[@]}"
        tests=(adaptive training range recovery silence_edge stop_edge)
        if [[ $model != routed ]]; then tests+=(stress overlap reset); fi
        if [[ ${1:-} == --silence-edge ]]; then tests=(silence_edge); fi
        if [[ ${1:-} == --stop-edge ]]; then tests=(stop_edge); fi
        for test in "${tests[@]}"; do
            vvp "$dir/$model.vvp" "+scenario=$test" "+program=$dir/$hz.cfg"
        done
    done
done
