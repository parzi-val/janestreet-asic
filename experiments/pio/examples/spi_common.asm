; Four-byte, MSB-first SPI controller burst.
; SCK=0 MOSI=1 MISO=2 CSn=3. HALF gives 5 MHz @ 60 MHz.
.equ HALF, 6
.equ BYTES, 4
.equ DRIVE, 0b1011
.equ CLOCK, 1

    set DRIVE, 8 | CPOL, DRIVE
idle:
    pull
    sety BYTES
    set DRIVE, CPOL, DRIVE
    jmp byte
next:
    pull
byte:
    mov isr, zero
    setx 8
bit:
.if CPHA
    set CLOCK, CPOL ^ 1, CLOCK
    out 1, left, 7
    delay HALF - 2
    set CLOCK, CPOL, CLOCK
    in 2, left, 0
    delay HALF - 3
    jmp bit, x--
.else
    out 1, left, 7
    delay HALF - 3
    set CLOCK, CPOL ^ 1, CLOCK
    in 2, left, 0
    delay HALF - 2
    set CLOCK, CPOL, CLOCK
    jmp bit, x--
.endif
    push
    jmp next, y--
    delay HALF
    set DRIVE, 8 | CPOL, DRIVE
.if RUN_ONCE
    halt
.else
    jmp idle
.endif
