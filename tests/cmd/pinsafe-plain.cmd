# The demo on, on QEMU as it is (tests/run-pinsafe.sh)
wait until 20000 require('main').settled
wait 6000
pinsafe
pinsafe page
wait 500
pinsafe off
wait 500
quit
