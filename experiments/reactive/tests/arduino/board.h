#pragma once

#include "Vtt_um_js_protocol_emulator.h"

#include <cstdint>

namespace sensor_sim {
constexpr uint8_t bus_pin = 6;

class Board {
public:
    unsigned clock_mhz = 60;
    bool peer_driving = false;
    bool peer_level = false;

    bool wire_high() const;
    void tick(uint64_t count = 1);
    unsigned long elapsed_millis() const;
    uint64_t target_drive_ticks() const { return drive_ticks; }
    uint32_t read_register(uint8_t address);
    void upload(const char* image_path);

private:
    Vtt_um_js_protocol_emulator rtl;
    uint64_t elapsed_ticks = 0;
    uint64_t drive_ticks = 0;

    uint8_t beat(bool start, uint8_t nibble);
    void write_register(uint8_t address, uint32_t data);
    uint32_t read_raw_register(uint8_t address);
    void program(const char* image_path);
};

extern Board board;
}
