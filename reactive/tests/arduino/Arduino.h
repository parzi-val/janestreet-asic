#pragma once

#include <cstdint>

#define PROGMEM
inline uint8_t pgm_read_byte(const uint8_t* address) { return *address; }

constexpr uint8_t LOW = 0, HIGH = 1;
constexpr uint8_t INPUT = 0, OUTPUT = 1;

void pinMode(uint8_t pin, uint8_t mode);
void digitalWrite(uint8_t pin, uint8_t value);
int digitalRead(uint8_t pin);
void delayMicroseconds(unsigned int micros);
inline void noInterrupts() {}
inline void interrupts() {}
