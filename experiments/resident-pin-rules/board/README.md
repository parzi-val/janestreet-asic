# Resident byte-frame layout and board demos

The 8×4 layout was built at 60 MHz from commit `1d7e10a9fbd9b8b3da7512f5ad72c8006099b565`. The GitHub artifact passed all ten Tiny Tapeout prechecks, and a fresh export matched the original RTL, hardening configuration, project metadata and project docs byte for byte. The package includes the GDS, LEF, routed netlist, source for hardening, sign-off reports and firmware. Run `shasum -a 256 -c SHA256SUMS` after extracting it. [Tiny Tapeout workflow](https://github.com/parzi-val/janestreet-asic/actions/runs/51137726708)

| Check | Result |
|---|---|
| Extracted layout at 60 MHz | +6.120 ns worst setup and +0.119 ns worst hold slack. LVS matched. Both SRAM rails connected. STA reported 85 fanout, three capacitance and three slew violations. |
| Routed SPI, simulated pin host | 32 full-duplex bytes at 7.5 MHz in modes 0–3 using byte frames, with 5 ns of added delay in each direction. |
| Routed SPI, modeled RP2350 PIO host | Mode 0 passed 32 full-duplex bytes at 5 MHz and produced a MISO data mismatch at 7.5 MHz. The 5 MHz trial took about 1.49 µs for the longest RX-pop/TX-push pair. The comparison assumes ready DMA FIFOs and includes the PIO cadence, a two-flop synchronizer and the same 5 ns delays. |
| Routed addressed I²C and UART TX | Address `0x42` returned `a7a7` at 100 and 400 kHz while UART sent `4200a5ff` at 115200 baud. Address ACK overlapped a UART frame. |
| Physical throughput | Pending an RP2350B demo board with the Resident DUT and a peer. |

## Set up the Tiny Tapeout board

Use a v3 Tiny Tapeout board with an RP2350B and a Resident DUT. Use Tiny Tapeout MicroPython firmware with `rp2.PIO.gpio_base` and `rp2.DMA`. The loader reserves PIO1, its state machines 4 and 5, private IRQ flag 0, and two DMA channels. Leave the Tiny Tapeout firmware in charge of project selection and the clock. [Tiny Tapeout board pinout](https://github.com/TinyTapeout/tt-demo-pcb) · [Tiny Tapeout firmware](https://github.com/TinyTapeout/tt-micropython-firmware) · [MicroPython PIO](https://docs.micropython.org/en/v1.24.0/library/rp2.PIO.html) · [MicroPython DMA](https://docs.micropython.org/en/v1.24.0/library/rp2.DMA.html)

For a checkout, generate the same firmware data that ships in the archive.

```sh
python3 experiments/resident-pin-rules/board/generate_demos.py resident_data.py
```

Copy `resident_host.py`, `resident_frames.py`, `resident_demos.py` and `resident_data.py` to the Tiny Tapeout board with `mpremote`. Copy `resident_peer.py` and the same `resident_data.py` to a separate MicroPython Pico. Connect a common ground and use 3.3 V GPIO. Choose the SPI or I²C harness below before applying power because the two fixtures share pins.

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

The MicroPython 1.24.1 assembler emitted ten instructions for this controller. A desktop test replayed the assembled timing and actual data stream against functional mapped gates with 5 ns pin delays and a modeled two-stage input synchronizer. The MicroPython Unix port checked the loader and CRC comparisons with peripheral stubs. Board measurements are pending.

## SPI stream and FIFO timing

| Resident pin | RP2350B GPIO | Peer Pico pin | Direction |
|---|---:|---|---|
| `uio[0]` SCK | 25 | GP2 | Peer → Resident |
| `uio[1]` MISO | 26 | GP4 | Resident → peer |
| `uio[2]` MOSI | 27 | GP3 | Peer → Resident |
| `uio[3]` CS | 28 | GP5 | Peer → Resident |

1. In the peer REPL, run `from resident_peer import spi_peer, exchange_spi` and `peer = spi_peer()`. The peer starts in mode 0 at a requested 5 MHz, prints its configured rate, and holds CS high. Verify SCK frequency and continuous clocking with a logic analyzer.
2. On the Tiny Tapeout board, import `prepare_spi` and `stream_spi` from `resident_demos`. Run `prepare_spi(host)` to load the rules, preload four TX bytes, and start lane 0. Then run `stream_spi(host)` to arm byte-paced DMA.
3. Within ten seconds of the arm message, run `exchange_spi(peer)` on the peer. The peer checks all 32 MISO bytes. Resident checks all 32 MOSI bytes, 512 SPI edges, empty FIFOs and clear FIFO fault flags. For a 7.5 MHz board trial use `spi_peer(7_500_000)` and record the result separately. The current PIO model fails the continuous 7.5 MHz trial.
4. To measure FIFO service, start with a fresh host and rerun `prepare_spi(host)`. Run `exchange_spi(peer, 4)` and then `time_fifo_refill(host)` on the Tiny Tapeout board. The benchmark times four actual RX pops and TX pushes in one DMA batch, checks both FIFO levels and the received data, and reports aggregate wall time at microsecond resolution. Run repeated fresh trials for stable readings.
5. With the lanes stopped, `time_frames(host)` measures 128 write/read pairs at both frame widths using the lane 1 timer register. This exposes the host-link cost separately from the four-pair FIFO benchmark.

### Experimental four-beat hardware

The prechecked `1d7e10a` layout uses the default byte-frame commands. On a DUT built with `--byte-frames --fifo-exchange`, repeat the same mode-0 test with `stream_spi(host, exchange=True)` and `peer = spi_peer(7_500_000)`. The matching four-pair benchmark is `time_fifo_refill(host, exchange=True)`. These switches require the experimental hardware. The exchange passed the 7.5 MHz host model at the RTL and mapped stages.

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

Use Icarus Verilog on `PATH` and the two IHP standard-cell Verilog model files from the PDK revision recorded in the GitHub artifact.

```sh
python3 experiments/resident-pin-rules/run.py --native --short-host \
  --netlist /path/to/tt_submission/tt_um_js_protocol_emulator_resident_pin_rules.v \
  --cell-models /path/to/pdk-cells
python3 experiments/resident-pin-rules/board/replay_board.py \
  /path/to/tt_submission/tt_um_js_protocol_emulator_resident_pin_rules.v \
  /path/to/pdk-cells build/board-replay
```

`pack_release.py --help` lists the input directories. `--artifacts` is the parent of the GitHub `tt_submission` and `precheck_reports` downloads. `--fresh-stage` is an export from the pinned layout checkout using `evaluation/export_tt.py resident-pin-rules --sram --byte-frames --author parzi-val`. Save the first replay to the file passed as `--fresh-replay`. `--signoff` takes the routed `metrics.json` and `openroad-irdropreport.log` from the hardening job. The archive is a local copy of the exact prechecked layout with the new host software alongside it.
