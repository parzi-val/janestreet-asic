; Fast-mode combined read, TX queue holds 7-bit address followed by register.
; Pin 0 is SCL, pin 1 is SDA. Output values stay zero. OE pulls the bus low.
.equ SCL, 1
.equ SDA, 2
.equ BUS, 3
.equ LOW, (CLOCK_HZ * 15 + 9999999) // 10000000
.equ HIGH, (CLOCK_HZ + 999999) // 1000000
.equ LIMIT, (CLOCK_HZ + 4999) // 5000

    timeout LIMIT
idle:
    pull
    mov scratch, osr
    mov osr, osr, left
    call start
    call write
    pull
    call write
    call start
    mov osr, scratch, left1
    call write
    mov isr, zero
    setx 9
read_bit:
    delay LOW
    set SCL, 0, 0
    wait 0, high, expired
    delay HIGH
    in 1, left, 0
    set SCL, 0, SCL
    jmp read_bit, x--
    ; SDA is released during all nine clocks. Discard the ninth sample.
    mov isr, isr, right
    call stop
    push
    jmp idle

start:
    set SDA, 0, 0
    delay LOW
    set SCL, 0, 0
    wait 0, high, expired
    wait 1, high, expired
    delay HIGH
    set SDA, 0, SDA
    delay HIGH
    set SCL, 0, SCL
    ret

write:
    setx 8
write_bit:
    out 1, left, 7, oe, invert
    delay LOW
    set SCL, 0, 0
    wait 0, high, expired
    delay HIGH
    set SCL, 0, SCL
    jmp write_bit, x--
    set SDA, 0, 0
    delay LOW
    set SCL, 0, 0
    wait 0, high, expired
    delay HIGH
    jmp nack, high, 1
    set SCL, 0, SCL
    ret

stop:
    set SDA, 0, SDA
    delay LOW
    set SCL, 0, 0
    wait 0, high, expired
    delay HIGH
    set SDA, 0, 0
    jmp expired, fault
    ret

nack:
    set SCL, 0, SCL
    fault 0x81
    jmp stop

expired:
    halt
