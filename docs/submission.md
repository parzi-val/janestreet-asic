# Resident + Reactive

[Build the frozen design](../final/README.md) · [Register map](../lead/README.md#host-programming) · [Board demonstration](../lead/board/README.md) · [All candidates](../README.md#all-candidates)

A peripheral sometimes has only one clock to decide what to put on a wire. Other times it needs to measure a sender's speed, check a packet and decide whether to reply. This chip lets the host choose between those workloads after fabrication. Both fit in eight by four Tiny Tapeout tiles with one 256 × 16 single-port SRAM.

## Start with a real driver

An unmodified Adafruit DHT driver reads a simulated sensor, rejects a deliberately bad checksum and recovers on the next request. A second program gives the Linux Clause 22 bit-bang driver a writable register bank. The driver detects an absent device and reads back its writes. The fastest test at 60 MHz reached 2 MHz for writes and 1.67 MHz for read data. MDIO covers register management only.

The drivers run on the simulation host with small platform shims. Once programmed, the chip answers on its own. [Reproduction and traces](../evaluation/devices/README.md) include a [CI run](https://github.com/parzi-val/janestreet-asic/actions/runs/52815878846/job/163489044613) and local zero-delay replay against the routed netlist.

## Two ways to meet a deadline

**Resident** starts at reset. Each of two lanes watches synchronized pin edges and a timer. A match in its eight rules updates state and pin action at the next core edge. A miss requests a programmed state/event entry in that lane's half of SRAM. Round-robin arbitration shares the port. Another event arriving on the waiting lane through the completion cycle counts as a drop. The other lane can still hit locally. The [compiler](../lead/compiler/README.md) translates named rules into host writes.

For a fast SPI target, use that same half-bank for 256 replies. Seven received bits address a word containing two possible replies. The last bit chooses a byte for the next transfer. Feedback turns the table into a running CRC. A 32-byte test needed 132 live host transfers with queues and zero with the table. Loading a full table takes 1,540 transfers. A [restricted example](../lead/README.md#sparse-table-loading) takes 122. The tradeoff is real for short bursts. Table mode bypasses the lane's queues and leaves its control logic eight rules.

**Reactive** uses all 256 words for uploaded instructions. Stop both engines, release outputs, select mode 1 at `0x38` and reload memory. The [assembler](../experiments/reactive/README.md#firmware-instruction-reference) targets eight 16-bit registers and sixteen scratch words. Fetch and execution each take a clock, with extra cycles for waits. Firmware timestamps edges, computes deadlines, schedules output changes and reports results. A separate shifter can run concurrently on disjoint outputs. Reselecting a powered-down design requires reloading it.

The adaptive example trains on a break and 0x55 before each packet. After 900 µs of high idle, it tags the first valid packet of a new session. The host decides whether a repeated payload across that boundary is a replay. Gaps across sessions are unknowable from the sequence byte alone. An immediate sender restart can still look stale.

## What the experiments establish

- [Shared scenarios](../evaluation/README.md#recorded-results) passed [12 of 12](https://github.com/parzi-val/janestreet-asic/actions/runs/52817753638) on both RTL memory models. USB covers a low-speed IN-to-NAK exchange. Ethernet data remains a separate experiment.
- [Six reply programs](https://github.com/parzi-val/janestreet-asic/pull/32) came from fresh agents given the instruction reference and assembler after hardware freeze. All 46 traces passed on each store. Authors supplied their own vectors. Two programs model one controller data line each. Of the separate [20 decoder challenges](../evaluation/breadth/README.md), 19 only listen. These groups overlap in scope and are reported separately.
- [Temporal induction](../lead/formal/README.md) checks Resident queue bounds, SRAM addressing, grants, completion and STOP. Cover witnesses exercise the assumptions. The mode switch and Reactive remain outside that proof.
- [Tiny Tapeout run 52702554854](https://github.com/parzi-val/janestreet-asic/actions/runs/52702554854) passed all ten prechecks. At 60 MHz, the worst setup and hold margins across three corners were +3.118 ns and +0.118 ns. Cells and SRAM occupy 0.457677 mm², 41.5% more than the [fixed receiver predecessor](../lead/hybrid/README.md#physical-comparison). This buys replaceable firmware. Pad behavior and physical board operation remain unmeasured.

## Prior work and contribution

[NXP's SCTimer cookbook](https://community.nxp.com/pwmxy87654/attachments/pwmxy87654/lpc/39011/1/AN11538_SCTimer_PWM_Cookbook%20v5.0.pdf#page=6) describes state-qualified events driving actions. [IBM's B-FSM](https://patents.google.com/patent/US7844422B2/en) describes cached transitions. Resident explicitly programs its fast rules and fallback entries. [Trammell Hudson's spispy](https://trmm.net/Spispy/) already selects between prefetched halves using the final address bit. Our contribution is combining these ideas with a single memory that can hold fallback transitions, replies, CRC tables or timed firmware, and measuring the cost on the same tile budget.

## Development and AI use

The project owner directed the exploration and reviewed design choices. A Codex multi-agent system explored alternative architectures, wrote RTL, firmware, tooling, tests and documentation, and investigated layout failures. A separate Opus review challenged the evidence and identified receiver and documentation gaps. Fresh agents authored the six reply trials. The repository preserves the [alternatives](../experiments/README.md), test limits and first attempts so readers can check the claims directly.
