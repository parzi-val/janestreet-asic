"""DMA-backed Resident host for the RP2350B Tiny Tapeout v3 demo board."""

from array import array
from time import sleep_us, ticks_diff, ticks_ms, ticks_us

import machine
from machine import Pin
import rp2

from resident_frames import decode, encode, read, write


# PIO1 uses the GPIO16–47 window. SM4 is PIO1's local SM0.
_PIO1_TX0 = 0x50300010
_PIO1_RX0 = 0x50300020
_PIO1_DREQ_TX0 = 8
_PIO1_DREQ_RX0 = 12


@rp2.asm_pio(out_init=(rp2.PIO.OUT_LOW,) * 6, out_shiftdir=rp2.PIO.SHIFT_RIGHT,
             in_shiftdir=rp2.PIO.SHIFT_RIGHT, autopush=True, push_thresh=4,
             autopull=True, pull_thresh=13)
def _host_link():
    wrap_target()
    out(x, 1)
    jmp(not_x, "setup_high")
    wait(1, irq, 0)
    label("setup_high")
    out(pins, 6) [3]
    out(pins, 6)
    wait(1, pin, 4) [1]  # ACK on GPIO37.
    in_(pins, 4)
    out(x, 1)
    jmp(not_x, "setup_low")
    wait(1, irq, 0)
    label("setup_low")
    out(pins, 6) [3]
    out(pins, 6)
    wait(0, pin, 4) [1]
    in_(pins, 4)
    wrap()


@rp2.asm_pio()
def _watch_spi():
    pull(block)  # Number of bytes minus one.
    out(y, 32)
    wait(0, pin, 3)  # CS on GPIO28. Observe mode 0.
    label("byte")
    set(x, 7)
    label("bit")
    wait(1, pin, 0)
    wait(0, pin, 0)
    jmp(x_dec, "bit")
    irq(block, 0)
    jmp(y_dec, "byte")
    label("done")
    jmp("done")


class ResidentHost:
    """Own PIO1 and the host pins until close. Reset before using a new instance."""

    def __init__(self, tt):
        if machine.freq() != 120_000_000:
            raise ValueError("set RP2350 sysclk to 120 MHz before starting the project clock")
        self.tt = tt
        self.pio = rp2.PIO(1)
        self.previous_base = self.pio.gpio_base()
        self.link = self.watcher = self.tx = self.rx = None
        self.request = 0
        self.usable = False
        tt.reset_project(True)
        try:
            tt.uio_oe_pico.value = 0
            self.pio.gpio_base(16)
            # The ACK input and the reply bus are sampled through the PIO synchronizer.
            for pin in range(33, 38):
                Pin(pin, Pin.IN)
            self.link = rp2.StateMachine(4, _host_link, freq=machine.freq(),
                                         out_base=Pin(17), in_base=Pin(33))
            self.tx = rp2.DMA()
            self.rx = rp2.DMA()
            self.link.exec("irq(clear, 0)")
            self.link.active(1)
            sleep_us(10)
            tt.reset_project(False)
            sleep_us(10)
            self.usable = True
        except BaseException:
            self.close()
            raise

    def close(self):
        """Stop PIO and DMA, hold Resident in reset, and restore the pin owners."""
        self.usable = False
        for sm in (self.link, self.watcher):
            if sm is not None:
                sm.active(0)
        self.tt.reset_project(True)
        for channel in (self.tx, self.rx):
            if channel is not None:
                channel.close()
        if self.link is not None:
            self.link.exec("irq(clear, 0)")
            self.pio.remove_program(_host_link)
        if self.watcher is not None:
            self.pio.remove_program(_watch_spi)
        for number in range(17, 23):
            Pin(number, Pin.OUT, value=0)
        Pin(32, Pin.IN)
        self.pio.gpio_base(self.previous_base)
        self.link = self.watcher = self.tx = self.rx = None

    def prepare(self, operations):
        """Compile a batch for repeated execution or timing."""
        words, reads, final_request = encode(operations, self.request)
        # MicroPython arrays support raw byte initialization and lack repetition.
        samples = array("I", bytes(4 * len(words)))
        return words, reads, samples, self.request, final_request

    def transfer(self, batch, timeout_ms=1000):
        """Execute a prepared batch and measure trigger-to-final-reply wall time."""
        if not self.usable:
            raise RuntimeError("reset Resident and recreate the host")
        words, reads, samples, initial_request, final_request = batch
        if initial_request != self.request:
            raise ValueError("batch starts with the wrong request toggle")
        if not words:
            return (), 0
        try:
            self.rx.config(read=_PIO1_RX0, write=samples, count=len(words),
                           ctrl=self.rx.pack_ctrl(inc_read=False, inc_write=True,
                                                  treq_sel=_PIO1_DREQ_RX0), trigger=True)
            self.tx.config(read=words, write=_PIO1_TX0, count=len(words),
                           ctrl=self.tx.pack_ctrl(inc_read=True, inc_write=False,
                                                  treq_sel=_PIO1_DREQ_TX0))
            deadline_from = ticks_ms()
            start = ticks_us()
            self.tx.active(1)
            while self.rx.active():
                if ticks_diff(ticks_ms(), deadline_from) >= timeout_ms:
                    raise RuntimeError("Resident ACK or SPI byte event timed out")
            elapsed = ticks_diff(ticks_us(), start)
            self.request = final_request
        except BaseException:
            self.close()
            raise
        return decode(samples, reads), elapsed

    def exchange(self, operations, timeout_ms=1000):
        return self.transfer(self.prepare(operations), timeout_ms)[0]

    def load(self, writes):
        self.exchange(tuple(write(address, value) for address, value in writes))

    def read(self, address, bits=32):
        return self.exchange((read(address, bits),))[0]

    def watch_mode0_spi(self, count):
        """Emit one private PIO IRQ per eight falling SCK edges after CS."""
        if not 1 <= count <= 32:
            raise ValueError("watch one to 32 SPI bytes")
        if not self.usable or self.watcher is not None:
            raise RuntimeError("use a fresh ResidentHost for each watched stream")
        if not Pin(28, Pin.IN).value() or Pin(25, Pin.IN).value():
            raise RuntimeError("peer must hold CS high and SCK low before arming")
        self.watcher = rp2.StateMachine(5, _watch_spi, freq=machine.freq(), in_base=Pin(25))
        self.watcher.put(count - 1)
        self.watcher.active(1)
