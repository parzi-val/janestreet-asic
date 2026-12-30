#!/usr/bin/env bash
set -euo pipefail
out=$1
src=evaluation/devices
drivers=build/active/drivers
verilator --cc -DSYNTHESIS -Wno-TIMESCALEMOD --top-module tt_um_js_protocol_emulator \
  --Mdir "$out/obj" -f "$out/hybrid.f"
cc -std=c11 -O2 -I"$src/kernel" -c "$drivers/mdio-bitbang.c" -o "$out/mdio.o"
inc=/usr/share/verilator/include
c++ -std=c++17 -O2 -I"$src" -I"$drivers" -I"$out/obj" -I"$inc" -I"$inc/vltstd" \
  "$src/peer.cpp" "$drivers/DHT.cpp" "$out/mdio.o" "$out"/obj/*.cpp \
  "$inc/verilated.cpp" "$inc/verilated_threads.cpp" -pthread -o "$out/peer"
for mhz in 30 60; do
  "$out/peer" "$mhz" "$out/dht22-$mhz.hex" "$out/mdio-$mhz.hex"
done
