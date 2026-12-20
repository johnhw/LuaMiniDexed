# The welcome at boot (tests/run-welcome.sh): shown, the menus' screen
# underneath; a PC key (pressed and released) ends it, and plays nothing
wait 1500
lua local d, m = require "display", require "menu"; print("welcome-check boot: " .. table.concat(d.welcome_lines() or { "none" }, "|") .. " over " .. table.concat({ m.shown_text() }, "|"))
lua rawset(_G, "WELCOME_NOTES", 0); require("hooks").on("midi.note_on", function() rawset(_G, "WELCOME_NOTES", rawget(_G, "WELCOME_NOTES") + 1) end, { name = "welcome-check" })
lua local r = require("ffi").new("uint8_t[7]"); local k = require("midi").keys; r[1] = 0x1D; k(r, 7, "umidi1"); r[1] = 0; k(r, 7, "umidi1")
lua print("welcome-check after a key: " .. table.concat(require("display").welcome_lines() or { "none" }, "|") .. ", notes " .. rawget(_G, "WELCOME_NOTES"))
quit 0
