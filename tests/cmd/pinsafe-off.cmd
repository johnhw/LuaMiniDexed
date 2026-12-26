# The demo off (tests/run-pinsafe.sh)
wait until 20000 require('main').settled
lua print("pinsafe-check loaded " .. tostring(package.loaded.pinsafe))
wait 200
quit
