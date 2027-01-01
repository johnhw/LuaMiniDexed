-- transpose.lua: an example user script. Transposes the notes played on
-- every channel, with a "Transpose" item at the end of the main menu.
--
-- On the release's card it is in Performance > Scripts: On for this performance, Always for
-- every one. Or send it over MIDI: tools/lua-sysex.py load transpose.lua --port "MiniDexed"
--
-- Each note off goes to the note its note on played, even if the
-- transposition changed in between, so no note hangs.

local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"

local transpose = 0
local playing = {}      -- [channel * 128 + note] = the note played

local function clamp(n)
  return math.max(0, math.min(127, n))
end

hooks.on("midi.note_on", function(ch, note, _, msg)
  local key, played = ch * 128 + note, clamp(note + transpose)
  local before = playing[key]   -- (struck again with no note off: two keyboards on a channel)
  if before and before ~= played then midi.note_off(ch, before) end
  playing[key] = played
  msg.data[1] = played
end)

hooks.on("midi.note_off", function(ch, note, _, msg)
  local key = ch * 128 + note
  msg.data[1] = playing[key] or note    -- (a key held since before this loaded: as it is)
  playing[key] = nil
end)

hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.value_item {
    name = "Transpose", min = -24, max = 24,
    get = function() return transpose end,
    set = function(v) transpose = v end,
    format = function(v) return v > 0 and "+" .. v or tostring(v) end,
  })
end)

return {
  -- When the script is unloaded or replaced: release the notes it moved
  unload = function()
    for key, played in pairs(playing) do
      midi.note_off(math.floor(key / 128), played)
    end
  end,
}
