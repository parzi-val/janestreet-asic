"""Generate Reactive programs. No packet samples or expected responses enter the decoders."""


def clocked(fields, edge="rise", select=None, latch=None, skip=0, checks="", reply=""):
    # GPIO 0 clock, 1 serial input, 2 select/frame, 6 optional reply.
    body = f"input 2\n{select} r0\nbz bad\n" if select else ""
    body += "input 0\n"
    for _ in range(skip):
        body += f"{edge} r0\nbz bad\n"
    for i, width in enumerate(fields):
        if i == 6:
            body += "store r0 0\n"
        scratch = 0 if i == 6 else 6
        body += f"""ldi r{i} 0
ldi r7 {width}
bits{i}: {edge} r{scratch}
bz bad
input 1
sample r{scratch}
input 0
shl r{i}
or r{i} r{scratch}
addi r7 -1
bnz bits{i}
"""
    if len(fields) == 7:
        body += "load r0 0\n"
    if latch:
        body += f"input 2\n{latch} r6\nbz bad\n"
    body += checks + "\n" + reply + "\n"
    body += "".join(f"report {i+1} r{i}\n" for i in range(len(fields)))
    return body + "halt\nbad: ldi r7 1\nreport 15 r7\nhalt\n"


PS2 = """input 0
fall r0
bz bad
input 1
sample r0
bnz bad
ldi r0 0
ldi r2 0
ldi r3 8
byte: input 0
fall r1
bz bad
input 1
sample r1
ror8 r0
xor r2 r1
addi r3 -1
bnz byte
input 0
fall r1
bz bad
input 1
sample r1
xor r2 r1
bz bad
input 0
fall r1
bz bad
input 1
sample r1
bz bad
report 1 r0
halt
bad: ldi r0 1
report 15 r0
halt"""

DHT = """input 0
fall r0
bz bad
rise r0
bz bad
fall r0
bz bad
li r5 48us
ldi r4 5
ldi r3 0
byte: ldi r2 8
ldi r0 0
bit: rise r1
bz bad
fall r6
bz bad
sub r6 r1
shl r0
cmp r6 r5
blt short
addi r0 1
short: addi r2 -1
bnz bit
addi r4 -1
bz checksum
report 1 r0
add r3 r0
jmp byte
checksum: ldi r1 255
and r3 r1
cmp r0 r3
bnz bad
report 2 r0
halt
bad: ldi r0 1
report 15 r0
halt"""

# Poll both normally-high rails, collect the two parity groups separately.
WIEGAND = """ldi r2 13
ldi r3 0
ldi r4 0
ldi r5 0
again: input 0
sample r0
bz zero
input 1
sample r0
bnz again
ldi r1 1
jmp got
zero: ldi r1 0
got: rise r6
bz bad
shl r3
or r3 r1
xor r4 r1
addi r2 -1
bnz again
cmp r4 r5
bnz bad
cmpi r5 1
bz done
mov r7 r3
ldi r5 1
ldi r3 0
ldi r2 13
jmp again
done: li r6 4095
and r7 r6
shr r3
report 1 r7
report 2 r3
halt
bad: ldi r0 1
report 15 r0
halt"""

MW_REPLY = """output 6
drive low
li r4 0xa53c
xor r4 r1
ldi r5 16
send: rise r6
bz bad
shl r4
bbit one
drive low
jmp advance
one: drive high
advance: addi r5 -1
bnz send
input 2
fall r6
bz bad
drive release"""

PWM = """input 0
rise r0
bz bad
fall r1
bz bad
rise r2
bz bad
sub r1 r0
sub r2 r0
report 1 r1
report 2 r2
halt
bad: fault"""


DMX = """input 0
fall r0
bz bad
rise r1
bz bad
sub r1 r0
li r2 88us
cmp r1 r2
blt bad
li r5 4us
ldi r7 3
slot: fall r0
bz bad
li r3 2us
add r0 r3
until r0
sample r1
bnz bad
ldi r4 8
ldi r2 0
bit: add r0 r5
until r0
sample r1
ror8 r2
addi r4 -1
bnz bit
add r0 r5
until r0
sample r1
bz bad
add r0 r5
until r0
sample r1
bz bad
cmpi r7 3
bnz emit
cmpi r2 0
bnz bad
emit: report 1 r2
addi r7 -1
bnz slot
halt
bad: ldi r0 1
report 15 r0
halt"""

STEPPER = """ldi r0 0
ldi r1 12
step: input 0
rise r2
bz bad
input 1
sample r2
bz reverse
addi r0 1
jmp next
reverse: addi r0 -1
next: addi r1 -1
bnz step
report 1 r0
halt
bad: fault"""

GRAY = """mov r1 r0
decode: shr r1
bz done
xor r0 r1
jmp decode
done: nop"""

SWD = """ldi r1 0
ldi r2 4
mov r3 r0
ldi r4 0x83
and r3 r4
cmpi r3 0x81
bnz bad
mov r3 r0
shr r3
shr r3
shr r3
parity: xor r1 r3
shr r3
addi r2 -1
bnz parity
mov r2 r0
shr r2
shr r2
xor r2 r1
ldi r4 1
and r2 r4
bnz bad"""

# SD command CRC7. Fold each input bit into the top bit and advance the LFSR.
def sd_command():
    code = clocked([8, 16, 16, 8], select="fall", latch="rise")
    crc = """mov r4 r0
ldi r5 192
and r4 r5
cmpi r4 64
bnz bad
ldi r4 0
ldi r5 9
ldi r6 127
"""
    for i, width in enumerate((8, 16, 16)):
        crc += f"store r{i} {i}\n"
        if i == 0:
            crc += "swap r0\n"
        crc += f"""ldi r7 {width}
crc{i}: shl r{i}
bnbit zero{i}
shl r4
cmpi r4 128
blt mix{i}
jmp next{i}
zero{i}: shl r4
cmpi r4 128
blt next{i}
mix{i}: xor r4 r5
next{i}: and r4 r6
addi r7 -1
bnz crc{i}
load r{i} {i}
"""
    crc += "shl r4\naddi r4 1\ncmp r4 r3\nbnz bad\n"
    return code.replace("report 1 r0", crc + "report 1 r0")


DALI = """input 0
fall r0
bz bad
li r1 208us
add r0 r1
li r1 417us
ldi r2 17
ldi r3 0
cell: until r0
sample r4
add r0 r1
until r0
sample r5
cmp r4 r5
bz bad
cmpi r2 17
bnz data
cmpi r5 1
bnz bad
data: shl r3
or r3 r5
add r0 r1
addi r2 -1
bnz cell
ldi r2 4
stop: until r0
sample r5
bz bad
add r0 r1
addi r2 -1
bnz stop
report 1 r3
halt
bad: ldi r0 1
report 15 r0
halt"""

QUAD = """ldi r0 0
ldi r1 0
ldi r7 12
poll: input 0
sample r2
input 1
sample r3
mov r4 r3
shl r4
or r4 r2
mov r5 r4
xor r5 r1
bz poll
cmpi r5 3
bz bad
xor r3 r1
ldi r6 1
and r3 r6
bz negative
addi r0 1
jmp next
negative: addi r0 -1
next: mov r1 r4
addi r7 -1
bnz poll
report 1 r0
halt
bad: ldi r0 1
report 15 r0
halt"""


def lin_header():
    # 20 kbaud 8N1, break + delimiter, sync and protected identifier.
    code = """input 0
fall r0
bz bad
rise r1
bz bad
sub r1 r0
li r2 650us
cmp r1 r2
blt bad
li r5 50us
ldi r7 2
slot: fall r0
bz bad
li r3 25us
add r0 r3
until r0
sample r1
bnz bad
ldi r4 8
ldi r2 0
bit: add r0 r5
until r0
sample r1
ror8 r2
addi r4 -1
bnz bit
add r0 r5
until r0
sample r1
bz bad
addi r7 -1
bz pid
cmpi r2 85
bnz bad
jmp slot
pid: nop
"""
    for mask, expected in ((0x57, 0), (0xba, 1)):
        code += f"""ldi r1 {mask}
and r1 r2
ldi r3 0
ldi r4 8
xor{mask}: xor r3 r1
shr r1
addi r4 -1
bnz xor{mask}
ldi r1 1
and r3 r1
cmpi r3 {expected}
bnz bad
"""
    return code + "ldi r1 63\nand r2 r1\nreport 1 r2\nhalt\nbad: ldi r0 1\nreport 15 r0\nhalt"


APA = """cmpi r0 0
bnz bad
cmpi r1 0
bnz bad
li r6 0xe000
mov r7 r2
and r7 r6
cmp r7 r6
bnz bad
li r6 65535
cmp r4 r6
bnz bad
cmp r5 r6
bnz bad"""


def programs():
    return {
        "dali": DALI, "lin": lin_header(), "quadrature": QUAD,
        "apa102": clocked([16]*6, checks=APA),
        "dmx512": DMX, "step_dir": STEPPER, "sd_command": sd_command(),
        "ssi_gray": clocked([12], checks=GRAY),
        "swd": clocked([8], checks=SWD),
        "ps2": PS2, "am2302": DHT, "wiegand26": WIEGAND, "pwm": PWM,
        "microwire": clocked([3, 8], select="rise", checks="cmpi r0 6\nbnz bad", reply=MW_REPLY),
        "mdio": clocked([16, 16, 4, 5, 5, 2, 16], checks="""
li r7 65535
cmp r0 r7
bnz bad
cmp r1 r7
bnz bad
cmpi r2 5
bnz bad
cmpi r5 2
bnz bad"""),
        "i2s": clocked([16, 16], select="fall", skip=1),
        "tdm": clocked([16]*4, select="rise", skip=1),
        "tlc5620": clocked([2, 1, 8], edge="fall", latch="fall"),
        "max7219": clocked([4, 4, 8], select="fall", latch="rise"),
        "st7735": clocked([8, 16, 16], select="fall", latch="rise",
                          checks="cmpi r0 42\nbnz bad"),
    }
