"""Replay doc-only firmware submissions through the public hybrid host pins."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import runpy
import subprocess
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT), str(ROOT / 'evaluation')]
from experiments.reactive.tools.assemble import assemble
from fetch_sram_models import fetch
from hybrid import filelist


def hdl(*args):
    return subprocess.run(['evaluation/hdl', *args], cwd=ROOT, text=True, timeout=180,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('teams', nargs='*', default=['amber', 'cobalt', 'jade'])
    parser.add_argument('--store', choices=['portable', 'sram'], default='portable')
    args = parser.parse_args()
    out = ROOT / 'build/holdout' / args.store
    out.mkdir(parents=True, exist_ok=True)
    if args.store == 'sram':
        fetch(ROOT / 'build/sram-models')
    sources = (ROOT / filelist(out, args.store == 'sram')).read_text().splitlines()
    sim = out / 'peer.vvp'
    result = hdl('iverilog', '-g2012', '-DBLIND_REPLIES', '-DHYBRID_BENCH', '-s', 'tb_reactive',
                 '-o', sim, *(s.replace('+define+', '-D') for s in sources),
                 'experiments/reactive/tests/tb_reactive.sv')
    if result.returncode:
        raise SystemExit(result.stdout)
    records = {}
    for team in args.teams:
        folder = HERE / team
        cases = runpy.run_path(str(folder / 'vectors.py'))['cases']
        for mhz in (30, 60):
            groups = {}
            for name, test, idle, rows in cases(mhz):
                if not all(re.fullmatch('[a-zA-Z0-9_.-]+', item) for item in (name, test)):
                    raise ValueError((name, test))
                key = f'{team}-{name}-{mhz}-{test}'
                if key in records or not rows or not 0 <= idle < 256:
                    raise ValueError(key)
                for ticks, levels, expected in rows:
                    if not (ticks > 0 and 0 <= levels < 256 and expected in (-1, 0, 1, 2)):
                        raise ValueError((key, ticks, levels, expected))
                # Pulse spacing encodes SPC data. Ignore the request duration.
                elapsed, samples = 0, []
                for ticks, _, expected in rows:
                    elapsed += ticks
                    if expected in (0, 1):
                        samples.append((elapsed, expected))
                replies = tuple((t - samples[0][0], e) for t, e in samples)
                groups.setdefault(name, []).append(replies)
                image = out / f'{team}-{name}-{mhz}.hex'
                words = list(assemble((folder / (name + '.asm')).read_text(), mhz*1_000_000))
                image.write_text(''.join(f'{w:04x}\n' for w in words))
                trace = out / (key + '.trace')
                trace.write_text(f'{idle:x}\n' + ''.join(f'{n:d} {v:x} {e:d}\n' for n,v,e in rows))
                result = hdl('vvp', sim, f'+trace={trace}', f'+program={image}')
                (out / (key + '.log')).write_text(result.stdout)
                ok = result.returncode == 0 and result.stdout.startswith('PASS ')
                line = result.stdout.splitlines()[0] if result.stdout else 'no output'
                records[key] = dict(passed=ok, words=len(words), result=line,
                                    image=hashlib.sha256(image.read_bytes()).hexdigest())
                print(key, len(words), line, flush=True)
            if len(groups) != 2 or any(len(rows) < 3 or len({r for r in rows if r}) < 2
                                        for rows in groups.values()):
                raise ValueError(f'{team}: need three trials with distinct active replies per program')
    (out / 'results.json').write_text(json.dumps(records, indent=2) + '\n')
    passed = sum(r['passed'] for r in records.values())
    print(f'{passed}/{len(records)} passed on {args.store}')
    return int(not records or passed != len(records))


if __name__ == '__main__':
    sys.exit(main())
