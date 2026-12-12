# TX FIFO input is the seven-bit target address followed by the register byte.
# A latched byte supplies SLA+W and SLA+R after a one-bit left shift.
format i2c tx tail1
first 1500ns
second 1000ns
latch
pins 3
waitpin 0 1
waitpin 1 1
pins 1
delay 800ns
pins 0
shiftlatched shl0
jnack stop
shift 1
jnack stop
pins 2
delay 1500ns
pins 3
waitpin 0 1
delay 800ns
pins 1
delay 800ns
pins 0
shiftlatched shl1
jnack stop
format i2c rx tail1
shift 1
stop: pins 0
delay 1500ns
pins 1
waitpin 0 1
delay 800ns
pins 3 halt
