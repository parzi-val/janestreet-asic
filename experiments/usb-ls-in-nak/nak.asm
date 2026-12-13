# Three output bits are {unused, D+, D-}. GPIO 2 is the trigger input.
# pins and delay consume two extra clocks per run, so use 38 for one bit.
# The 32-word store wraps to the start after releasing both outputs.
format raw
pins 1
route sample=2
waitpin 2 1
pins 2
route sample=2 clock=0 data=1
delay 38
pins 1
delay 38
pins 2
delay 38
pins 1
delay 38
pins 2
delay 38
pins 1
delay 38
pins 2
delay 78
pins 1
delay 78
pins 2
delay 118
pins 1
delay 78
pins 2
delay 38
# Drive 80 clocks of SE0, 40 clocks of J, and then release the pair.
pins 0
delay 78
pins 1
delay 38
route sample=2
