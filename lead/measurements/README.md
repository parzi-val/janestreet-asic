# Resident SPI switching comparison

**The biggest saving comes from stopping clocks to stored rules.** Each
lane has eight rules with 31 payload bits each. The 496 bits only change on
programming writes to a stopped lane. An IHP integrated clock gate per lane
keeps each bank still between writes. The shifter variant has a third gate
that shuts off the shifter clock while Resident owns the pins.

| Routed build | Area incl. SRAM (mm²) | Active clock nets | FIFO (pJ/byte) | Table (pJ/byte) | Verification |
|---|---:|---:|---:|---:|---|
| [Lookahead](https://github.com/parzi-val/janestreet-asic/actions/runs/51410978341) | 0.180557 | 290 | 1,173.1 | 1,163.5 | Passed |
| [Lookahead with gated rules](https://github.com/parzi-val/janestreet-asic/actions/runs/52021463986) | 0.180546 | 171 | 739.3 | 728.6 | Passed |
| [Add shifter, no gating](https://github.com/parzi-val/janestreet-asic/actions/runs/51551976686) | 0.273486 | 451 | 1,796.1 | 1,780.2 | Passed |
| [Gate shifter only](https://github.com/parzi-val/janestreet-asic/actions/runs/52018652453) | 0.273768 | 309 | 1,235.9 | 1,220.1 | Fanout and I²C replay failed |
| [Gate shifter and rules, first layout](https://github.com/parzi-val/janestreet-asic/actions/runs/52019072655) | 0.273985 | 186 | 817.3 | 802.6 | Fanout and I²C replay failed |
| [Gate shifter and rules, repaired](https://github.com/parzi-val/janestreet-asic/actions/runs/52049602501) | 0.274123 | 186 | 813.9 | 799.0 | Passed |

All rows use 8×4 tiles, one SRAM and the same traffic. Passed builds cleared
hardening, Tiny Tapeout precheck, electrical checks and routed functional
replay. The JSON files alongside this page give input hashes, transition
counts, estimated load energy and average load power.

* [Gated Lookahead source](https://github.com/parzi-val/janestreet-asic/tree/0ef42e2e0340a4ce028c211777d59c0abbaa167d)
  cuts table load energy by 37.4% at essentially unchanged occupied area.
  Setup and hold margins are +6.066 ns and +0.110 ns.
* [Gated combined source](https://github.com/parzi-val/janestreet-asic/tree/73941df9de6a76c9681b6e7eb1f80e0032e93abb)
  cuts table load energy by 55.1% versus the ungated combined layout.
  Its premium over gated Lookahead is 9.7% on this workload and 51.8% in
  occupied area. Setup and hold margins are +6.290 ns and +0.108 ns.
  This build passed all 29 shifter checks and eight Lookahead trials.

The first gated layouts had an inverter with an eighth load after antenna
repair. Reserving diode capacity on seven-load inverters cleared fanout.
[The next run](https://github.com/parzi-val/janestreet-asic/actions/runs/52021377837)
passed electrical checks but exposed a transient when the I²C target changed
its data pin route while releasing the ACK. Releasing SDA one instruction
earlier fixed the 30 and 60 MHz checks on the same routed netlist. The final
run reproduced the netlist hash and passed the original pin assertions.

## Extended routed replay

Both the original combined build and the repaired gated build passed the
following additional trials using [replay_extensions.py](../replay_extensions.py)
and their respective zero-delay routed netlists. The gated netlist used for
the local tests matches the final CI submission byte for byte.

| Fixture | Observed result |
|---|---|
| Sparse loading | Eight Lookahead trials passed across modes 0–3. In each dual-lane trial, four corrupted words were patched before checking all 256 keys with concurrent CRC. |
| Two-rate receiver | At 30 and 60 MHz the host accepted FE/A1 and 01/92, rejected corrupt FF/55, reported a two-packet gap starting at FF and suppressed duplicate 01/AF. |
| RC-5 | At 30 and 60 MHz the host decoded 0x36a9 and 0x3ea9, rejected the missing midpoint and recovered 0x28d2. |

Both receiver trials need active host polling. These runs test functional
behavior independently of the static timing checks.

## Measurement method

Every run uses the submitted routed netlist at 60 MHz, the same 32 full-duplex
bytes at 7.5 MHz in SPI mode 0, and 5 ns of modeled pad delay each way.
The measurement gate spans 2,179 core cycles, including the final FIFO reads.
The host makes 132 transfers for FIFO service and zero for table service.
Loading the table and filling the FIFO happen before the measurement window.

[spi_load.py](../spi_load.py) counts 0↔1 transitions in the top-level DUT
nets. For each net it multiplies the count by ½CV², where C is its nominal
SPEF capacitance plus the typical Liberty input capacitance of each receiver
and V is 1.20 V. It divides energy by the window duration to estimate average
power on those loads. The script checks each active clock branch against
4,358 edges and cross-checks totals with the cell-based counter. Unconnected
outputs of clock balancing cells contribute no wire load.

**Scope.** These figures estimate dynamic switching of routed loads for one
workload. They exclude cell-internal energy, SRAM array activity, leakage,
external loads and chip input nets. Zero-delay replay omits timing-dependent
glitches. Neither total chip power nor board energy was measured. Changing
placement also changes capacitance, so compare complete layouts. The same
clock gating can give a different benefit when the shifter runs.

## Reproduction

Run at the repository root with Icarus, Python 3 and GitHub CLI. The example
uses the combined layout before clock gating. Set the run ID to reproduce any
other row. Use a fresh output directory for each run. The project PDK version
is recorded in each submission. The SRAM library is in the sg13g2 directory
targeted by the CMOS5L SRAM symlink.

```bash
run=51551976686
out=build/load-$run
gh run download "$run" -n tt_submission -D "$out"
tt="$out/tt_submission"
top="$tt/tt_um_js_protocol_emulator_resident_pin_rules.v"
rev=$(jq -r .PDK_VERSION "$tt/pdk.json")
ref="repos/IHP-GmbH/IHP-Open-PDK/contents"
for file in ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/{sg13cmos5l_stdcell,sg13cmos5l_udp}.v \
            ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/lib/sg13cmos5l_stdcell_typ_1p20V_25C.lib \
            ihp-sg13g2/libs.ref/sg13g2_sram/lib/RM_IHPSG13_1P_256x16_c2_bm_bist_typ_1p20V_25C.lib
do
    gh api -H 'Accept: application/vnd.github.raw+json' "$ref/$file?ref=$rev" > "$out/${file##*/}"
done
python3 lead/compare_spi.py "$top" "$out" "$out" --keep-vcd
python3 lead/spi_load.py "$top" "$out" "$out"/*.lib
```

For the extended tests run the following with the same paths. The RC-5
fixture simulates millions of clock cycles and can take over an hour.

```bash
for test in sparse dual rc5
do
    python3 lead/replay_extensions.py "$top" "$out" "$out" --case "$test"
done
```
