# Lua runs it all from boot (the bodies are generated, see qemu/make-sd.sh)
# every display write is sent (not merged while the display is behind),
# so that the display bytes do not depend on timing (lua/display.lua)
lua require("display").Coalesce = false
run cmd/menu-body.cmd
quit 0
