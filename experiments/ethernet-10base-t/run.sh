#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# -gt 1 || (${1:-} != "" && ${1:-} != "--synth") ]]; then
    echo "Usage: $0 [--synth]" >&2
    exit 2
fi
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT
python3 - "$build_dir" <<'PY'
import pathlib
import sys
import zlib

# Broadcast Ethernet II frame, local source, IPv4 EtherType and a minimum
# IPv4 header with no payload. Ethernet zero padding brings it to 60 bytes.
body = bytes.fromhex(
    "ffffffffffff 020000000001 0800"
    "450000140001000040018eb1c0000201c6336402"
).ljust(60, b"\0")
long_body = body[:14] + bytes((index * 73 + 39) % 256 for index in range(1500))

def save(name, payload):
    fcs = zlib.crc32(payload).to_bytes(4, "little")
    vector = b"\x55" * 7 + b"\xd5" + payload + fcs
    path = pathlib.Path(sys.argv[1]) / name
    path.write_text("".join(f"{value:02x}\n" for value in vector))

save("short.hex", body)
save("long.hex", long_body)
PY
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
