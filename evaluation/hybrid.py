"""Produce one shared file list for the hybrid's pin and driver benches."""
from pathlib import Path
from run import ROOT, WRAPPER
from fetch_sram_models import MODELS

def filelist(folder, sram):
    wrapper = folder / 'top.v'
    wrapper.write_text((ROOT / WRAPPER).read_text().replace(
        'candidate_core core', 'resident_controller core', 1))
    sources = ['+define+RESIDENT_CONTROLLER', '+define+HYBRID_SHARED_SRAM',
               '+define+TT_HOST_BYTE_FRAMES', '+define+TT_HOST_FIFO_EXCHANGE']
    if sram:
        sources.extend(['+define+RULES_IHP_SRAM', '+define+FUNCTIONAL',
                        *('build/sram-models/' + name for name in MODELS)])
    sources.extend([str(wrapper.relative_to(ROOT)), 'experiments/resident-reactive/resident_controller.v',
                    'experiments/shifter/rtl/candidate_core.v',
                    'experiments/reactive/rtl/reactive_engine.v',
                    'experiments/reactive/rtl/reactive_candidate.v',
                    *(str(p.relative_to(ROOT)) for p in sorted((ROOT/'lead/rtl').glob('*.v')))])
    path = folder / 'hybrid.f'
    path.write_text('\n'.join(sources) + '\n')
    return str(path.relative_to(ROOT))
