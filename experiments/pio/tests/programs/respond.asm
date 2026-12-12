; Lane 0 owns pin 4, but asks to drive pin 5 as well to test ownership.
    timeout 32
    set 0x30, 0x20, 0x30
arm:
    wait 6, rise, expired
    set 0x10, 0x10, 0x10
    wait 6, fall
    set 0x10, 0, 0x10
    jmp arm
expired:
    halt
