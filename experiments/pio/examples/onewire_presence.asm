; Standard-speed reset and presence on open-drain GPIO 6.
.equ BUS, 64
.equ SAMPLE, CLOCK_HZ // 500000
.equ PRESENCE_OFFSET, CLOCK_HZ * 30 // 1000000
.equ PRESENCE_WIDTH, CLOCK_HZ * 120 // 1000000
reset:
    wait 6, low
    setx 225
qualify:
    delay SAMPLE - 2
    jmp reset, high, 6
    jmp qualify, x--
    wait 6, high
    delay PRESENCE_OFFSET
    set BUS, 0, BUS
    delay PRESENCE_WIDTH - 1
    set BUS, 0, 0
    jmp reset
