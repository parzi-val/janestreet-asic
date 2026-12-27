# Observe SCL on GPIO0 and SDA on GPIO1. The host supplies the ACK decision
# as a TX byte, then supplies the payload for an accepted read.
format raw rx bits=8
phases clock-feedback sample-trailing
route sample=1
first 3700ns
second 2500ns
waitpin 1 0
waitpin 0 0
shift 1
waitpin 0 0
format raw tx bits=1
phases clock-feedback sample-trailing data-od
route sample=1 data=1
shift 1
waitpin 0 0
# Release the open-drain ACK before changing the route and disabling data.
pins 2
route sample=1
format raw tx bits=8
phases launch-leading clock-feedback sample-trailing data-od
pins 2
route sample=1 data=1
shift 1
waitpin 0 0
pins 2 halt
