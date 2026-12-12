#include <OneWire.h>
#include "Vtt_um_js_protocol_emulator.h"

#include <array>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>

namespace {
constexpr uint8_t bus_pin = 6;
constexpr uint8_t bus_mask = (1 << bus_pin);

struct Board {
    Vtt_um_js_protocol_emulator rtl;
    unsigned clock_mhz = 60;
    bool peer_driving = false;
    bool peer_level = false;

    bool wire_high() const {
        bool chip_driving = (rtl.uio_oe & bus_mask) != 0;
        bool chip_level = (rtl.uio_out & bus_mask) != 0;
        if (chip_driving && (chip_level || (peer_driving && peer_level))) {
            throw std::runtime_error("Unexpected push-pull output or wire contention");
        }
        return !chip_driving && (!peer_driving || peer_level);
    }

    void tick(unsigned count = 1) {
        while (count-- != 0) {
            rtl.clk = 0;
            rtl.uio_in = wire_high() ? 0xff : uint8_t(0xff & ~bus_mask);
            rtl.eval();
            rtl.clk = 1;
            rtl.eval();
        }
    }

    uint8_t beat(bool start, uint8_t nibble) {
        uint8_t request = (rtl.ui_in ^ 0x10) & 0x10;
        rtl.ui_in = (rtl.ui_in & 0x10) | (start ? 0x20 : 0) | (nibble & 15);
        tick(2);
        rtl.ui_in = (rtl.ui_in & ~0x10) | request;
        for (int wait = 0; wait < 20; ++wait) {
            tick();
            if ((rtl.uo_out & 0x10) == request) return rtl.uo_out & 15;
        }
        throw std::runtime_error("Host ACK timeout");
    }

    void write_register(uint8_t address, uint32_t data) {
        beat(true, 1);
        beat(false, address);
        beat(false, address >> 4);
        for (unsigned shift = 0; shift < 32; shift += 4) beat(false, data >> shift);
    }

    void upload(const char *image_path) {
        rtl.uio_in = 0xff;
        rtl.ui_in = 0;
        rtl.rst_n = 0;
        rtl.ena = 1;
        tick(6);
        rtl.rst_n = 1;
        tick(6);
        write_register(0x20, bus_mask);
        write_register(0x42, 0);
        unsigned words = 0;
        unsigned int word;
        std::ifstream image(image_path);
        while (image >> std::hex >> word) {
            write_register(0x43, word);
            words++;
        }
        if (!words || !image.eof()) throw std::runtime_error("Invalid firmware image");
        write_register(0x40, 1);
        tick(30);
    }
};

Board board;

void select_sensor(OneWire &driver) {
    if (!driver.reset()) throw std::runtime_error("Arduino driver did not see a presence pulse");
    driver.skip();
}
}

void pinMode(uint8_t pin, uint8_t mode) {
    if (pin != bus_pin) throw std::runtime_error("Wrong simulated pin");
    board.peer_driving = mode == OUTPUT;
}

void digitalWrite(uint8_t pin, uint8_t value) {
    if (pin != bus_pin) throw std::runtime_error("Wrong simulated pin");
    board.peer_level = value == HIGH;
}

int digitalRead(uint8_t pin) {
    if (pin != bus_pin) throw std::runtime_error("Wrong simulated pin");
    return board.wire_high() ? HIGH : LOW;
}

void delayMicroseconds(unsigned int micros) {
    board.tick(micros * board.clock_mhz);
}

int main(int argc, char **argv) {
    if (argc != 4) {
        std::cerr << "usage: arduino_peer image clock_mhz expect_bad_crc\n";
        return 2;
    }
    try {
        board.clock_mhz = std::stoul(argv[2]);
        bool inject = std::string(argv[3]) == "1";
        board.upload(argv[1]);
        OneWire driver(bus_pin);
        select_sensor(driver);
        driver.write(0x44);
        delayMicroseconds(2000);
        select_sensor(driver);
        driver.write(0xbe);
        std::array<uint8_t, 9> data{};
        driver.read_bytes(data.data(), data.size());
        const std::array<uint8_t, 8> expected{0x50, 0x05, 0x4b, 0x46, 0x7f, 0xff, 0x0c, 0x10};
        for (unsigned i = 0; i < expected.size(); i++) {
            if (data[i] != expected[i]) throw std::runtime_error("Wrong byte in scratchpad");
        }
        bool valid = OneWire::crc8(data.data(), 8) == data[8];
        if (valid == inject || data[8] != (inject ? 0x1d : 0x1c)) {
            throw std::runtime_error("Wrong Arduino checksum validation result");
        }
        std::cout << "PASS Arduino OneWire driver @ " << board.clock_mhz
                  << " MHz, checksum " << (valid ? "validated" : "rejected") << '\n';
        return 0;
    } catch (const std::exception &error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
