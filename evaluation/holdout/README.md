# Six replies after hardware freeze

Could a new firmware author make this chip answer a request using only the instruction manual? Three fresh AI agents each chose two protocols. All six first submissions ran unchanged on the hybrid. Of the 46 pin traces, 46 passed on portable memory and 46 passed on the IHP SRAM model. Counts combine 30 and 60 MHz. The second store repeats the same tests.

| Submitted program | Words of 256 | Traces per store | Scope |
|---|---:|---:|---|
| [TLE4998C SPC](amber/README.md) | 92 | 6 | Two sensor IDs with different pulse intervals, absent ID |
| [Bidirectional DShot300](amber/README.md) | 220 | 8 | Synthetic ESC telemetry, invalid checksum followed by recovery |
| [N64 Joybus](cobalt/README.md) | 96 | 8 | Identify, poll, reset and unknown request |
| [PlayStation](cobalt/README.md) | 123 | 8 | DualShock DAT replies only, no ACK wire |
| [ADB keyboard](jade/README.md) | 145 | 8 | Talk registers 2 and 3, foreign address and bad stop |
| [Sega six-button](jade/README.md) | 47 | 8 | D0 lane only, including phase reset after a gap |

## How to interpret this trial

The starting point was main at `9a01786`. Each fresh agent received the [task](TRIAL.md), [ISA excerpt](ISA.md), the existing [assembler](../../experiments/reactive/tools/assemble.py) and a domain hint. Public specifications and self-written models were allowed. A duplicate N64 choice was redirected to another protocol before grading. Isolation was by instruction within a shared workspace. The authors had no prior conversation or RTL feedback. Each wrote both firmware and peer vectors. A shared mistake can pass. The [driver tests](../devices/README.md) provide a separate interoperability check.

The grader and instructions were committed at `c005c07`. First submissions were preserved at `4bbedb3` (Cobalt), `bb0866e` (Jade) and `d1ed641` (Amber). The first portable run passed Cobalt and Jade. Amber passed seven 30 MHz simulations before the grader stopped. It had discarded sample times when checking response diversity. SPC encodes data in pulse spacing. The corrected check compares driven samples and their times relative to the first driven sample. Both stores were then run from scratch. No submitted vector or program changed. Author notes record development and model tests before submission.

Each trace begins with reset and upload. The host stays idle during the transaction. The bench checks pin ownership every clock, data or release at specified instants, final release, faults and dropped reports. Distinct sample signatures are a sanity check. These finite traces establish neither complete protocol compliance nor physical timing at the pads.

## Reproduce from the repository root

```sh
docker build --tag janestreet-asic-hdl --file evaluation/Dockerfile evaluation
python3 evaluation/fetch_sram_models.py
for store in portable sram; do
  evaluation/hdl env HDL_NATIVE=1 python3 evaluation/holdout/run.py --store "$store"
done
```

Each store writes images, traces, simulator logs and results.json under `build/holdout/`. Pass one team name, such as `amber`, to restrict a run.

## Replay the 60 MHz cases on the routed netlist

First generate all the SRAM traces above. Use local Icarus Verilog, the reference Verilog netlist from [run 52702554854](https://github.com/parzi-val/janestreet-asic/actions/runs/52702554854) and the matching PDK directory containing `sg13cmos5l_stdcell.v` and `sg13cmos5l_udp.v`.

```sh
python3 evaluation/holdout/replay.py "$netlist" "$cells" --jobs 3
```

The runner verifies the reference netlist hash and the assembled images, then replays the same pin vectors. It compares the reported counts of rows, driven samples and driven clocks with RTL. Logs go to `build/holdout/routed/`. This is a zero-delay functional check with ideal pull-ups. Between sample points, two signals can have the same total drive time and different edge placement.
