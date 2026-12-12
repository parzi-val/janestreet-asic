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
    python3 evaluation/fetch_sram_models.py 2>&1 | tee "$logs/models.log"
fi
python3 reactive/tests/verify.py "$@" 2>&1 | tee "$logs/pins.log"
python3 reactive/holdout/run.py "$@" 2>&1 | tee "$logs/rc5.log"
bash reactive/tests/arduino.sh "$@" 2>&1 | tee "$logs/onewire.log"
