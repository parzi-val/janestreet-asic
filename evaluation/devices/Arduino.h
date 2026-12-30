#pragma once
#include <stdint.h>
#include <math.h>
#include <stdlib.h>
#define INPUT_PULLUP 2
#define OUTPUT 1
#define HIGH 1
#define LOW 0
#define microsecondsToClockCycles(us) ((us) * 60)
void pinMode(uint8_t, uint8_t);
void digitalWrite(uint8_t, uint8_t);
int digitalRead(uint8_t);
void delay(unsigned long);
void delayMicroseconds(unsigned long);
unsigned long millis();
inline void noInterrupts() {}
inline void interrupts() {}
using word = uint16_t;
