set -eu
set -o pipefail

work=/tmp/tt-physical
project=$work/project
results=$work/results
run=$project/runs/wokwi
top=tt_um_js_protocol_emulator_shifter
export PDK=ihp-sg13cmos5l
export PDK_ROOT=$work/pdk
export QT_QPA_PLATFORM=offscreen
export PYTHONPATH=/host_librelane
pdk_revision=e73adb4045731ddec21634146d536380057f6a26
tools_revision=a329b99ef7e38e8c7953c06e2a02fb94bf67dbdd

mkdir -p "$run" "$results"

finish() {
    rc=$?
    set +e
    if [ -d "$run/final" ]; then
        cp -R "$run/final" "$results/final"
    fi
    if [ -f "$run/resolved.json" ]; then
        cp "$run/resolved.json" "$results/resolved.json"
    fi
    if [ -d "$project/tt/precheck/reports" ]; then
        cp -R "$project/tt/precheck/reports" "$results/precheck"
    fi
    echo "$rc" > "$results/exit-code.txt"
    tar czf /tmp/shifter-artifacts.tar.gz -C "$results" .
    echo "PHYSICAL: job exit $rc"
    exit "$rc"
}
trap finish EXIT
exec 2>&1

cp -R /input/src "$project/src"
cp /input/info.yaml "$project/info.yaml"
cd "$project"

echo 'PHYSICAL: acquiring pinned tool configuration and process files'
mkdir tt
python3 - "$tools_revision" <<'PY'
import io
import sys
import tarfile
from pathlib import Path
from urllib.request import urlopen

archive = f"https://codeload.github.com/TinyTapeout/tt-support-tools/tar.gz/{sys.argv[1]}"
with urlopen(archive, timeout=120) as response:
    data = response.read()
with tarfile.open(fileobj=io.BytesIO(data)) as tar:
    for item in tar:
        _, _, name = item.name.partition("/")
        if not name:
            continue
        item.name = name
        tar.extract(item, Path("tt"), filter="data")
PY
version=$(python3 -m librelane --bare-version)
[ "$version" = 3.1.0rc1 ]
echo "PHYSICAL: LibreLane $version"
ciel enable --pdk-root "$PDK_ROOT" --pdk "$PDK" "$pdk_revision"

echo 'PHYSICAL: starting 60 MHz Tiny Tapeout place-and-route'
python3 -m librelane --pdk "$PDK" --pdk-root "$PDK_ROOT" --manual-pdk \
    --jobs 4 --run-tag wokwi --force-run-dir "$run" --condensed src/config_merged.json \
    | tee "$results/librelane.log"

echo 'PHYSICAL: preparing Tiny Tapeout precheck inputs'
checks=$project/precheck_inputs
mkdir "$checks"
cp "$run/final/gds/$top.gds" "$checks/"
cp "$run/final/lef/$top.lef" "$checks/"
cp "$run/final/nl/$top.nl.v" "$checks/$top.v"

# The Nix image lacks the conventional ELF interpreter path used by uv and
# its standalone CPython packages. Expose the image's own runtime inside this
# disposable sandbox.
python3 - <<'PY'
from pathlib import Path

store = Path("/nix/store")
lib64 = Path("/lib64")
lib64.mkdir(exist_ok=True)
glibc = next(store.glob("*-glibc-*/lib/ld-linux-x86-64.so.2")).parent
gcc = next(store.glob("*-gcc-*-lib/lib/libstdc++.so.6")).parent
compression = next(store.glob("*-zlib-*/lib/libz.so.1"))
xml = next(store.glob("*-expat-*/lib/libexpat.so.1"))
for source in (*glibc.glob("*.so*"), *gcc.glob("*.so*"), compression, xml):
    alias = lib64 / source.name
    if not alias.exists() and not alias.is_symlink():
        alias.symlink_to(source)
lib = Path("/lib")
if not lib.exists() and not lib.is_symlink():
    lib.symlink_to(lib64, target_is_directory=True)
PY

mkdir "$work/uv"
python3 - "$work/uv" <<'PY'
import io
import sys
import tarfile
from urllib.request import urlopen

url = "https://github.com/astral-sh/uv/releases/download/0.10.0/uv-x86_64-unknown-linux-gnu.tar.gz"
with urlopen(url, timeout=60) as response:
    data = response.read()
with tarfile.open(fileobj=io.BytesIO(data)) as tar:
    tar.extractall(sys.argv[1], filter="data")
PY
uv=$work/uv/uv-x86_64-unknown-linux-gnu/uv
cd "$project/tt/precheck"
echo 'PHYSICAL: running the official Tiny Tapeout precheck suite'
LD_LIBRARY_PATH="/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
    "$uv" run --isolated --no-project --python 3.12 --with-requirements requirements.txt \
    python precheck.py --gds "$checks/$top.gds" --tech "$PDK" | tee "$results/precheck.log"
