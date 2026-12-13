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
constexpr unsigned max_retries = 2;
constexpr uint8_t status_register = 0x41, event_register = 0x45, dropped_register = 0x46;
constexpr uint32_t reply_tag = 11 << 16;
constexpr uint32_t good_crc = 0x33, bad_crc = 0x32, silent_report = 0x100;
using Replies = std::array<uint32_t, samples + max_retries>;

struct WireReply {
    std::array<uint8_t, 9> bytes{};
    uint64_t driven_ticks = 0;
};

WireReply read_wire(OneWire& wire, const uint8_t* rom) {
    if (!wire.reset()) throw std::runtime_error("Target missed the reset pulse");
    if (rom) wire.select(rom);
    else wire.skip();
    wire.write(0xbe);
    WireReply reply;
    const uint64_t before = board.target_drive_ticks();
    wire.read_bytes(reply.bytes.data(), reply.bytes.size());
    reply.driven_ticks = board.target_drive_ticks() - before;
    return reply;
}

void check_silent(const WireReply& reply) {
    if (reply.driven_ticks != 0) throw std::runtime_error("A silent reply drove the wire");
    for (uint8_t byte : reply.bytes) {
        if (byte != 0xff) throw std::runtime_error("A silent reply did not read back high");
    }
}

void print_attempt(uint32_t observation) {
    if (observation == silent_report) std::cout << " silent";
    else std::cout << " crc=" << std::hex << observation << std::dec;
}

void check_wire(const char* program, const Replies& replies) {
    board.upload(program);
    OneWire wire(bus_pin);
    auto other_address = address;
    other_address[1] ^= 1;
    other_address[7] = OneWire::crc8(other_address.data(), 7);
    check_silent(read_wire(wire, other_address.data()));

    std::cout << "Wire readings";
    for (unsigned reply = 1; reply <= replies.size(); ++reply) {
        const auto scratchpad = read_wire(wire, reply == samples ? nullptr : address.data());
        const uint32_t expected = replies[reply - 1];
        if (expected == silent_report) {
            check_silent(scratchpad);
            print_attempt(silent_report);
            continue;
        }
        for (unsigned index = 0; index < payload.size(); ++index) {
            if (scratchpad.bytes[index] != payload[index]) throw std::runtime_error("Unexpected scratchpad payload");
        }
        const uint8_t received_crc = scratchpad.bytes.back();
        print_attempt(received_crc);
        if (received_crc != expected || OneWire::crc8(scratchpad.bytes.data(), 8) != good_crc) {
            throw std::runtime_error("Wrong CRC on the wire for reply " + std::to_string(reply));
        }
    }
    std::cout << '\n';
}

void run(const char* program, const Replies& replies, unsigned retries, unsigned replay) {
    board.upload(program);
    OneWire wire(bus_pin);
    DallasTemperature driver(&wire);
    if (!driver.validAddress(address.data())) throw std::runtime_error("Invalid test ROM address");

    unsigned expected_attempts = 0;
    std::cout << "Replay " << replay << ", DallasTemperature reads";
    for (unsigned read = 1; read <= samples; ++read) {
        float expected = DEVICE_DISCONNECTED_C;
        for (unsigned attempt = 0; attempt <= retries; ++attempt) {
            if (replies.at(expected_attempts++) == good_crc) {
                expected = expected_temperature;
                break;
            }
        }
        const float temperature = driver.getTempC(address.data(), retries);
        if (temperature == DEVICE_DISCONNECTED_C) std::cout << " disconnected";
        else std::cout << ' ' << temperature;
        if (temperature != expected) {
            throw std::runtime_error("Wrong temperature or error on read " + std::to_string(read));
        }
    }
    std::cout << '\n';

    // Drain reports after the last read so host traffic cannot alter the fault sequence.
    const uint32_t status = board.read_register(status_register);
    if ((status & 7) != 3 || (status >> 4) != expected_attempts ||
        board.read_register(dropped_register) != 0) {
        throw std::runtime_error("Unexpected reply count, firmware fault or dropped report");
    }

    std::cout << "Target read attempts";
    for (unsigned reply = 1; reply <= expected_attempts; ++reply) {
        const uint32_t event = board.read_register(event_register);
        const uint32_t expected = replies[reply - 1];
        print_attempt(event & 0xffff);
        if (event != (reply_tag | expected)) {
            throw std::runtime_error("Wrong report on bus read " + std::to_string(reply));
        }
    }
    std::cout << '\n';
    if (board.read_register(status_register) != 1) {
        throw std::runtime_error("An unexpected report remains");
    }
}
}

int main(int argc, char** argv) {
    if (argc != 6) {
        std::cerr << "usage: arduino_peer image clock_mhz fault_kind fault_read retry_count\n";
        return 2;
    }
    try {
        board.clock_mhz = std::stoul(argv[2]);
        const std::string fault_kind = argv[3];
        const unsigned fault_read = std::stoul(argv[4]);
        const unsigned retries = std::stoul(argv[5]);
        if ((board.clock_mhz != 30 && board.clock_mhz != 60) || fault_read > samples || retries > max_retries) {
            throw std::runtime_error("Invalid clock, fault position, or retry count");
        }

        Replies replies;
        replies.fill(good_crc);
        if (fault_kind == "crc-then-silent") {
            if (fault_read != 3) throw std::runtime_error("Script starts on read 3");
            replies[2] = bad_crc;
            replies[3] = silent_report;
        } else if (fault_kind == "bad-crc" || fault_kind == "silent") {
            if (fault_read != 0) replies[fault_read - 1] = fault_kind == "bad-crc" ? bad_crc : silent_report;
        } else {
            throw std::runtime_error("Invalid fault kind");
        }

        check_wire(argv[1], replies);
        for (unsigned replay = 1; replay <= 2; ++replay) run(argv[1], replies, retries, replay);
        std::cout << "PASS DallasTemperature @ " << board.clock_mhz << " MHz, fault=" << fault_kind
                  << ", read=" << fault_read << ", retry count=" << retries << '\n';
        return 0;
    } catch (const std::exception& error) {
        std::cerr << '\n' << error.what() << '\n';
        return 1;
    }
}
