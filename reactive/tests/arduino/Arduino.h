#pragma once

#include <cstddef>
#include <cstdint>

#define PROGMEM
inline uint8_t pgm_read_byte(const uint8_t* address) { return *address; }

using byte = uint8_t;

template <typename T>
constexpr T constrain(T value, int lower, int upper) {
    if (value < lower) return static_cast<T>(lower);
    if (value > upper) return static_cast<T>(upper);
    return value;
}

constexpr uint8_t LOW = 0, HIGH = 1;
constexpr uint8_t INPUT = 0, OUTPUT = 1;

void pinMode(uint8_t pin, uint8_t mode);
void digitalWrite(uint8_t pin, uint8_t value);
int digitalRead(uint8_t pin);
void delayMicroseconds(unsigned int micros);
void delay(unsigned long millis);
unsigned long millis();
void yield();
inline void noInterrupts() {}
inline void interrupts() {}
