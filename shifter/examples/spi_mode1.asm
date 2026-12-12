# Preload four bytes before START. Read four full-duplex results afterward.
format spi mode=1 tx rx
first spi
second spi
pins 0
shift 4
pins 4 halt
