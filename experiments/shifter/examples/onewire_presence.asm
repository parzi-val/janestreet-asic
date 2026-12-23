# GPIO 6 is an open-drain 1-Wire bus. The tail sample qualifies the reset.
format raw bits=1 tail1
phases data-od check0 branch-on-tail
first 1
second 1
route sample=6 data=6
pins 2
reset: waitpin 6 0
delay 60000ns
delay 60000ns
delay 60000ns
delay 60000ns
delay 60000ns
delay 60000ns
delay 60000ns
delay 50000ns
shift 1
jnack reset
waitpin 6 1
delay 20000ns
pins 0
delay 60000ns
delay 60000ns
pins 2
waitpin 6 1
jump reset
