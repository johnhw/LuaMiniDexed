-- roundrobin.lua: each key struck goes to the next of some TGs, or to one at random; and no two notes quite alike, by small
-- chance changes of their time, loudness and pitch. With one TG it is those alone: a humaniser.
--
-- Menu: Round Robin (at the end of the main menu)
--   First TG, TGs   the group: 1 and 3 are TGs 1, 2 and 3. Those of them that hear a key (their channel, device and
--                   zone) take turns; the other TGs play as ever
--   Order           Turns, or Random (never the same one twice running)
--   Time            a note comes up to so many ms late (never early: nobody knows what you will play)
--   Loudness        its velocity up to so many % more or less
--   Pitch           up to so many cents to either side
--
-- Give the TGs nearly the same voice, each with its own detune or attack; or quite different ones. The settings are
-- saved with the performance. A pedal, the bend and the wheel go to all of them.

local expression = require "expression"
local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"
local performance = require "performance"
local synth = require "synth"

local cfg = performance.script_settings("roundrobin", {
  { "first", "number", 1, min = 1, max = 32, label = "First TG" },
  { "tgs", "number", 2, min = 1, max = 16, label = "TGs" },
  { "order", "choice", "Turns", choices = { "Turns", "Random" } },
  { "time", "number", 0, min = 0, max = 50, format = function(v) return v .. " ms" end },
  { "loudness", "number", 0, min = 0, max = 50, format = function(v) return v .. "%" end },
  { "pitch", "number", 0, min = 0, max = 50, format = function(v) return require("kinds").with_unit(tostring(v), "ct") end },
})

local down = {}                 -- [channel * 128 + note] = { tgs = { [tg] = true: struck it }, skip =, delay = }
local last = 0                  -- the TG that had the last note
local struck                    -- the note at hand, for its pitch: { tg, note }

-- The TGs of the group that hear a note, in order
local function hearing(ch, note, msg)
  local list = {}
  for _, tg in ipairs(midi.hearing(ch, msg)) do
    local gains = synth.note_gains[tg]
    if tg >= cfg.first and tg < cfg.first + cfg.tgs and not (gains and gains[note] == 0) then
      list[#list + 1] = tg
    end
  end
  return list
end

local function choose(list)
  if cfg.order == "Random" and #list > 1 then
    local others = {}
    for _, tg in ipairs(list) do if tg ~= last then others[#others + 1] = tg end end
    return others[math.random(#others)]
  end
  for _, tg in ipairs(list) do if tg > last then return tg end end
  return list[1]
end

-- (after the scripts that move notes: by what they made of it)
hooks.on("midi.note_on", function(ch, _, _, msg)
  local note = msg.data[1]
  local list = hearing(ch, note, msg)
  if #list == 0 then return end
  last = choose(list)
  local k = ch * 128 + note
  local d = down[k] or { tgs = {}, delay = 0 }          -- (struck again with no note off: that ends both)
  down[k] = d
  d.tgs[last], d.skip = true, {}
  msg.skip, msg.delay = {}, math.random() * cfg.time
  d.delay = math.max(d.delay, msg.delay)
  for _, tg in ipairs(list) do
    if tg ~= last then msg.skip[tg] = true end
    if not d.tgs[tg] then d.skip[tg] = true end
  end
  local by = 1 + (2 * math.random() - 1) * cfg.loudness / 100
  msg.data[2] = math.max(1, math.min(127, math.floor(msg.data[2] * by + 0.5)))
  struck = cfg.pitch > 0 and { last, note } or nil
end, { order = 20 })

hooks.on("midi.note_off", function(ch, _, _, msg)
  local k = ch * 128 + msg.data[1]
  local d = down[k]
  if not d then return end
  down[k] = nil
  for tg in pairs(msg.skip or {}) do d.skip[tg] = true end     -- (those that a script before this one left out)
  msg.skip, msg.delay = d.skip, d.delay
end, { order = 20 })

hooks.on("midi.after", function()
  if not struck then return end
  expression.note_pitch(struck[1], struck[2], (2 * math.random() - 1) * cfg.pitch / 100)
  struck = nil
end)

hooks.on("midi.panic", function(ch)
  for k in pairs(down) do if ch == nil or math.floor(k / 128) == ch then down[k] = nil end end
end)

hooks.on("menu.build", function(menus) menu.add(menus.main, menu.settings("Round Robin", cfg)) end)
