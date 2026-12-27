# Selectable shifter on Resident Lookahead

This branch also includes the [autonomous link experiment](LINK.md) in
mode 2. The measurements below describe the earlier two-mode layout.

The original combined experiment adds the original Controller's mode register and shifter to the
Lookahead build with byte frames and FIFO exchange. One engine at a time
owns the pins. Write 1 to 0x38 for the shifter or 0 for Resident. Both must
be idle with outputs released. Reset selects Resident.

| Matched 60 MHz layouts | Standard cells + SRAM | Worst setup | Worst hold | Fanout / cap / slew |
|---|---:|---:|---:|---:|
| [Resident Lookahead](https://github.com/parzi-val/janestreet-asic/actions/runs/51410978341) | 0.180557 mm² | +5.982 ns | +0.106 ns | 0 / 0 / 0 |
| [Lookahead with selectable shifter](https://github.com/parzi-val/janestreet-asic/actions/runs/51541889145) | 0.271572 mm² | +6.299 ns | +0.111 ns | 3 / 0 / 3 |
| [Buffer SRAM enables](https://github.com/parzi-val/janestreet-asic/actions/runs/51547952440) | 0.271649 mm² | +6.212 ns | +0.112 ns | 3 / 0 / 0 |
| [Reserve diode loads too](https://github.com/parzi-val/janestreet-asic/actions/runs/51551976686) | 0.273486 mm² | +6.282 ns | +0.108 ns | 0 / 0 / 0 |

All four layouts use one SRAM in 8×4 tiles, a seven-sink clock cluster setting
and the same electrical checker. The final design occupies 245,359 µm² of
standard cells plus 28,127.1 µm² of SRAM, up 51.5% excluding filler.
One placement per configuration cannot establish a timing advantage.
Commit `cabb2ab` passed precheck, electrical and power checks, LVS, routing,
antenna checks and functional replay on the routed netlist.

The original slow-corner report showed 1.150, 0.818 and 0.636 ns slew at
A_MEN, A_REN and A_WEN against a 0.595 ns limit. Local buffers fixed all
three. Antenna protection then added an eighth load to three seven-load
branches. Splitting long branches before routing left enough room for
the diodes without relaxing the seven-load constraint.

Run `python3 lead/run.py --native --fifo-exchange --lookahead --controller`
for portable and SRAM simulations. Use the Resident electrical workflow on
this branch to build the combined design. The original run used commit
`4c5928e`. The subsequent bench change adds controller replay. With the same
flags, add `--netlist FILE --cell-models DIRECTORY` to replay a downloaded
submission. The 29 controller tests passed on the routed netlist, including
switching guards, UART, SPI modes 0–3, I²C, 1-Wire presence and a triggered
USB NAK transmission at 60 MHz. The trigger test does not decode an IN token.
