// A digital pull-up resolves GPIO6. The only chip connection is its public pins.
#include "Vtt_um_js_protocol_emulator.h"
#include "DHT.h"
#include <cstdio>
#include <fstream>
#include <stdexcept>
#include <vector>
extern "C" {
#include "kernel/linux/mdio-bitbang.h"
}

static void require(bool ok, const char *message) {
    if (!ok) throw std::runtime_error(message);
}

// Runs contain external stimulus and expected outputs after the rising edge.
// GPIO6 is resolved against the replay DUT, never fed back from the reference.
struct Trace {
    std::ofstream file;
    unsigned count = 0;
    uint32_t last = 0;
    Trace() {
        if (auto path = getenv("PIN_TRACE")) {
            file.exceptions(std::ios::badbit | std::ios::failbit);
            file.open(path);
        }
    }
    void flush() {
        if (count) file << std::dec << count << ' ' << std::hex << last << '\n';
        count = 0;
    }
    void record(uint32_t bits) {
        if (!file.is_open()) return;
        if (last != bits) flush();
        last = bits;
        ++count;
    }
};

struct Pins {
    Trace trace;
    Vtt_um_js_protocol_emulator dut;
    unsigned mhz = 60, gpio_ns = 1000;
    uint64_t cycles = 0;
    bool driving = false, data = false, mdc = false, sampled = false;
    std::vector<uint64_t> edges;

    bool level() const {
        require(!(dut.uio_oe & ~64), "unexpected GPIO output");
        require(!(dut.uio_oe & dut.uio_out), "expected open-drain output");
        require(!driving || !dut.uio_oe, "overlapping line ownership");
        return !dut.uio_oe && (!driving || data);
    }

    void tick(unsigned count) {
        while (count--) {
            auto previous = dut.uio_oe;
            dut.clk = 0;
            dut.uio_in = 0xbe | mdc | (level() << 6);
            dut.eval();
            dut.clk = 1;
            dut.eval();
            cycles++;
            trace.record((dut.rst_n << 26) | (dut.ui_in << 18) |
                         ((0xbe | mdc | ((!driving || data) << 6)) << 10) |
                         (driving << 9) | (dut.uo_out << 1) | (dut.uio_oe >> 6));
            if (previous != dut.uio_oe) edges.push_back(cycles);
            level();
        }
    }

    unsigned beat(bool start, unsigned nibble) {
        auto req = (dut.ui_in ^ 16) & 16;
        dut.ui_in = (dut.ui_in & 16) | (start << 5) | (nibble & 15);
        tick(2);
        dut.ui_in ^= 16;
        for (int n = 0; n < 20; ++n) {
            tick(1);
            if ((dut.uo_out & 16) == req) return dut.uo_out & 15;
        }
        throw std::runtime_error("host ACK timeout");
    }

    uint32_t access(bool write, unsigned address, uint32_t data = 0) {
        beat(true, write);
        beat(false, address);
        beat(false, address >> 4);
        uint32_t result = 0;
        for (int shift = 0; shift < 32; shift += 4)
            result |= uint32_t(beat(false, data >> shift)) << shift;
        return result;
    }

    void start(const char *path) {
        driving = data = mdc = false;
        dut.ui_in = 0;
        dut.ena = 1;
        dut.rst_n = 0;
        tick(6);
        dut.rst_n = 1;
        tick(6);
        access(true, 0x38, 1);
        require(access(false, 0x38) == 1, "mode selection");
        access(true, 0x20, 64);
        access(true, 0x42, 0);
        std::ifstream file(path);
        unsigned word, count = 0;
        while (file >> std::hex >> word) {
            require(++count <= 256 && word <= 65535, "bad program word");
            access(true, 0x43, word);
        }
        require(count && file.eof(), "bad program file");
        access(true, 0x40, 1);
        tick(64);
        edges.clear();
    }

    void finish() {
        require(!dut.uio_oe && access(false, 0x41) == 1, "fault, queued report or stuck bus");
        require(!access(false, 0x46), "dropped report");
        access(true, 0x40, 2);
        access(true, 0, 2);
        access(true, 0x38, 0);
        require(!access(false, 0x38) && !dut.uio_oe, "failed to return SRAM to Resident");
    }
} pins;

void pinMode(uint8_t pin, uint8_t mode) {
    require(pin == 6, "DHT pin");
    pins.driving = mode == OUTPUT;
}
void digitalWrite(uint8_t pin, uint8_t value) {
    require(pin == 6, "DHT pin");
    pins.data = value;
}
int digitalRead(uint8_t pin) {
    require(pin == 6, "DHT pin");
    pins.tick(1);
    return pins.level();
}
void delayMicroseconds(unsigned long us) { pins.tick(us * pins.mhz); }
void delay(unsigned long ms) { delayMicroseconds(ms * 1000); }
unsigned long millis() { return pins.cycles / (1000 * pins.mhz); }

static void sensor(const char *image) {
    pins.start(image);
    DHT sensor(6, DHT22);
    sensor.begin();
    // A short disturbance must not consume the first scripted response.
    pins.driving = true;
    delayMicroseconds(100);
    pins.driving = false;
    delayMicroseconds(1100);
    require(pins.edges.empty(), "short request accepted");
    for (unsigned trial = 0; trial < 3; ++trial) {
        pins.edges.clear();
        float t = sensor.readTemperature(false, true);
        float h = sensor.readHumidity(); // cached from the same transaction
        delayMicroseconds(100);
        require(pins.edges.size() == 84, "incomplete DHT response");
        // Verify the rejected transaction actually reached its checksum.
        uint8_t bytes[5] = {};
        for (unsigned i = 0; i < 40; ++i) {
            unsigned width = pins.edges[4+2*i] - pins.edges[3+2*i];
            bool bit = width > pins.mhz * 48;
            require(width == pins.mhz * (bit ? 70 : 27), "DHT pulse timing");
            bytes[i/8] = (bytes[i/8] << 1) | bit;
        }
        uint8_t sum = bytes[0]+bytes[1]+bytes[2]+bytes[3];
        require((bytes[4] != sum) == (trial == 1), "unexpected checksum outcome");
        if (trial == 1) require(isnan(t) && isnan(h), "bad checksum accepted");
        else require(fabs(t - (trial ? -4.7 : 23.4)) < 0.01 &&
                     fabs(h - (trial ? 61.2 : 55.5)) < 0.01, "incorrect DHT reading");
    }
    for (unsigned i = 0; i < 3; ++i)
        require(pins.access(false, 0x45) == 0x10000 + i, "DHT report sequence");
    pins.finish();
    printf("PASS Adafruit DHT22 %u MHz: short ignored, 23.4/55.5, bad checksum, -4.7/61.2\n", pins.mhz);
}

// Linux requests minimum bit delays. Model GPIO callback overhead before
// each MDC transition. Sample immediately after the driver's falling edge.
extern "C" void ndelay(unsigned long ns) { pins.tick((ns * pins.mhz + 999) / 1000); }
extern "C" mii_bus *mdiobus_alloc() { return new mii_bus{}; }
extern "C" void mdiobus_free(mii_bus *bus) { delete bus; }
static void clock_line(mdiobb_ctrl *, int value) {
    ndelay(pins.gpio_ns);
    if (value && !pins.driving) {
        pins.sampled = pins.level();
        if (!pins.edges.empty())
            require(pins.cycles > pins.edges.back(), "MDIO changed at sampling edge");
    }
    pins.mdc = value;
}
static void direction(mdiobb_ctrl *, int output) { pins.driving = output; }
static void set_data(mdiobb_ctrl *, int value) { pins.data = value; }
static int get_data(mdiobb_ctrl *) {
    require(pins.level() == pins.sampled, "MDIO data changed while clock high");
    return pins.level();
}

static void management(const char *image) {
    pins.start(image);
    mdiobb_ops ops{nullptr, clock_line, direction, set_data, get_data};
    mdiobb_ctrl ctrl{&ops};
    auto bus = alloc_mdio_bitbang(&ctrl);
    auto read = [&](int phy, int reg, int expected) {
        pins.edges.clear();
        int got = bus->read(bus, phy, reg);
        if (got != expected) {
            fprintf(stderr, "PHY %d reg %d: expected %04x got %04x\n", phy, reg, expected, got);
            throw std::runtime_error("MDIO value mismatch");
        }
        require((phy != 3 || reg == 31) == pins.edges.empty(), "wrong MDIO turnaround");
        require(!pins.dut.uio_oe, "MDIO line not released");
    };
    read(3, 2, 0x2000);
    read(3, 3, 0x5c90);
    read(3, 4, 0x01e1);
    for (int value : {0x1234, 0xcafe, 0x0000, 0xffff, 0x5555, 0xaaaa}) {
        require(bus->write(bus, 3, 4, value) == 0, "MDIO write failed");
        read(3, 4, value);
        bus->write(bus, 4, 4, 0x5555);
        read(4, 4, 0xffff);
        read(3, 4, value);
    }
    bus->write(bus, 3, 2, 0);
    read(3, 31, 0xffff);
    read(3, 2, 0x2000);
    free_mdio_bitbang(bus);
    pins.finish();
    printf("PASS Linux Clause 22 %u MHz gpio_ns=%u IDs, write/read, isolation, missing TA, recovery\n", pins.mhz, pins.gpio_ns);
}

int main(int argc, char **argv) try {
    require(argc == 4 || argc == 5, "expected clock, firmware files and optional GPIO latency");
    pins.mhz = std::stoul(argv[1]);
    if (argc == 5) pins.gpio_ns = std::stoul(argv[4]);
    else sensor(argv[2]);
    management(argv[3]);
    pins.trace.flush();
} catch (const std::exception &error) {
    fprintf(stderr, "FAIL: %s\n", error.what());
    return 1;
}
