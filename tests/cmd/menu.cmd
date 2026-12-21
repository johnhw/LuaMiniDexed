# Lua runs it all from boot (the bodies are generated, see qemu/make-sd.sh)
# every display write is sent (not merged while the display is behind),
# so that the display bytes do not depend on timing (lua/display.lua)
lua require("display").Coalesce = false
# (the boot's problems message first: it shows once the start-up
# performance plays, and the run would race it)
wait until 10000 require("main").settled
wait 50
run cmd/menu-body.cmd
quit 0
