#include <OneWire.h>
#include "board.h"

#include <array>
#include <iostream>
#include <stdexcept>
#include <string>

namespace {
using sensor_sim::board;
using sensor_sim::bus_pin;

void select_sensor(OneWire &driver) {
    if (!driver.reset()) throw std::runtime_error("Arduino driver did not see a presence pulse");
    driver.skip();
}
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
