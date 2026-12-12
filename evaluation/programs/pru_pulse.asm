    clr 0x10
    oe_on 0x10
trigger:
    getc 6
    bnc trigger
    set 0x10
    wait 11
    clr 0x10
falling:
    getc 6
    bc falling
    jmp trigger
