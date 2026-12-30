"""Build the unchanged upstream drivers and simulate their physical pin accesses."""
import argparse
import hashlib
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).parent.resolve()
sys.path[:0] = [str(ROOT), str(ROOT / 'evaluation')]
from download import read_url
from fetch_sram_models import fetch
from hybrid import filelist
from experiments.reactive.tools.assemble import assemble

DHT = 'https://raw.githubusercontent.com/adafruit/DHT-sensor-library/2295fe471c38d5e649a7b68cecccc42193c8e41c/'
LINUX = 'https://raw.githubusercontent.com/torvalds/linux/v6.12/drivers/net/mdio/'
SOURCES = {
    'DHT.cpp': (DHT, '244dcbf3a69b2f70fcef39632a3dd65f3af9869142ea93d6bb9dd99a54f7a6fd'),
    'DHT.h': (DHT, '14959c77cc5addce51585dd014dc8b3aec089bde2469e44dfa288f026ec8fae9'),
    'mdio-bitbang.c': (LINUX, '65e6328c5a37f89d4524fd9ab1fdf28ecfa49d298b871be9d89b0a3054da7747'),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--store', choices=['portable', 'sram'], default='portable')
    args = parser.parse_args()
    out = ROOT / 'build/active' / args.store
    out.mkdir(parents=True, exist_ok=True)
    drivers = out.parent / 'drivers'
    drivers.mkdir(exist_ok=True)
    for name, (url, digest) in SOURCES.items():
        path = drivers / name
        data = path.read_bytes() if path.exists() else read_url(url + name)
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError(f'Unexpected source revision for {name}')
        if not path.exists():
            path.write_bytes(data)
    if args.store == 'sram':
        fetch(ROOT / 'build/sram-models')
    filelist(out, args.store == 'sram')
    for mhz in (30, 60):
        for name in ('dht22', 'mdio'):
            words = list(assemble((HERE / f'{name}.asm').read_text(), mhz * 1_000_000))
            (out / f'{name}-{mhz}.hex').write_text(''.join(f'{w:04x}\n' for w in words))
            print(name, mhz, len(words), 'words', flush=True)
    subprocess.run(['evaluation/hdl', 'bash', 'evaluation/devices/sim.sh', out.relative_to(ROOT)],
                   cwd=ROOT, check=True, timeout=600)


if __name__ == '__main__':
    main()
