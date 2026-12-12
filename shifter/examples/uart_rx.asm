# Receive 115200 8N1 into the RX FIFO until STOP.
format uart lsb rx
first baud=115200
second baud=115200
receive: shift 4096
jump receive
