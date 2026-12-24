# Reactive protocol emulator

Historical draft for the Reactive candidate. The [current lead](../lead/README.md) has its own design and verification record.

This 8×4 Tiny Tapeout design combines a programmable timer and shifter with a second programmable engine for responses to external events. Each engine has its own program store and can drive its own group of GPIOs. The reaction engine timestamps edges, waits for absolute deadlines, and can schedule a pin transition while its program is waiting for input. The host loads both engines through a nibble handshake.

## Recovery under a rate change

An independent simulated peer sent a valid packet at 125 kbaud, a packet with a bad CRC, a valid packet at 250 kbaud after skipping a sequence number, and a duplicate. We ran the same waveform against adaptive firmware and a fixed-rate control. The host left the receiver alone throughout the fault sequence.

The adaptive receiver delivered both valid packets, flagged two missing sequence numbers, and reported the corrupt packet and duplicate separately. It delivered the first valid packet at the faster rate 174 µs from the start of that packet’s training pattern at a 60 MHz core clock. The fixed-rate control delivered the first packet. The format and recovery policy are firmware-defined. The timing estimate comes from the wire.

## Reprogramming and concurrent timing

After the instruction set and pin timing were frozen, a separate agent chose Philips RC-5 and implemented a receiver in 47 firmware words. An independent pin-level test sent three valid remote-control frames and one frame with a missing Manchester transition. The receiver reported the malformed frame and decoded the next one. The test used demodulated digital signals and ran at 30 MHz and 60 MHz on both program-store implementations.

The same reaction engine also emulated a subset of a DS18B20 temperature sensor. An unchanged OneWire v2.3.8 driver against simulated GPIOs accepted the nominal scratchpad and rejected an intentionally corrupted checksum. A separate test sent a 32-bit SPI burst on the shifter while the sensor firmware generated a 1-Wire presence pulse. The pulse width matched the standalone measurement.

## Verification

- The [architecture and instruction set](../experiments/reactive/README.md) describe the register map, timing limits, firmware, and test commands. The [host interface](../shared/host.md) describes the upload handshake.
- The [pin-level test runner](../experiments/reactive/tests/verify.py), [stock OneWire driver harness](../experiments/reactive/tests/arduino.sh), and [RC-5 test](../experiments/reactive/holdout/README.md) exercise actual firmware uploaded through the host pins. Routed functional simulations passed the nine baseline protocol cases and four reactive cases at 60 MHz.
- The 8×4 SRAM layout met extracted setup and hold timing at 60 MHz across three process corners. OpenROAD reported zero final routing and antenna violations, and Netgen matched the extracted top-level circuit. All ten Tiny Tapeout prechecks passed locally. The full IHP foundry rule deck reported zero violations.

AI assistance was used to explore and implement architectures, build firmware and testbenches, and run and diagnose the physical design flow. Three agents built the initial candidates independently. A separate agent selected and implemented the RC-5 holdout after the reaction engine’s interface was frozen.

## Before submission

- Use the prechecked reactive layout as the lead candidate. The [separately prechecked shifter](shifter-signoff.md) has its own firmware, results, and layout.
- Publish the selected layout and its matching precheck report with the correct source revision. Add an open-source license and make the repository public when submitting.
- Jane Street’s deadline is January 18, 2027 at 11:59 p.m. Anywhere on Earth. The organizers ask for the public repository and consider an optional demo. [Submission requirements](https://blog.janestreet.com/protocol-emulator-asic-competition/#submission-and-judging)
