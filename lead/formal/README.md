# Resident formal checks

Run from the repository root with Yosys on PATH, or set `YOSYS` to the
executable path.

```sh
lead/formal/run.sh
```

The runner exits with an error if a proof fails, no witness exists within its
bound, or the solver times out. Logs and cover VCDs are in
`build/resident-formal/`. A cover log reports a failed proof of the condition
that its cover signal is always zero. That counterexample is the witness.

## Properties

The harness instantiates the Resident-mode RTL from `lead/rtl/`, including the
two rule lanes, serial logic and portable action SRAM. The Yosys script exposes
internal signals so the properties can check the actual grant and lane response
wires. The safety checks use temporal induction.

| Property | Both lanes |
|---|---|
| FIFO bounds | RX and TX occupancy stay in 0–4, including concurrent operations. |
| SRAM addressing | A grant targets the requesting lane's bank and key. Host writes and grants cannot coincide. |
| SRAM arbitration | Ready requests cause a grant, the registered preference breaks ties, and each grant sets the next preference to the other lane. A request that stays ready is granted within two cycles. |
| SRAM response | The granted lane receives its completion signal one cycle later. |
| STOP | By the next cycle the addressed lane is idle, its GPIO output enables are clear, and both FIFO occupancies and their fault flags are clear. |

The cover queries start from reset and find traces with a full TX FIFO, an
incoming byte in the RX FIFO, two simultaneous requests granted on successive
cycles, and each lane releasing a pin it was driving when the host writes START
and STOP together. The bounds are six sampled states for TX full and each STOP,
eight for contention, and fourteen for RX. A sampled state includes the
combinational signals immediately before that cycle's state update.

## Model scope

The first sampled state asserts reset. Safety checks allow subsequent resets and
any sampled host or GPIO inputs. Host inputs follow the core's synchronous
interface and are stable for setup to the rising edge. With that timing, the
rule storage's low-phase gate captures the same `program_rule` enable already
present in the write process. The formal script clocks that write process from
the core clock and retains its enable. The SAT model samples reset and uses
Yosys's `async2sync` lowering for the RTL's asynchronously reset registers.

The mode selector, host frame transport, IHP SRAM macro timing, pad timing and
clock-gate electrical behavior are outside this model. FIFO payload ordering,
SRAM data correctness and complete protocol transactions are outside these
properties.
