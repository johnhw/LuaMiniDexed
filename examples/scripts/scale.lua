-- scale.lua: no wrong notes. Each key that is not in the scale plays the nearest note that is, or none. (Not a tuning: the
-- notes are the piano's. A tuning is the TG's own Scale.)
--
-- Menu: Keys in Scale (at the end of the main menu)
--   Key, Scale    C Major, A Min Penta ...
--   Others        what the keys between do: Nearest (of two as near, the lower), or Silent
--   Channel       the MIDI channel it is for; 0: All
--
-- The settings are saved with the performance. Two keys may play one note: it ends with the last of them. A key that is let go
-- ends the note that it struck, whatever was turned meanwhile.

local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"
local performance = require "performance"
local scales = require "scales"

local cfg = performance.script_settings("scale", {
  { "key", "choice", "C", choices = scales.Keys },
  { "scale", "choice", "Major", choices = scales.Names },
  { "others", "choice", "Nearest", choices = { "Nearest", "Silent" } },
  { "channel", "number", 0, min = 0, max = 16, format = function(v) return v == 0 and "All" or tostring(v) end },
})

local playing = {}              -- [channel * 128 + key] = the note it plays, or false: none
local count = {}                -- [channel * 128 + note] = how many keys play it

-- A key's note has one key less: true if others still hold it
local function less(ch, note)
  local k = ch * 128 + note
  count[k] = (count[k] or 1) - 1
  if count[k] > 0 then return true end
  count[k] = nil
end

hooks.on("midi.note_on", function(ch, _, _, msg)
  if cfg.channel ~= 0 and ch ~= cfg.channel then return end
  local key = msg.data[1]       -- (as a script before this one left it)
  local to = scales.nearest(key, scales.of[cfg.scale], scales.key(cfg.key))
  if to < 0 then to = to + 12 elseif to > 127 then to = to - 12 end
  if to ~= key and cfg.others == "Silent" then to = false end
  local k = ch * 128 + key
  local before = playing[k]     -- (struck again with no note off: two keyboards on a channel)
  if before and not less(ch, before) and before ~= to then midi.note_off(ch, before) end
  playing[k] = to
  if not to then return true end
  count[ch * 128 + to] = (count[ch * 128 + to] or 0) + 1
  msg.data[1] = to
end)

hooks.on("midi.note_off", function(ch, _, _, msg)
  local k = ch * 128 + msg.data[1]
  local note = playing[k]
  playing[k] = nil
  if note == nil then return end        -- (held since before this loaded: as it is)
  if not note or less(ch, note) then return true end
  msg.data[1] = note
end)

hooks.on("midi.panic", function(ch)
  for _, t in ipairs { playing, count } do
    for k in pairs(t) do if ch == nil or math.floor(k / 128) == ch then t[k] = nil end end
  end
end)

hooks.on("menu.build", function(menus) menu.add(menus.main, menu.settings("Keys in Scale", cfg)) end)
