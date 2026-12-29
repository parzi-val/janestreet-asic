#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
ethernet=experiments/ethernet-10base-t
controller=experiments/lookahead-controller
build=build/link-usb-ethernet
mkdir -p "$build"
python3 - "$build" <<'PY'
from pathlib import Path
import sys
from zlib import crc32

destination = Path(sys.argv[1])
header = bytes.fromhex("ffffffffffff 020000000001 88b5")
for name, length, minimum in (("short", 33, 60), ("odd", 511, 511), ("full", 512, 512), ("overflow", 513, 513)):
    body = (header + bytes((index * 71 + 23) % 256 for index in range(length - len(header)))).ljust(minimum, b"\0")
    frame = b"\x55" * 7 + b"\xd5" + body + crc32(body).to_bytes(4, "little")
    (destination / f"{name}.hex").write_text("".join(f"{byte:02x}\n" for byte in frame))
PY

models=(portable sram)
if (($#)); then models=("$@"); fi
sed 's/candidate_core core/resident_controller core/' shared/tt_um_js_protocol_emulator.v > "$build/top.v"
for model in "${models[@]}"; do
    args=(-DAUTONOMOUS_USB -DAUTONOMOUS_ETHERNET -DRESIDENT_CONTROLLER -DTT_HOST_BYTE_FRAMES -DTT_HOST_FIFO_EXCHANGE)
    files=("$build/top.v" lead/rtl/*.v "$controller"/*.v experiments/shifter/rtl/*.v
           experiments/edge-recovery/edge_sampler.v experiments/autonomous-usb/usb_in_nak.v
           "$ethernet"/ethernet_{host,rx,tx}.v)
    case $model in
        portable) ;;
        sram|ihp)
            if [[ ! -f $build/models/RM_IHPSG13_1P_256x16_c2_bm_bist.v ]]; then
                python3 evaluation/fetch_sram_models.py --output "$build/models"
            fi
            args+=(-DRULES_IHP_SRAM -DFUNCTIONAL)
            files+=("$build"/models/*.v)
            if [[ $model == ihp ]]; then
                args+=(-DIHP_CONTROLLER_GATE)
                cells=${IHP_CELL_MODELS:?Set IHP_CELL_MODELS to the IHP functional Verilog model directory}
                files+=("$cells/sg13cmos5l_stdcell.v" "$cells/sg13cmos5l_udp.v")
            fi
            ;;
        --routed)
            replay=build/resident-pin-rules/lookahead/fifo-exchange/short-host/replay
            top=tt_um_js_protocol_emulator_resident_pin_rules
            args=(-DFUNCTIONAL -DREACTIVE_TOP=$top)
            files=("$replay/netlist.v" "$replay/functional_cells.v" "$replay/cells/sg13cmos5l_udp.v" "$replay"/models/*.v)
            ;;
        *) echo "Expected portable, sram, ihp or --routed, got $model" >&2; exit 1 ;;
    esac
    iverilog -g2012 -I "$ethernet" "${args[@]}" -s tb_ethernet_host -o "$build/ethernet.vvp" \
        "$ethernet/tb_ethernet_host.sv" "${files[@]}"
    (cd "$build"; vvp ethernet.vvp)
    iverilog -g2012 -I "$ethernet" "${args[@]}" -s tb_usb_reply -o "$build/usb.vvp" \
        experiments/usb-ls-in-nak/tb_usb_reply.sv "${files[@]}"
    vvp "$build/usb.vvp" +autonomous_usb +reply_stuffed_token +ppm=-15000 +valid_eop_ps=680000
done
