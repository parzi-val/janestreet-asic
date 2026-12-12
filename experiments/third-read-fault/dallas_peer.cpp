#include <DallasTemperature.h>
#include "board.h"

#include <array>
#include <iostream>
#include <stdexcept>
#include <string>

namespace {
using sensor_sim::board;
using sensor_sim::bus_pin;

constexpr std::array<uint8_t, 8> address{0x28, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x56};
constexpr std::array<uint8_t, 8> payload{0x90, 0x01, 0x4b, 0x46, 0x7f, 0xff, 0x0c, 0x10};
constexpr float expected_temperature = 25.0f;
constexpr unsigned samples = 5;
constexpr uint8_t status_register = 0x41, event_register = 0x45, dropped_register = 0x46;
constexpr uint32_t reply_tag = 11 << 16;
constexpr uint32_t good_crc = 0x33, bad_crc = 0x32;

std::array<uint8_t, 9> read_wire(OneWire& wire, const uint8_t* rom) {
    if (!wire.reset()) throw std::runtime_error("Target missed the reset pulse");
    if (rom) wire.select(rom);
    else wire.skip();
    wire.write(0xbe);
    std::array<uint8_t, 9> scratchpad{};
    wire.read_bytes(scratchpad.data(), scratchpad.size());
    return scratchpad;
}

void check_wire(const char* program, unsigned fault_read) {
    board.upload(program);
    OneWire wire(bus_pin);
    auto other_address = address;
    other_address[1] ^= 1;
    other_address[7] = OneWire::crc8(other_address.data(), 7);
    for (uint8_t byte : read_wire(wire, other_address.data())) {
        if (byte != 0xff) throw std::runtime_error("Target responded to another ROM address");
    }

    std::cout << "Measured CRC bytes" << std::hex;
    for (unsigned reply = 1; reply <= samples; ++reply) {
        const auto scratchpad = read_wire(wire, reply == samples ? nullptr : address.data());
        for (unsigned index = 0; index < payload.size(); ++index) {
            if (scratchpad[index] != payload[index]) throw std::runtime_error("Unexpected scratchpad payload");
        }
        const uint8_t expected_crc = reply == fault_read ? bad_crc : good_crc;
        std::cout << ' ' << static_cast<unsigned>(scratchpad.back());
        if (scratchpad.back() != expected_crc || OneWire::crc8(scratchpad.data(), 8) != good_crc) {
            throw std::runtime_error("Wrong CRC on the wire for reply " + std::to_string(reply));
        }
    }
    std::cout << std::dec << '\n';
}

void run(const char* program, unsigned fault_read, bool retry, unsigned replay) {
    board.upload(program);
    OneWire wire(bus_pin);
    DallasTemperature driver(&wire);
    if (!driver.validAddress(address.data())) throw std::runtime_error("Invalid test ROM address");

    std::cout << "Replay " << replay << ", DallasTemperature reads";
    for (unsigned read = 1; read <= samples; ++read) {
        const float temperature = retry ? driver.getTempC(address.data(), 1)
                                        : driver.getTempC(address.data());
        const float expected = (!retry && read == fault_read) ? DEVICE_DISCONNECTED_C
                                                              : expected_temperature;
        std::cout << ' ' << temperature;
        if (temperature != expected) {
            throw std::runtime_error("Wrong temperature or error on read " + std::to_string(read));
        }
    }
    std::cout << '\n';

    // Drain reports after the last read so host traffic cannot alter the fault sequence.
    const unsigned expected_replies = samples + (retry && fault_read != 0 ? 1 : 0);
    const uint32_t status = board.read_register(status_register);
    if ((status & 7) != 3 || (status >> 4) != expected_replies ||
        board.read_register(dropped_register) != 0) {
        throw std::runtime_error("Unexpected reply count, firmware fault or dropped report");
    }

    std::cout << "Target report CRCs" << std::hex;
    for (unsigned reply = 1; reply <= expected_replies; ++reply) {
        const uint32_t event = board.read_register(event_register);
        const uint32_t crc = reply == fault_read ? bad_crc : good_crc;
        std::cout << ' ' << (event & 0xff);
        if (event != (reply_tag | crc)) {
            throw std::runtime_error("Wrong CRC report on wire reply " + std::to_string(reply));
        }
    }
    std::cout << std::dec << '\n';
    if (board.read_register(status_register) != 1) {
        throw std::runtime_error("An unexpected report remains");
    }
}
}

int main(int argc, char** argv) {
    if (argc != 5) {
        std::cerr << "usage: arduino_peer image clock_mhz fault_read retry_count\n";
        return 2;
    }
    try {
        board.clock_mhz = std::stoul(argv[2]);
        const unsigned fault_read = std::stoul(argv[3]);
        const unsigned retries = std::stoul(argv[4]);
        if ((board.clock_mhz != 30 && board.clock_mhz != 60) || fault_read > samples || retries > 1) {
            throw std::runtime_error("Invalid clock, fault position, or retry count");
        }
        if (retries == 0) check_wire(argv[1], fault_read);
        for (unsigned replay = 1; replay <= 2; ++replay) run(argv[1], fault_read, retries == 1, replay);
        std::cout << "PASS DallasTemperature @ " << board.clock_mhz << " MHz, fault read="
                  << fault_read << ", retry count=" << retries << '\n';
        return 0;
    } catch (const std::exception& error) {
        std::cerr << '\n' << error.what() << '\n';
        return 1;
    }
}
