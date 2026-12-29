#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 0 && ( $# != 4 || $1 != routed ) ]]; then
    echo "usage: bash lead/review.sh [routed NETLIST REPLAY_DIRECTORY PDK_CELLS]" >&2
    exit 2
fi
cd "$(dirname "$0")/.."
d=build/review-${1:-rtl}
mkdir -p "$d"
sed 's/candidate_core core/resident_controller core/' shared/tt_um_js_protocol_emulator.v > "$d/top.v"
files=(-DRESIDENT_CONTROLLER -DTT_HOST_BYTE_FRAMES -DTT_HOST_FIFO_EXCHANGE "$d/top.v" lead/rtl/*.v lead/link/*.v experiments/shifter/rtl/*.v)
if [[ ${1:-} == routed ]]; then
  top=tt_um_js_protocol_emulator_resident_pin_rules
  files=(-DFUNCTIONAL -DREACTIVE_TOP=$top -DRESIDENT_TOP=$top "$2" "$3/functional_cells.v" "$4/sg13cmos5l_udp.v" "$3"/models/*.v)
fi
python3 -m lead.compiler uart-rx --baud 115200 >"$d/uart.txt"
iverilog -g2012 -s tb_rules -o "$d/uart" lead/tb_rules.sv "${files[@]}"
for opts in +isolated +following; do
  echo "$opts"
  vvp "$d/uart" +uart_test +uart_bit_clocks=521 "+uart_program=$d/uart.txt" +noise_probe "$opts"
done
for hz in 60000000 30000000; do
  python3 lead/board/autonomous_link.py "$hz" >"$d/link.cfg"
  iverilog -g2012 -DREVIEW_PROBES -DAUTONOMOUS_LINK -Ptb_reactive.CLOCK_HZ="$hz" -s tb_reactive -o "$d/link" experiments/reactive/tests/tb_reactive.sv "${files[@]}"
  delay=$((1500000000/hz))
  # Compare equal fractional offsets at the two clock rates.
  for opts in +rise_ns=0 "+rise_ns=$delay" "+rise_ns=$((2000000000/hz))" +restart; do
    vvp "$d/link" +scenario=review "+program=$d/link.cfg" "$opts"
  done
done
