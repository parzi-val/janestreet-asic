# Receiver probes on the three-mode lead

These are diagnostic experiments on the baseline at `b8c2c42`. The command reports observations. A zero exit status means the simulation completed, including when the design lost data. No internal DUT signals are read. The clock and input delays in the serial bench are normalized to cycles. This models asymmetric input delay, without analog rise times or metastability.

Run with Python 3 and Icarus Verilog from the repository root.

```sh
bash lead/review.sh
bash lead/review.sh routed "$net" "$replay" "$cells"
```

For the routed version, use the [compact submission](https://github.com/parzi-val/janestreet-asic/actions/runs/52477017719) gate netlist, the directory containing `functional_cells.v` and `models/` from the [board replay](board/README.md), and the PDK directory containing `sg13cmos5l_udp.v`.

## Observations on portable RTL and the routed submission

* At 115,200 baud, the compiled UART program accepted a 100 ns low pulse as `FF`. In a separate trial with a valid `42` sent 20 µs after the pulse ended, the FIFO returned `09 FF`. Check the start level at the half-bit point before committing the byte. This requires protecting the next genuine start as well as rejecting noise.
* At 125 kbaud, five launch phases at 60 MHz delivered 5/5 frames with symmetric edges, 3/5 with 25 ns rising-edge delay and 0/5 with 33 ns delay. At 30 MHz, the corresponding delays were 0, 50 and 66 ns. The results depend on phase. Training compares each interval to the first, so opposite-polarity delays can double the apparent error. Measure a full cycle between edges of like polarity and separately bound pulse widths.
* After packet 100, valid packets 0–19 all generated stale reports at both clocks. This follows the half-range sequence rule. Without a restart marker, a reboot can look identical to a replay of old traffic. Use STOP and re-arm for an explicit new session. An automatic resynchronization policy would need tests for duplicates and stale traffic after idle periods.

The existing Reactive firmware also applies a fixed training tolerance and half-range sequencing. Moving those policies into software would make them easier to change, but requires updating the program and testing the new behavior.

The portable and routed output lines agreed for all probes. The gate replay used the compact three-mode netlist with SHA-256 `a5d8d74c84235e734b0618703c1fbdcb41ecc7817851bde2d7432286b613d67b`. This is a functional gate simulation, without extracted delays. The UART probe runs at 60 MHz only. At each clock the frame probe sweeps launch offsets of 0.175, 0.375, 0.575, 0.775 and 0.975 core cycles from the falling edge.
