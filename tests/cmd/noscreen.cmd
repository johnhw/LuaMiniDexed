# Without the HDMI screen (tests/run-boot.sh): its UI's modules are not
# loaded (but themes, whose names the menus' Screen has), and the PC keyboard's keys and the menus go on: F1, F12 (whose
# actions are the screen's), down, Enter
lua local n = 0 for _, m in ipairs { "help", "panels", "menuview", "menukeys", "screenconsole", "lineedit" } do if package.loaded[m] then n = n + 1 end end print("noscreen: modules", n)
lua local pk, ffi = require "pckeyboard", require "ffi" local parse, r = pk.new(function() end), ffi.new("uint8_t[7]") for _, c in ipairs { 0x3A, 0x45, 0x51, 0x28 } do r[1] = c parse(r, 7) r[1] = 0 parse(r, 7) end print("noscreen: keys")
menu select
lua for _, p in ipairs(require("fault").problems) do print("problem:", p.where, p.text) end
quit 0
