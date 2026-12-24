# Selectable shifter on Resident Lookahead

This branch adds the original Controller's mode register and shifter to the
Lookahead build with byte frames and FIFO exchange. One engine at a time
owns the pins. Write 1 to 0x38 for the shifter or 0 for Resident. Both must
be idle with outputs released. Reset selects Resident.

| Matched 60 MHz layouts | Standard cells + SRAM | Worst setup | Worst hold | Fanout / cap / slew |
|---|---:|---:|---:|---:|
| [Resident Lookahead](https://github.com/parzi-val/janestreet-asic/actions/runs/51410978341) | 0.180557 mm² | +5.982 ns | +0.106 ns | 0 / 0 / 0 |
| [Lookahead with selectable shifter](https://github.com/parzi-val/janestreet-asic/actions/runs/51541889145) | 0.271572 mm² | +6.299 ns | +0.111 ns | 3 / 0 / 3 |

Both use one SRAM in 8×4 tiles, a seven-sink clock cluster setting and the
same electrical checker. The combined design occupies 243,445 µm² of
standard cells plus 28,127.1 µm² of SRAM. This adds 50.4% excluding filler.
A single placement for each variant does not establish a timing advantage.
The combined design passed Tiny Tapeout precheck, LVS, final routing and
antenna checks. The additional electrical limits failed.

Run `python3 lead/run.py --native --fifo-exchange --lookahead --controller`
for portable and SRAM simulations. Use the Resident electrical workflow on
this branch to build the combined design. The original run used commit
`4c5928e`. The subsequent bench change adds controller replay. With the same
flags, add `--netlist FILE --cell-models DIRECTORY` to replay a downloaded
submission. The 29 controller tests passed on the routed netlist, including
switching guards, UART, SPI modes 0–3, I²C, 1-Wire presence and a triggered
USB NAK transmission at 60 MHz. The trigger test does not decode an IN token.

The slow-corner report gives 1.150, 0.818 and 0.636 ns slew at A_MEN,
A_REN and A_WEN against a 0.595 ns limit. Three buffers each drive eight
sinks against a limit of seven. The final IR report confirms both power
rails are connected. Keep the smaller, electrically clean lead as the
default while testing repairs separately.
