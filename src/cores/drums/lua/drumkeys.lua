-- drumkeys.lua (the core drums): Edit Voice > Drum by Key: waits for a key, and goes to the drum that it plays, as sixteen are many to turn through.
-- Started as the description's code (src/cores/api.md). The key is played too, to hear which it is.

local hooks = require "hooks"

local M = {}

-- The drum (from 1) that TG tg's kit has for key: as CToneGenerator::Find has it (tonegenerator.cpp; tests/core-drums.lua holds them together)
function M.find(tg, key)
  local S = require "synth"
  local function of(d, name) return S.voice_number(tg, ("drum%d.%s"):format(d, name)) end
  local play = S.voice_number(tg, "play")
  if play >= 1 then return play end
  for _, way in ipairs { -12, 12 } do
    local k = key
    while k >= 0 and k < 128 do
      local best, least = nil, 1000
      for d = 1, 16 do
        local first, last, layer = of(d, "key"), of(d, "last"), of(d, "layer")
        local keys = k == first and 0 or last - first
        if k >= first and (k == first or k <= last) and keys < least and (layer == 0 or layer == d)
           and (of(d, "tone") >= 1 or of(d, "noise") >= 1) then
          best, least = d, keys
        end
      end
      if best then return best end
      k = k + way
    end
  end
end

-- Waits while the item is shown: looked for as a key comes
local function struck(ch, key, velocity)
  local menu, S = require "menu", require "synth"
  local it, open = menu.current()
  if not open or not it.by_key or velocity == 0 then return end
  local tg = menu.tg()
  if not require("channels").matches(S.channel(tg), ch) then return end
  local drum = M.find(tg, key)
  if drum then require("sched").after(0, function() local from = math.floor((drum - 1) / 4) * 4 + 1
    menu.go(("/TG%d/Edit Voice/Drums %d-%d/Drum %d"):format(tg, from, from + 3, drum)) end) end
end

local function add(menus)
  if not menus["voice.drum"] then return end            -- (another synth's)
  require("menu").add(menus.edit_voice, { name = "Drum by Key", by_key = true, handler = { own = true,
    get = function(r, _, _, tg)
      r.title, r.text = "TG" .. tg, "Play a key"
      return r
    end } }, "Play")
end

function M.start()
  hooks.on("menu.build", add, { name = "drums", owner = false })
  hooks.on("midi.note_on", struck, { name = "drums", owner = false, order = 50 })
end

return M
