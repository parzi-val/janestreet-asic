#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd -P)
cd "$root"

usage() {
    printf 'Usage: %s [--sram] [--fault bad-crc|silent] [--read 0..5] [--retries 0|1]\n' "$0"
}

store=portable
fault_kind=bad-crc
fault_read=3
retries=0
single_profile=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        --sram)
            store=sram
            shift
            ;;
        --fault|--read|--retries)
            if [ "$#" -lt 2 ]; then usage >&2; exit 2; fi
            case "$1" in
                --fault) fault_kind=$2 ;;
                --read) fault_read=$2 ;;
                --retries) retries=$2 ;;
            esac
            single_profile=true
            shift 2
            ;;
        --help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done
case "$fault_kind:$fault_read:$retries" in
    bad-crc:[0-5]:[01]|silent:[0-5]:[01]) ;;
    *) usage >&2; exit 2 ;;
esac

experiment=experiments/third-read-fault
build=build/third-read-fault
output="$build/$store"
library="$build/DallasTemperature"
revision=b548703ee8587482e3bb872454c616a3b0c27b1f
mkdir -p "$output"
if [ ! -d "$library/.git" ]; then
    git clone --depth 1 --branch v4.0.5 \
        https://github.com/milesburton/Arduino-Temperature-Control-Library.git "$library"
fi
[ "$(git -C "$library" rev-parse HEAD)" = "$revision" ]
git -C "$library" diff --exit-code HEAD -- DallasTemperature.cpp DallasTemperature.h

sh reactive/tests/arduino/build_peer.sh "$store" "$output" \
    -I"$library" "$experiment/dallas_peer.cpp" "$library/DallasTemperature.cpp"

run_profile() {
    profile_kind=$1
    profile_read=$2
    profile_retries=$3
    case "$profile_kind" in
        bad-crc) mode=0 ;;
        silent) mode=1 ;;
    esac
    image="$output/$clock-$profile_kind-$profile_read.hex"
    python3 reactive/tools/assemble.py "$experiment/sensor.asm" --clock-hz "${clock}000000" \
        -D "FAIL_ON_READ=$profile_read" -D "FAULT_KIND=$mode" -o "$image"
    evaluation/hdl "$output/arduino_peer" "$image" "$clock" "$profile_kind" "$profile_read" "$profile_retries"
}

for clock in 60 30; do
    if [ "$single_profile" = true ]; then
        run_profile "$fault_kind" "$fault_read" "$retries"
    else
        run_profile bad-crc 0 0
        for kind in bad-crc silent; do
            run_profile "$kind" 3 0
            run_profile "$kind" 3 1
            run_profile "$kind" 5 0
        done
    fi
done
