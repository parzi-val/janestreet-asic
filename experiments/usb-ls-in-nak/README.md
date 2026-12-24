# Low-speed USB IN-to-NAK experiment

This transaction runs on [Reactive](../../reactive/README.md). USB is outside the [current lead’s verified protocols](../../README.md#what-we-have-verified). See also the [receiver timing experiment](../edge-recovery/README.md).

The existing reactive and shifter engines exchange one low-speed USB transaction in pin-level simulation at 60 MHz. Two firmware images fit in 121 of 256 reactive words and 32 of 32 shifter words. The test uploads both through the standard host link and then sends packets on the protocol pins.

GPIO 0 is D− and GPIO 1 is D+. The reaction engine receives SYNC, decodes NRZI and bit stuffing, and validates the IN PID, frame length, EOP, and CRC5. Address 0 endpoint 0 gets a NAK. A valid token for another address or endpoint stays silent. The reaction engine pulses GPIO 2 to start the shifter, which observes the pulse through the pad input and the existing synchronizer. A pull-down holds the trigger low when released. The shifter drives both data pins together, emits SYNC and NAK, drives two bits of SE0 followed by one bit of J, then releases both pins. [USB 2.0 Specification, §§7.1.7–7.1.18 and 8.3–8.5](https://www.usb.org/document-library/usb-20-specification)

## Result

Both the portable and IHP SRAM-backed simulations passed 96 packets at each of three peer rate offsets, −500, 0, and +500 ppm. Each trial covered 16 start phases. The bench observed exactly 16 NAKs per trial and verified every core clock of each response. The other 80 packets received no reply. They included bad CRCs, bad PIDs, short invalid EOPs, valid tokens for other addresses and endpoints, and valid stuffed tokens. The peer and device never drove the pair simultaneously. The host reads reports between phase groups and leaves both programs running.

Across both builds and all three rates, turnaround ranged from 3.740 to 3.778 µs, measured from the host's SE0-to-J transition to the device's J-to-K transition. The low-speed device timing window for a detachable cable is 2–6.5 bit times, approximately 1.33–4.33 µs at 1.5 Mb/s. [USB 2.0 Specification, §7.1.18.1](https://www.usb.org/document-library/usb-20-specification)

## Scope

The receiver uses fixed 40-clock bit cells and two sequential GPIO samples four clocks apart. It checks SE0 at two nominal bit centers. An exploratory receive sweep rejected otherwise valid tokens with a shortened 680 ns EOP. The specification requires reception down to 670 ns. The same fixed-period receiver also missed packets in a ±1.5% stress sweep. The directed suite exercises one transaction type and ideal digital wires. Electrical qualification, bus reset, enumeration, and real-host interoperability remain unverified. The competition board provides digital GPIO and puts external transceivers and termination on a Pmod. [USB 2.0 Specification, §§7.1.4.1, 7.1.11, 7.1.13.2.1](https://www.usb.org/document-library/usb-20-specification) [Tiny Tapeout board and competition specifications](https://tinytapeout.com/competitions/jane-street-tt-protocol-emulator/#pins-speed-and-the-board)

## Reproduce

From the workspace root, use the existing `janestreet-asic-hdl` image.

```sh
bash experiments/usb-ls-in-nak/run.sh
python3 evaluation/fetch_sram_models.py
bash experiments/usb-ls-in-nak/run.sh --sram
```

## Shared coverage results

The shared evaluation passed with both program stores at −500, 0 and +500 ppm. It observed 16 NAKs and rejected 48 malformed packets out of 96 tokens per offset. The other evaluated architectures have no port of this reply fixture. [Coverage matrix](../../evaluation/README.md#recorded-results)
