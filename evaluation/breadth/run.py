"""Exercise uploaded firmware through external pins on the frozen hybrid RTL."""
import argparse
import json
from hashlib import sha256
from pathlib import Path
import subprocess
import sys

from firmware import programs
from peers import vectors

root = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(root), str(root / 'evaluation')]
from experiments.reactive.tools.assemble import assemble
from fetch_sram_models import fetch
from hybrid import filelist


def run(*args):
    return subprocess.run(['evaluation/hdl', *args], cwd=root, check=True, timeout=180,
                          text=True, stdout=subprocess.PIPE).stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--store', choices=['portable', 'sram'], default='portable')
    parser.add_argument('--seed', type=int, default=2917)
    parser.add_argument('names', nargs='*', help='subset of programs')
    args = parser.parse_args()
    if args.store == 'sram':
        fetch(root / 'build/sram-models')
    folder = root / 'build/breadth' / args.store
    folder.mkdir(parents=True, exist_ok=True)
    sources = (root / filelist(folder, args.store == 'sram')).read_text().splitlines()
    sources = [line.replace('+define+', '-D') for line in sources]
    sim = folder / 'peer.vvp'
    run('iverilog', '-g2012', '-DBREADTH', '-DHYBRID_BENCH', '-s', 'tb_reactive',
        '-o', sim, *sources, 'experiments/reactive/tests/tb_reactive.sv')
    images = programs()
    failed = []
    evidence = []
    for name in args.names or images:
        for mhz in (30, 60):
            words = list(assemble(images[name], mhz*1_000_000))
            base = folder / f'{name}-{mhz}'
            base.with_suffix('.asm').write_text(images[name])
            image = base.with_suffix('.hex')
            image.write_text(''.join(f'{word:04x}\n' for word in words))
            total = 0
            for proto, idle, rows, events in vectors(mhz, args.seed):
                if proto != name:
                    continue
                path = folder / f'{name}-{mhz}-{total}'
                trace = path.with_suffix('.trace')
                trace.write_text(f'{idle:x}\n100 {idle:x} -1\n' + ''.join(
                    f'{row[0]} {row[1]:x} {row[2] if len(row)>2 else -1}\n' for row in rows))
                oracle = path.with_suffix('.expected')
                oracle.write_text(''.join(f'{word:x}\n' for word in events))
                success = True
                try:
                    out = run('vvp', sim, f'+trace={trace}', f'+program={image}', f'+expected={oracle}')
                except subprocess.CalledProcessError as error:
                    success = False
                    out = error.stdout
                path.with_suffix('.log').write_text(out)
                passed = success and out.startswith('PASS ') and 'FATAL' not in out
                evidence.append(dict(name=name, clock_mhz=mhz, store=args.store, seed=args.seed,
                                     trial=total, passed=passed, words=len(words),
                                     program_sha256=sha256(image.read_bytes()).hexdigest()))
                if not passed:
                    print('FAIL', path.name, out[:160], flush=True)
                    failed.append(path.name)
                total += 1
            if total != 3:
                raise ValueError(f'{name}: expected three vectors, saw {total}')
            print(name, mhz, 'MHz', len(words), 'words', total, 'vectors', flush=True)
    (folder / 'results.json').write_text(json.dumps(evidence, indent=2) + '\n')
    if failed:
        raise SystemExit(f'Failures: {failed}')
    print('PASS', args.store, len(args.names or images), 'profiles at 30 and 60 MHz')


if __name__ == '__main__':
    main()
