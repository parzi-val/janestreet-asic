# Frozen Resident + Reactive hardware

[Design and register map](../lead/README.md) · [Firmware](../experiments/reactive/README.md) · [Submission write-up](../docs/submission.md)

The reference is the [successful Tiny Tapeout run](https://github.com/parzi-val/janestreet-asic/actions/runs/52702554854) at `930b5ff368e6c884e2abc6cd0f124cf6421db0a8`. It used the IHP CMOS5L 8×4 template, LibreLane 3.1.0.dev4 and PDK revision `89d42ee6d2fd9b50b86a1aada6fee6673c3e6008`. Source files moved after routing. The program examples, project title and public page may change independently of the hardware.

## Rebuild the project directory

In a clean checkout with Python 3.11 or newer, Bash and network access, run the following from the repository root. Choose a new output directory on each invocation.

```sh
bash final/stage.sh build/final
```

The [input manifest](../lead/hybrid/frozen.sha256) covers exported Verilog, configuration, power grid and layout helpers. The ten files under `src/` were compared directly with the original submission artifact. The helper files are pinned from a matching staged export. The check also verifies the top, clock, source list and dedicated project page. CI runs this check on pull requests. [Physical verification](../.github/workflows/resident-electrical.yml) runs on relevant pushes to main or manual dispatch. Changing firmware alone does not require a new layout.

## Verify the reference artifact

Download the `tt_submission` artifact from the reference run. The hashes below apply to that run, including its extracted timing data. Rebuilding may change artifact bytes.

```sh
gh run download 52702554854 -n tt_submission -D build/reference
manifest="$PWD/final/submission.sha256"
(cd build/reference/tt_submission && shasum -a 256 -c "$manifest")
```

[Driver replay](../evaluation/devices/README.md#reproduction) uses the same netlist. The fast MDIO trace matched for 81,648 cycles. The combined sensor and MDIO trace matched for 1,533,973 cycles. These were local 60 MHz zero-delay checks with the firmware from [PR 30](https://github.com/parzi-val/janestreet-asic/pull/30). The other profiles listed in the shared matrix have separate RTL evidence.
