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

-- The menu's idea of a key's drum is the engine's, over the keyboard, in several kits
function M.keys()
  local wrong, seen = {}, 0
  for _, kit in ipairs { 1, 5, 10 } do
    S.load_bank_voice(1, 1, kit)
    for key = 0, 127, kit == 1 and 1 or 7 do
      N.md_tg_control(1, S.Control.panic, 0)
      pump.wait(12)
      S.note_on(1, key, 100)
      pump.wait(6)
      local drum, heard = drumkeys.find(1, key), engine()
      if drum then seen = seen + 1 end
      if not (heard .. " "):find(" " .. tostring(drum) .. " ", 1, true) then wrong[#wrong + 1] = kit .. ":" .. key .. " " .. tostring(drum) .. " heard" .. heard end
    end
  end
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
  print("TIME", menu.go("/TG1/Edit Voice/Drum 1/Volume/Time"), shown())
  print("WAITS", menu.go("/TG1/Edit Voice/Drum by Key"), shown())
end
function M.found() print("FOUND", menu.path()) menu.go("/TG1/Edit Voice/Play") end
function M.stays() print("STAYS", menu.path()) end

return M
