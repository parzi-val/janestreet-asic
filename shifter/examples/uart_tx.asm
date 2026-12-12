# Bytes from the TX FIFO are transmitted as 115200 8N1 until STOP.
format uart lsb tx
first baud=115200
second baud=115200
send: shift 1
jump send
