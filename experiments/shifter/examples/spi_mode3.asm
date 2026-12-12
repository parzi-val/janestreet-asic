# Preload four bytes before START. Read four full-duplex results afterward.
format spi mode=3 tx rx
first spi
second spi
pins 1
shift 4
pins 5 halt
