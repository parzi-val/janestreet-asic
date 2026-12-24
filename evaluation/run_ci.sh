#!/usr/bin/env bash
set -euo pipefail

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
cd "$root"

store=${1:-portable}
case "$store" in
    portable) set -- ;;
    sram) set -- --sram ;;
    *)
        echo "Usage: $0 [portable|sram]" >&2
        exit 2
        ;;
esac

logs="build/ci/$store"
mkdir -p "$logs"
if [[ "$store" == sram ]]; then
    export REACTIVE_SRAM_MODELS="$root/$logs/models"
    python3 evaluation/fetch_sram_models.py --output "$REACTIVE_SRAM_MODELS" 2>&1 | tee "$logs/models.log"
fi
python3 experiments/reactive/tests/verify.py "$@" 2>&1 | tee "$logs/pins.log"
python3 experiments/reactive/holdout/run.py "$@" 2>&1 | tee "$logs/rc5.log"
bash experiments/reactive/tests/arduino.sh "$@" 2>&1 | tee "$logs/onewire.log"
