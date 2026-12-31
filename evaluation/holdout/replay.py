"""Run the 60 MHz reply trials against the reference routed netlist."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'evaluation'))
from fetch_sram_models import MODELS, fetch
from run import functional_cell_models

TOP = 'tt_um_js_protocol_emulator_resident_pin_rules'
REFERENCE = 'c8cc92e503e6b41c3e7856057fe4053d95acf99534518b046a885d6d0595c835'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('netlist', type=Path)
    parser.add_argument('cells', type=Path)
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    if sha256(args.netlist.read_bytes()).hexdigest() != REFERENCE:
        parser.error('Expected the reference hybrid from Tiny Tapeout run 52702554854')
    source = ROOT / 'build/holdout/sram'
    records = json.loads((source / 'results.json').read_text())
    trials = sorted(key for key in records if '-60-' in key)
    if len(trials) != 23 or not all(records[key]['passed'] for key in trials):
        parser.error('First run the full SRAM holdout suite')
    out = ROOT / 'build/holdout/routed'
    out.mkdir(parents=True, exist_ok=True)
    models = ROOT / 'build/sram-models'
    fetch(models)
    cells = functional_cell_models(args.cells.resolve(), out, strip_specify=True)
    sim = out / 'peer.vvp'
    subprocess.run(['iverilog', '-g2012', '-DHYBRID_BENCH', '-DBLIND_REPLIES',
                    '-DREACTIVE_TOP=' + TOP, '-DFUNCTIONAL', '-s', 'tb_reactive',
                    '-o', sim, args.netlist.resolve(), *cells, *(models / m for m in MODELS),
                    'experiments/reactive/tests/tb_reactive.sv'], cwd=ROOT, check=True)

    def replay(key):
        image = source / (key.split('-60-')[0] + '-60.hex')
        if sha256(image.read_bytes()).hexdigest() != records[key]['image']:
            raise ValueError(f'Firmware changed since RTL trial: {image}')
        trace = source / (key + '.trace')
        job = subprocess.run(['vvp', sim, f'+trace={trace}', f'+program={image}'],
                             cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             text=True, timeout=1800)
        (out / (key + '.log')).write_text(job.stdout)
        line = job.stdout.partition('\n')[0]
        print(key, line, flush=True)
        return job.returncode == 0 and line.startswith('PASS ') and line == records[key]['result']

    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        passed = sum(pool.map(replay, trials))
    print(f'{passed}/{len(trials)} matched RTL on gates')
    return int(passed != len(trials))


if __name__ == '__main__':
    sys.exit(main())
