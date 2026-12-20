# The welcome at boot (tests/run-welcome.sh): shown, the menus' screen
# underneath; a PC key (pressed and released) ends it, and plays nothing
wait 1500
lua local d, m = require "display", require "menu"; print("welcome-check boot: " .. table.concat(d.welcome_lines() or { "none" }, "|") .. " over " .. table.concat({ m.shown_text() }, "|"))
lua local r = require("ffi").new("uint8_t[7]"); local k = require("midi").keys; r[1] = 0x1D; k(r, 7, "umidi1"); r[1] = 0; k(r, 7, "umidi1")
lua print("welcome-check after a key: " .. table.concat(require("display").welcome_lines() or { "none" }, "|"))
quit 0
