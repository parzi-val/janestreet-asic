# Two MSB-first bytes on an active-low strobe with a high prefix and low tail.
# Pin 5 is open drain, pin 4 is a push-pull strobe, and pin 6 carries peer data.
# The peer supplies eight payload bits and a high tail.
format raw tx rx tail0
phases invert sample-trailing prefix1 check1 data-od
route clock=4 data=5 sample=6
first 7
second 4
shift 2
halt
