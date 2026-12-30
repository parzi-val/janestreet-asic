#!/usr/bin/env python3
"""Run the reactive and original shifter pin suites on the combined design."""

import argparse
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'evaluation'))
from run import EXPERIMENTS, PDK, TOP, WRAPPER, assemble, functional_cell_models, run, simulate

SRAM = 'RM_IHPSG13_1P_256x16_c2_bm_bist'
IHP_MODELS = Path('build/physical-pdk/ihp-sg13cmos5l/libs.ref')

CASES = (
    ('adaptive', 'adaptive_link', []),
    ('fixed', 'adaptive_link', ['-D', 'FIXED_PERIOD=8us']),
    ('training', 'adaptive_link', []),
    ('range', 'adaptive_link', []),
    ('asymmetry', 'adaptive_link', []),
    ('restart', 'adaptive_link', []),
    ('sensor', 'onewire_sensor', []),
    ('sensor_bad', 'onewire_sensor', ['-D', 'SCRATCH_CRC=0x1d']),
    ('overflow', 'onewire_sensor', []),
    ('concurrent', 'onewire_sensor', []),
)


def test(clocks, build, sources, top, cases, baseline, timeout):
    failures = 0
    for clock in clocks:
        folder = build / str(clock)
        (ROOT / folder).mkdir(parents=True, exist_ok=True)
        vvp = folder / 'reactive.vvp'
        run(['evaluation/hdl', 'iverilog', '-g2012', '-s', 'tb_reactive',
             f'-DREACTIVE_TOP={top}', f'-Ptb_reactive.CLOCK_HZ={clock}',
             *(['-DHYBRID_BENCH'] if os.getenv('HYBRID_FILELIST') else []),
             '-o', str(vvp), 'experiments/reactive/tests/tb_reactive.sv', *map(str, sources)],
            ROOT / folder / 'compile.log')
        for case, example, options in cases:
            image = folder / f'{case}.hex'
            try:
                run([sys.executable, 'experiments/reactive/tools/assemble.py', f'experiments/reactive/examples/{example}.asm',
                     '-o', str(image), '--clock-hz', str(clock), *options],
                    ROOT / folder / f'{case}.assemble.log')
                peer_args = []
                if case == 'concurrent':
                    spi = folder / 'spi_mode0.hex'
                    assemble('shifter', ROOT / EXPERIMENTS / 'shifter/examples/spi_mode0.asm', spi, clock,
                             ROOT / folder / 'spi.assemble.log')
                    peer_args = [f'+spi={spi}']
                output = run(['evaluation/hdl', 'vvp', str(vvp), f'+scenario={case}', f'+program={image}', *peer_args],
                             ROOT / folder / f'{case}.log', timeout=timeout)
                if not any(line.startswith(f'PASS {case} ') for line in output.splitlines()):
                    raise RuntimeError(f'{case}: missing PASS marker')
                for line in output.splitlines():
                    if line.startswith(('PASS ', 'METRIC ')):
                        print(line, flush=True)
            except (RuntimeError, subprocess.TimeoutExpired) as error:
                failures += 1
                print(error, flush=True)
    if baseline:
        failures += simulate('shifter', clocks, ['evaluation/hdl'], build/'baseline', sources, 'combined', top,
                             setup_options=('+resident_controller',) if os.getenv('HYBRID_FILELIST') else ())
    return bool(failures)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--netlist', type=Path, help='mapped or routed unpowered netlist inside the workspace')
    parser.add_argument('--sram', action='store_true', help='include the IHP SRAM functional models')
    parser.add_argument('--clock-hz', type=int, action='append', dest='clocks')
    parser.add_argument('--case', choices=[case[0] for case in CASES], action='append',
                        help='run only selected reactive scenarios')
    parser.add_argument('--no-baseline', action='store_true')
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    default = ('gate' if args.netlist else 'rtl') + ('-sram' if args.sram else '')
    build = (args.output.resolve().relative_to(ROOT) if args.output else Path('build/reactive')/default)
    (ROOT / build).mkdir(parents=True, exist_ok=True)
    if args.netlist:
        path = args.netlist.resolve().relative_to(ROOT)
        top = path.name.removesuffix('.nl.v') if path.name.endswith('.nl.v') else TOP
        models = IHP_MODELS / 'sg13cmos5l_stdcell/verilog'
        sources = [path, *functional_cell_models(models if (ROOT/models).exists() else PDK, build)]
    else:
        top = TOP
        wrapper = build/'top.v'
        (ROOT / wrapper).write_text((ROOT/WRAPPER).read_text().replace('candidate_core core', 'reactive_candidate core', 1))
        sources = [wrapper, EXPERIMENTS / 'shifter/rtl/candidate_core.v',
                   *sorted(path.relative_to(ROOT) for path in (ROOT/'experiments/reactive/rtl').glob('*.v'))]
    if args.sram:
        models = Path(os.environ.get('REACTIVE_SRAM_MODELS', IHP_MODELS / 'sg13cmos5l_sram/verilog'))
        sram_sources = [models / f'{SRAM}.v', models / 'RM_IHPSG13_1P_core_behavioral_bm_bist.v']
        if any(not (ROOT / path).is_file() for path in sram_sources):
            parser.error(f'missing SRAM Verilog models in {models}')
        sources = ['-DFUNCTIONAL', *sources, *sram_sources]
        if not args.netlist:
            sources.insert(0, '-DREACTIVE_IHP_SRAM')
    if os.getenv('HYBRID_FILELIST'):
        if args.netlist:
            parser.error('select the hybrid file list or the netlist, not both')
        top = os.environ.get('HYBRID_TOP', TOP)
        sources = [line.replace('+define+', '-D', 1)
                   for line in Path(os.environ['HYBRID_FILELIST']).read_text().splitlines()]
    cases = [case for case in CASES if not args.case or case[0] in args.case]
    return test(args.clocks or [60_000_000, 30_000_000], build, sources, top, cases,
                not args.no_baseline and not args.case, 2400 if os.getenv("HYBRID_TOP") else (900 if args.netlist else 300))


if __name__ == '__main__':
    sys.exit(main())
