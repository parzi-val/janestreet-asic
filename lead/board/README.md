# Resident + Reactive board guide

This guide covers the current lead. The [design guide](https://github.com/parzi-val/janestreet-asic/tree/main/lead) explains the lane registers and the [repository overview](https://github.com/parzi-val/janestreet-asic#all-candidates) compares the candidates. Use the single-board receiver and CRC demos first. The SPI FIFO and I²C/UART demos use an external peer.

## Hybrid receiver

Use a fresh host from [board setup](#set-up-the-tiny-tapeout-board) with the hybrid layout. Leave GPIO25 (uio[0]) disconnected from other drivers. From the repository root run `python3 lead/board/generate_hybrid.py hybrid_data.py`. Copy that file and `lead/board/{autonomous_link,autonomous_selftest,resident_host,resident_frames}.py` to MicroPython. Select mode 1 using the explicit hybrid option.

```python
from autonomous_selftest import link_selftest
try:
    print(link_selftest(host, hybrid=True))
finally:
    host.close()
```

The host uploads the firmware into shared SRAM. The receiver waits for the first break before enabling idle reports so DMA can start without filling the event queue. The test sends the four frames described below, checks eight reports, stops both engines and returns to mode 0. Reload any Resident tables. The default without `hybrid=True` selects the older mode 2 test.

For functional replay, use the [hybrid submission](https://github.com/parzi-val/janestreet-asic/actions/runs/52702554854), its standard cell models and MicroPython v1.24.1's rp2.py.

```sh
python3 lead/board/replay_autonomous.py --hybrid "$net" "$cells" "$assembler" build/board-hybrid
```

At 60 MHz the assembled transmitter replay produced eight expected events and zero drops, including a 1.2 ms delay before DMA starts. Netlist SHA-256 was `c8cc92e503e6b41c3e7856057fe4053d95acf99534518b046a885d6d0595c835`. This exercises the register sequence and pin waveform in functional simulation. Board measurements are pending.

## Earlier Autonomous Link board validation

The [Autonomous Link submission](https://github.com/parzi-val/janestreet-asic/actions/runs/52477017719)
passed the assembled RP2350 mode-0 controller replay. All 266 replies and
4,256 edges matched with 5 ns of modeled delay per direction. The tested
netlist SHA-256 is `a5d8d74c84235e734b0618703c1fbdcb41ecc7817851bde2d7432286b613d67b`.
This is simulation. Physical board measurements are pending. See the
[receiver guide](../link/LINK.md) for host settings in mode 2.

## Earlier Resident Lookahead evidence

The [60 MHz, 8×4 layout](https://github.com/parzi-val/janestreet-asic/actions/runs/51410978341) at `d3fda0b111ee63836764143c7fa8600b219d2308` supports both autonomous response tables and four-beat FIFO exchange. It passed all ten Tiny Tapeout prechecks. A fresh export with the layout workflow’s seven-sink setting matched the archived RTL, configuration, metadata and project docs byte for byte. Inside the extracted package run `shasum -a 256 -c SHA256SUMS` to verify the files.

| Check | Result |
|---|---|
| Extracted layout at 60 MHz | Worst setup slack +5.982 ns and hold +0.106 ns across three timing corners. LVS matched. Final routing and antenna checks reported zero errors. |
| Electrical limits | Zero fanout, capacitance and slew violations at all three reported corners. Four clock buffers split the original root. Local data buffers isolate the SRAM pins. |
| SRAM power | Initial grid generation flagged disconnected shapes. The next step replaced stripes over the SRAM. The final IR-drop report confirms all VPWR and VGND shapes connected. The aggregate metrics retain the initial grid count. |
| Autonomous SPI | 266 bytes in one transfer at 7.5 MHz in modes 0–3 with 5 ns delay each way. The second lane accessed SRAM or calculated a running CRC simultaneously. |
| RP2350 controller replay | The assembled mode-0 controller produced 4,256 edges. All 266 CRC replies matched in functional routed simulation. |
| RP2350 FIFO host model | Mode 0 passed 32 full-duplex bytes at 5 and 7.5 MHz with exchange enabled. The longest 7.5 MHz refill pair took 625 ns with ready DMA and 729 ns with three extra cycles per beat. |
| Concurrent I²C and UART TX | Address 0x42 returned a7a7 at 100 and 400 kHz while UART sent 4200a5ff at 115200 baud. |
| Physical throughput | Pending hardware. The gate tests use functional models with external pin delays. Static timing is a separate check. |

Use FIFO mode to exchange arbitrary SPI bytes with a separate peer.

## Set up the Tiny Tapeout board

Use a v3 Tiny Tapeout board with an RP2350B and a Resident DUT. Use Tiny Tapeout MicroPython firmware with `rp2.PIO.gpio_base` and `rp2.DMA`. The loader reserves PIO1, its state machines 4 and 5, private IRQ flag 0, and two DMA channels. Leave the Tiny Tapeout firmware in charge of project selection and the clock. [Tiny Tapeout board pinout](https://github.com/TinyTapeout/tt-demo-pcb) · [Tiny Tapeout firmware](https://github.com/TinyTapeout/tt-micropython-firmware) · [MicroPython PIO](https://docs.micropython.org/en/v1.24.0/library/rp2.PIO.html) · [MicroPython DMA](https://docs.micropython.org/en/v1.24.0/library/rp2.DMA.html)

For a checkout, generate the same firmware data that ships in the archive.

```sh
python3 lead/board/generate_demos.py resident_data.py
```

Copy `resident_host.py`, `resident_frames.py`, `resident_demos.py` and `resident_data.py` to the Tiny Tapeout board with `mpremote`. For the two-board trials only, copy `resident_peer.py` and the same `resident_data.py` to a separate MicroPython Pico. Connect a common ground and use 3.3 V GPIO. Choose the SPI or I²C harness below before applying power because the two fixtures share pins.

In the Tiny Tapeout REPL, use the existing board handle `tt` and select the Resident project entry for the installed shuttle. The example uses the release top's name. Resetting or switching projects clears Resident's loaded program.

```python
from machine import freq
from ttboard.mode import RPMode
from resident_host import ResidentHost

tt.shuttle.tt_um_js_protocol_emulator_resident_pin_rules.enable()
tt.mode = RPMode.ASIC_RP_CONTROL
freq(120_000_000)
tt.clock_project_PWM(60_000_000)
host = ResidentHost(tt)
```

Use `host.close()` between trials and before changing the wiring or project. A transfer timeout also holds Resident in reset. Recreate the host and load the demo again after reset.

## Single-board Autonomous Link demonstration

Use the Autonomous Link DUT and a fresh `ResidentHost` configured above.
Disconnect external drivers from `uio[0]` (RP2350B GPIO25). Copy
`autonomous_link.py` and `autonomous_selftest.py` from this directory to the
board alongside `resident_host.py` and `resident_frames.py`.

```python
from autonomous_selftest import link_selftest
try:
    reports, dropped = link_selftest(host)
    print(reports)
finally:
    host.close()
```

PIO1 state machine 6 and one DMA channel drive GPIO25 at 125 and 250 kbaud
while the host programming link stays idle. The test checks the measured
periods, two valid packets, a corrupt CRC, a two-sequence gap across wrap,
a duplicate and a silence report. Expect
`Autonomous Link PASS, eight reports, zero dropped`. The result includes the
timestamp of each report. The receiver stops and relinquishes SRAM to
Resident, and the RP2350 returns GPIO25 to input. Reload Resident tables
before using them again. For a 30 MHz project clock, pass
`clock_hz=30_000_000`.

To reproduce the 60 MHz functional replay, use Icarus Verilog, the netlist
from run 52477017719, its IHP standard-cell Verilog files and MicroPython
v1.24.1's `ports/rp2/modules/rp2.py`.

```sh
python3 lead/board/replay_autonomous.py "$net" "$cells" "$assembler" build/link-board
```

The replay assembles the board program, interprets its instructions with
ready DMA and drives the resulting waveform into the routed DUT with a 5 ns
input pad delay. It checks the same eight reports and the SRAM handoff.
Physical board measurements are pending.

## Single-board CRC demonstration

Use a response-table build, the RP2350B and a fresh `ResidentHost` configured above. Disconnect external SPI or I²C controllers from GPIO 0–3 for this test. Generate `resident_data.py` from this checkout and copy it and `resident_selftest.py` to the board alongside the host files. The four-wire controller is on the same board, so a second Pico is optional.

```python
from resident_selftest import crc_selftest
try:
    crc_selftest(host)
finally:
    host.close()
```

The script loads the CRC table into lane 0, sends `123456789`, every possible byte and a dummy byte in one chip-select interval, and compares all 266 replies with a bitwise CRC calculation. The tenth reply must equal 0xf4. The controller uses PIO1 state machine 6, two DMA channels, GPIO 25 for SCK, 26 for MISO, 27 for MOSI and 28 for CS. The host programming link stays idle during the burst.

Each bit uses 16 controller cycles at 120 MHz for a nominal 7.5 MHz SPI clock. The program checks the 4,256 clock edges and rejects controller FIFO stalls or target FIFO errors. A logic analyzer can verify the physical clock and pin timing. [RP2350 PIO register definitions](https://github.com/raspberrypi/pico-sdk/blob/2.2.0/src/rp2350/hardware_regs/include/hardware/regs/pio.h) · [MicroPython DMA](https://docs.micropython.org/en/latest/library/rp2.DMA.html)

The MicroPython 1.24.1 assembler emitted ten instructions for this controller. A desktop test replayed the assembled timing and actual data stream against functional routed gates with 5 ns pin delays and a modeled two-stage input synchronizer. The MicroPython Unix port checked the loader and CRC comparisons with peripheral stubs. Board measurements are pending.

## SPI stream and FIFO timing

| Resident pin | RP2350B GPIO | Peer Pico pin | Direction |
|---|---:|---|---|
| `uio[0]` SCK | 25 | GP2 | Peer → Resident |
| `uio[1]` MISO | 26 | GP4 | Resident → peer |
| `uio[2]` MOSI | 27 | GP3 | Peer → Resident |
| `uio[3]` CS | 28 | GP5 | Peer → Resident |

1. In the peer REPL, run `from resident_peer import spi_peer, exchange_spi` and `peer = spi_peer()`. The peer starts in mode 0 at a requested 5 MHz, prints its configured rate, and holds CS high. Verify SCK frequency and continuous clocking with a logic analyzer.
2. On the Tiny Tapeout board, import `prepare_spi` and `stream_spi` from `resident_demos`. Run `prepare_spi(host)` to load the rules, preload four TX bytes, and start lane 0. Then run `stream_spi(host)` to arm byte-paced DMA.
3. Within ten seconds of the arm message, run `exchange_spi(peer)` on the peer. The peer checks all 32 MISO bytes. Resident checks all 32 MOSI bytes, 512 SPI edges, empty FIFOs and clear FIFO fault flags. For a 7.5 MHz board trial use `spi_peer(7_500_000)` and record the result separately. At 7.5 MHz use the combined exchange below. The separate read and write commands miss the service deadline in the PIO model.
4. To measure FIFO service, start with a fresh host and rerun `prepare_spi(host)`. Run `exchange_spi(peer, 4)` and then `time_fifo_refill(host)` on the Tiny Tapeout board. The benchmark times four actual RX pops and TX pushes in one DMA batch, checks both FIFO levels and the received data, and reports aggregate wall time at microsecond resolution. Run repeated fresh trials for stable readings.
5. With the lanes stopped, `time_frames(host)` measures 128 write/read pairs at both frame widths using the lane 1 timer register. This exposes the host-link cost separately from the four-pair FIFO benchmark.

### Four-beat exchange

On this DUT use `stream_spi(host, exchange=True)` and `peer = spi_peer(7_500_000)`. The matching four-pair benchmark is `time_fifo_refill(host, exchange=True)`. The earlier byte-frame-only layout lacks these commands.

For continuous throughput, capture CS, SCK, request and ACK together. Verify that all 31 byte boundaries have the same rising-edge spacing as the 224 within-byte intervals, nominally 133.33 ns at 7.5 MHz. Report any inter-byte gaps separately. The four-pair timer measures the aggregate time after the peer stops. Live timing needs the capture because the watcher can miss SCK edges if its previous interrupt blocks for too long.

## Addressed I²C during UART transmit

| Resident pin | RP2350B GPIO | Peer Pico pin | Function |
|---|---:|---|---|
| `uio[0]` | 25 | GP7 | I²C SCL, pull up to 3.3 V |
| `uio[1]` | 26 | GP6 | I²C SDA, pull up to 3.3 V |
| `uio[4]` | 29 | GP1 | UART TX → peer UART RX |
| `uio[7]` | 32 | — | Local RP2350B drives UART qualifier high |

1. Fit I²C pull-ups to 3.3 V. Use a pull-up on the peer UART RX while the Resident output is released.
2. Start `from resident_peer import i2c_uart_peer; i2c_uart_peer(100_000)` on the peer. It opens UART RX before watching for the first start bit, which triggers its two-byte I²C read.
3. On the Tiny Tapeout board, run `from resident_demos import start_i2c_uart, finish_i2c_uart` and `start_i2c_uart(host)`. The peer expects I²C `a7a7` and UART `4200a5ff`. Run `finish_i2c_uart(host)` after the peer reports success.
4. Repeat from reset with `i2c_uart_peer(400_000)`. Capture SDA, SCL and UART TX if measuring whether address ACK occurs inside an active UART frame on the board.

## Reproduce the simulation and archive

Use Icarus Verilog on PATH. From a checkout of `main`, download the four named artifacts of run 51410978341 into separate directories under `build/artifacts`. Supply the standard-cell Verilog directory from the IHP PDK revision in the submission and MicroPython v1.24.1's `ports/rp2/modules/rp2.py`. The replay script checks the assembler hash. For the exact archived project docs, export the source from the pinned layout commit in its own checkout.

```sh
# In the layout checkout at d3fda0b
python3 evaluation/export_tt.py resident-pin-rules --sram --byte-frames --fifo-exchange --repair \
  --author parzi-val --output build/fresh-stage

# Reproduce the cluster setting applied by the pinned workflow.
python3 - <<'PYTHON'
import json
from pathlib import Path
p = Path("build/fresh-stage/src/config.json")
config = json.loads(p.read_text())
config["CTS_SINK_CLUSTERING_SIZE"] = 7
p.write_text(json.dumps(config, indent=2) + "\n")
PYTHON

# In the main checkout
exp=lead
artifacts=build/artifacts
net=$artifacts/tt_submission/tt_submission/tt_um_js_protocol_emulator_resident_pin_rules.v
cells=/path/to/pdk-cells
assembler=/path/to/micropython/ports/rp2/modules/rp2.py
python3 "$exp/board/replay_board.py" "$net" "$cells" build/exchange --exchange
python3 "$exp/board/replay_crc.py" "$net" "$cells" "$assembler" build/crc > build/routed-crc.log
python3 "$exp/compare_spi.py" "$net" "$cells" build/activity
python3 "$exp/board/pack_release.py" --artifacts "$artifacts" \
  --fresh-stage /path/to/layout/build/fresh-stage --board-replay build/exchange \
  --crc-replay build/routed-crc.log --activity build/activity/counts.json \
  --output build/resident-lookahead.tar.gz
```

The downloaded directories are `tt_submission`, `GDS_logs`, `precheck_reports` and `resident-routed-replay`. To rerun the protocol regression locally use `python3 "$exp/run.py" --native --fifo-exchange --lookahead --netlist "$net" --cell-models "$cells"`. The archive preserves the original workflow replay alongside the new board and switching tests.
