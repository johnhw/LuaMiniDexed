-- core-drums.lua: what tests/core-drums.sh runs in the kernel, as SD:/lua/drumtest.lua.

local N = require "native"
local S = require "synth"
local drumkeys = require "drumkeys"
local menu = require "menu"
local pump = require "tests.pump"

local M = {}

local function shown() return (table.concat({ menu.shown_text() }, "|"):gsub(" +", " ")) end
-- The drums that TG 1's engine plays now: its line of the dump
local function engine()
  for _, line in ipairs(S.dump()) do
    local list = line:match("^engine tg1 .*sounding(.*)$")
    if list then return list end
  end
end

-- The menu's idea of a key's drum is the engine's, over the keyboard, in several kits. In parts, each a command of
-- its own: all at once they were more than the 10 s the watchdog leaves one pass of Lua, in QEMU
local wrong, seen = {}, 0
function M.keys(kit, from, to, step)
  S.load_bank_voice(1, 1, kit)
  S.voice_set(1, "decay", 45)           -- (64 times as long: the dump takes QEMU 50 ms, and the shortest drums were over)
  for key = from, to, step do
    N.md_tg_control(1, S.Control.panic, 0)
    pump.wait(12)
    S.note_on(1, key, 100)
    pump.wait(6)
    local drum, heard = drumkeys.find(1, key), engine()
    if drum then seen = seen + 1 end
    if not (heard .. " "):find(" " .. tostring(drum) .. " ", 1, true) then
      wrong[#wrong + 1] = kit .. ":" .. key .. " " .. tostring(drum) .. " heard" .. heard
    end
  end
end
function M.keys_said()
  print("KEYS", #wrong, seen, wrong[1])
end

function M.menus()
  S.load_bank_voice(1, 1, 1)
  print("PAGE", menu.go("/TG1/Edit Voice/Drum 2/Filter/Cutoff"), shown())
  menu.event("press_up")
  print("NEXT", menu.path(), shown())
  menu.event("up")
  print("SET", S.voice_get(1, "drum3.cutoff"), S.voice_get(1, "drum2.cutoff"))
  menu.event("back") menu.event("back")
  print("BACK", menu.path())
  menu.go("/TG1/Edit Voice/Drum 4/Filter/Cutoff")
  menu.event("press_up")
  print("OVER", menu.path())
  menu.event("back") menu.event("back") menu.event("back")
  print("LIST", menu.path(), (select(3, menu.shown_text())))
  menu.event("back")
  print("ABOVE", menu.path(), (select(3, menu.shown_text())))
  menu.go("/TG1/Edit Voice/Drum 5/On")
  menu.event("press_down")
  print("UNDER", menu.path())
  print("CALLED", menu.go("/TG1/Edit Voice/Drums 9-12/11 Layer of 3"), menu.go("/TG1/Edit Voice/Drums 13-16/15 Free"), menu.go("/TG1/Edit Voice/Drums 1-4/3 Closed hat"))
  print("NOTE", menu.go("/TG1/Edit Voice/Drum 1/Pitch/Pitch"), menu.go("/TG1/Edit Voice/Drum 1/Pitch/Frequency"))
  S.voice_put(1, "drum1.fixed", 1)
  menu.event("home")
  print("FIXED", menu.go("/TG1/Edit Voice/Drum 1/Pitch/Frequency"), shown())
  menu.event("up")
  print("HZ", S.voice_get(1, "drum1.hz"))
  menu.event("down") menu.event("down") menu.event("down")
  print("HZ", S.voice_get(1, "drum1.hz"))
  S.voice_put(1, "drum1.fixed", 0)
  print("TIME", menu.go("/TG1/Edit Voice/Drum 1/Volume/Time"), shown())
  print("WAITS", menu.go("/TG1/Edit Voice/Drum by Key"), shown())
end
function M.found() print("FOUND", menu.path()) menu.go("/TG1/Edit Voice/Play") end
function M.stays() print("STAYS", menu.path()) end

return M
