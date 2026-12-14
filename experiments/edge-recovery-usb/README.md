# Reactive USB reply with edge-aligned reception

This variant connects the [programmable edge sampler](../edge-recovery/README.md) to the [reactive engine](../../reactive/README.md) through a four-entry event FIFO. In the USB example, the sampler recovers the two line levels and measures the end delimiter. The 86-word reactive program checks SYNC, decodes NRZI and bit stuffing, checks token length, PID and CRC5, and chooses whether to send a NAK. The existing shifter program sends the reply. GPIO 0 is D−, GPIO 1 is D+, and GPIO 2 carries the trigger to the shifter.

The receiver hardware takes its pin selection, idle polarity, symbol period, and delimiter bounds from host registers. Enable it before starting the reactive engine. It pauses and flushes its FIFO while the chip drives either selected input, and discards an overrun frame after reporting an error. The FIFO test exercises both cases and then checks rearming on a later packet.

## Host configuration

Write both registers over the existing host link while the reactive engine is stopped.

| Address | Fields | USB example |
|---|---|---|
| `0x24` | Enable in bit 0, transition alignment in bit 1, idle low-pin polarity in bit 2, low input pin in bits 6–4 and high input pin in bits 10–8. | `0x00000107` |
| `0x25` | Core clocks per symbol in bits 7–0, minimum delimiter clocks in bits 15–8, maximum delimiter clocks in bits 23–16. | `0x00782828` |

`recv rN` waits for one event. Symbol pairs occupy values `0`–`3`, `4` marks an accepted delimiter, and `5` marks a receive error. The instruction sets the last-bit flag from event bit 1, which the USB firmware uses to collect the SYNC pattern. STOP cancels a blocked receive.

## Results

Both program stores passed 2,560 packets in total at a 60 MHz core clock. The fixture sweeps 16 launch phases, five peer rate offsets from −1.5% to +1.5%, and nominal or 680 ns delimiters. Each 128-packet setting returned precisely 16 addressed NAKs and rejected 80 malformed packets. The malformed cases cover bad CRC, bad PID, short delimiter, truncated token, and extra data before the delimiter. Valid tokens to other addresses and endpoints got no reply. The legacy firmware replay missed the valid 680 ns token at nominal rate and phase zero.

At USB address 0, reply turnaround was 3.383–3.400 µs measured from the end of SE0 to the first reply transition. Loading a program configured for address 1 moved the replies to the address-1 tokens and silenced the address-0 tokens in the same bench. The optional SRAM build also passed the existing 34-case reactive and shared pin suite with the receive port idle.

Both ±1.5% sweeps with the 680 ns delimiter also passed on the mapped SRAM netlist in zero-delay simulation. The IHP pre-route comparison estimated 0.1801 mm² for the incumbent and 0.1889 mm² for this variant, both including one SRAM. Worst slow-corner slack at 60 MHz was −0.514 ns for the incumbent and −0.593 ns for the variant. Both limiting paths were on the asynchronous reset recovery network. These are ideal-clock estimates before placement and routing.

## Routed build

The official Tiny Tapeout flow hardened the 8×4 SRAM variant at 60 MHz and passed all ten prechecks. Extracted worst setup and hold slack were +2.258 ns and +0.107 ns. Standard cells and SRAM occupy 0.2565 mm². LVS matched, both power rails were connected, and final routing and antenna violation counts were zero. STA still reports two maximum-slew, one maximum-capacitance, and 139 maximum-fanout violations. [Tiny Tapeout build at `ff81f28`](https://github.com/parzi-val/janestreet-asic/actions/runs/49164217796)

Zero-delay simulation of the packaged netlist passed 256 packets across the −1.5% and +1.5% peer clock sweeps with a 680 ns delimiter. There were exactly 32 addressed NAK replies and 160 malformed packets were rejected. Reply turnaround was 3.384–3.400 µs. The Verilog artifact's SHA-256 is `e9b4bf2b9136cf0b728e127dc908ce4cd75cef510c0eaa0f28c93739ce9f0bb4`.

The tests cover digital token reception through the NAK waveform. Enumeration, electrical validation, and real-host interoperability remain open.

## Run and stage

```sh
python3 experiments/edge-recovery-usb/run.py
python3 experiments/edge-recovery-usb/run.py --sram
python3 experiments/edge-recovery-usb/run.py --sram --address 1 --ppm 15000 --eop-ps 680000
python3 evaluation/export_tt.py reactive --sram --edge-rx
```

The exporter adds the receiver, the build define `REACTIVE_EDGE_RX`, and both firmware sources to the 8×4 project. Tiny Tapeout's support tool accepted the port and source list and generated `src/user_config.json` for the staged SRAM variant.

To replay the routed build, extract the `tt_submission` artifact and pass its Verilog netlist and the PDK's `libs.ref` directory to the same runner.

```sh
python3 experiments/edge-recovery-usb/run.py \
  --netlist tt_submission/tt_um_js_protocol_emulator_reactive.v \
  --pdk-libs /path/to/ihp-sg13cmos5l/libs.ref \
  --ppm=-15000 --ppm=15000 --eop-ps 680000
```
