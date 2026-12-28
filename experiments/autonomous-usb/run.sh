#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
experiment=experiments/autonomous-usb
controller=experiments/lookahead-controller
build=build/autonomous-usb
mkdir -p "$build"

models=(portable sram)
if (($#)); then models=("$@"); fi
for model in "${models[@]}"; do
    case $model in
        portable|sram)
            sed 's/candidate_core core/resident_controller core/' shared/tt_um_js_protocol_emulator.v > "$build/top.v"
            args=(-DAUTONOMOUS_USB -DRESIDENT_CONTROLLER -DTT_HOST_BYTE_FRAMES -DTT_HOST_FIFO_EXCHANGE)
            files=("$build/top.v" lead/rtl/*.v "$controller"/*.v experiments/shifter/rtl/*.v
                   experiments/edge-recovery/edge_sampler.v "$experiment/usb_in_nak.v")
            if [[ $model == sram ]]; then
                if [[ ! -f $build/models/RM_IHPSG13_1P_256x16_c2_bm_bist.v ]]; then
                    python3 evaluation/fetch_sram_models.py --output "$build/models"
                fi
                args+=(-DRULES_IHP_SRAM -DFUNCTIONAL)
                files+=("$build"/models/*.v)
            fi
            ;;
        --routed)
            replay=build/resident-pin-rules/lookahead/fifo-exchange/short-host/replay
            top=tt_um_js_protocol_emulator_resident_pin_rules
            args=(-DFUNCTIONAL -DREACTIVE_TOP=$top)
            files=("$replay/netlist.v" "$replay/functional_cells.v"
                   "$replay/cells/sg13cmos5l_udp.v" "$replay"/models/*.v)
            model=routed
            ;;
        *) echo "Expected portable, sram, or --routed, got $model" >&2; exit 1 ;;
    esac
    iverilog -g2012 "${args[@]}" -s tb_usb_reply -o "$build/$model.vvp" \
        experiments/usb-ls-in-nak/tb_usb_reply.sv "${files[@]}"
    for eop in 0 680000; do
        for ppm in -15000 -500 0 500 15000; do
            echo "$model low-speed USB at $ppm ppm, delimiter override ${eop} ps"
            if ((eop)); then
                vvp "$build/$model.vvp" +autonomous_usb "+ppm=$ppm" "+valid_eop_ps=$eop"
            else
                vvp "$build/$model.vvp" +autonomous_usb "+ppm=$ppm"
            fi
        done
    done
    for target in reply_address_1 reply_stuffed_token; do
        vvp "$build/$model.vvp" +autonomous_usb "+$target" +ppm=15000 +valid_eop_ps=680000
    done
done
