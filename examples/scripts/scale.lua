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
local synth = require "synth"

local cfg = performance.script_settings("scale", {
  { "key", "choice", "C", choices = scales.Keys },
  { "scale", "choice", "Major", choices = scales.Names },
  { "others", "choice", "Nearest", choices = { "Nearest", "Silent" } },
  { "channel", "number", 0, min = 0, max = 16, format = function(v) return v == 0 and "All" or tostring(v) end },
})

-- Two keyboards on one channel may play different TGs: so a key is its keyboard's too, and the keys of a note are counted
-- for each TG
local playing = {}              -- [the key, as it came in] = { ch =, key =, tgs = the TGs that had it, note = what it plays, or false: none }
local count = {}                -- [tg * 128 + note] = how many keys play it

local function name(ch, msg)
  return ("%s:%s:%s:%d:%d"):format(msg.device, tostring(msg.cable), tostring(msg.from), ch, msg.data[1])
end

-- A key let go: what it played, and the TGs where others still hold that (msg.skip), or nil if none do
local function let_go(k)
  local p = playing[k]
  playing[k] = nil
  if not p or not p.note then return p end
  local others
  for _, tg in ipairs(p.tgs) do
    local c = tg * 128 + p.note
    count[c] = (count[c] or 1) - 1
    if count[c] > 0 then
      others = others or {}
      others[tg] = true
    else count[c] = nil end
  end
  return p, others
end

-- ... and its note ended by this script, as no note off will
local function finish(k)
  local p, others = let_go(k)
  for _, tg in ipairs(p and p.note and p.tgs or {}) do
    if not (others and others[tg]) then synth.note_off(tg, p.note) end
  end
end

hooks.on("midi.note_on", function(ch, _, _, msg)
  if cfg.channel ~= 0 and ch ~= cfg.channel then return end
  local key = msg.data[1]       -- (as a script before this one left it)
  local to = scales.nearest(key, scales.of[cfg.scale], scales.key(cfg.key))
  if to < 0 then to = to + 12 elseif to > 127 then to = to - 12 end
  if to ~= key and cfg.others == "Silent" then to = false end
  local k = name(ch, msg)
  if playing[k] and playing[k].note ~= to then finish(k) else let_go(k) end     -- (struck again with no note off)
  local p = { ch = ch, key = key, note = to, tgs = midi.hearing(ch, msg) }
  playing[k] = p
  if not to then return true end
  for _, tg in ipairs(p.tgs) do count[tg * 128 + to] = (count[tg * 128 + to] or 0) + 1 end
  msg.data[1] = to
end)

hooks.on("midi.note_off", function(ch, _, _, msg)
  local p, others = let_go(name(ch, msg))
  if not p then return end      -- (held since before this loaded: as it is)
  if not p.note then return true end
  msg.data[1] = p.note
  if not others then return end
  local all = true
  msg.skip = msg.skip or {}
  for _, tg in ipairs(p.tgs) do
    if others[tg] then msg.skip[tg] = true else all = false end
  end
  return all
end)

hooks.on("midi.panic", function(ch)
  for k, p in pairs(playing) do if ch == nil or p.ch == ch then let_go(k) end end
end)

hooks.on("menu.build", function(menus) menu.add(menus.main, menu.settings("Keys in Scale", cfg)) end)

return {
  unload = function()           -- (the notes that are not their keys': no note off will find them)
    for k, p in pairs(playing) do if p.note ~= p.key then finish(k) end end
  end,
}
