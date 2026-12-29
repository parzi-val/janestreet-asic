#include "Arduino.h"
#include "board.h"

#include <fstream>
#include <stdexcept>

namespace sensor_sim {
namespace {
constexpr uint8_t bus_mask = (1 << bus_pin);
}

Board board;

bool Board::wire_high() const {
    bool chip_driving = (rtl.uio_oe & bus_mask) != 0;
    bool chip_level = (rtl.uio_out & bus_mask) != 0;
    if (chip_driving && (chip_level || (peer_driving && peer_level))) {
        throw std::runtime_error("Unexpected push-pull output or wire contention");
    }
    return !chip_driving && (!peer_driving || peer_level);
}

void Board::tick(uint64_t count) {
    elapsed_ticks += count;
    while (count-- != 0) {
        rtl.clk = 0;
        rtl.uio_in = wire_high() ? 0xff : uint8_t(0xff & ~bus_mask);
        rtl.eval();
        rtl.clk = 1;
        rtl.eval();
        if (rtl.uio_oe & bus_mask) ++drive_ticks;
    }
}

unsigned long Board::elapsed_millis() const {
    return elapsed_ticks / (clock_mhz * 1000);
}

uint8_t Board::beat(bool start, uint8_t nibble) {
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

void Board::write_register(uint8_t address, uint32_t data) {
    beat(true, 1);
    beat(false, address);
    beat(false, address >> 4);
    for (unsigned shift = 0; shift < 32; shift += 4) beat(false, data >> shift);
}

uint32_t Board::read_raw_register(uint8_t address) {
    beat(true, 0);
    beat(false, address);
    beat(false, address >> 4);
    uint32_t data = 0;
    for (unsigned shift = 0; shift < 32; shift += 4) {
        data |= static_cast<uint32_t>(beat(false, 0)) << shift;
    }
    return data;
}

void Board::upload(const char* image_path) {
    elapsed_ticks = 0;
    drive_ticks = 0;
    peer_driving = false;
    peer_level = false;
    rtl.uio_in = 0xff;
    rtl.ui_in = 0;
    rtl.rst_n = 0;
    rtl.ena = 1;
    tick(6);
    rtl.rst_n = 1;
    tick(6);
    program(image_path);
    tick(30);
}

#ifdef DEMO_BOARD_ADAPTER
#include DEMO_BOARD_ADAPTER
#else
uint32_t Board::read_register(uint8_t address) {
    return read_raw_register(address);
}

void Board::program(const char* image_path) {
#ifdef HYBRID_BENCH
    write_register(0x38, 1);
    if (read_raw_register(0x38) != 1) throw std::runtime_error("Reactive mode selection failed");
#endif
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
}
#endif
}

using sensor_sim::board;
using sensor_sim::bus_pin;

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
    board.tick(static_cast<uint64_t>(micros) * board.clock_mhz);
}

void delay(unsigned long millis) {
    board.tick(static_cast<uint64_t>(millis) * board.clock_mhz * 1000);
}

unsigned long millis() {
    return board.elapsed_millis();
}

void yield() {
    board.tick(board.clock_mhz);
}
