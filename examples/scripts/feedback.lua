-- feedback.lua: values sent back to a controller, for its LED rings and motor faders.
--
-- When something moves a value that one of the controller's knobs has (the menus, another performance,
-- a script), the knob's CC goes back to the controller with the value as it is now, so its ring or
-- fader shows it. What the knob itself sends is not sent back.
--
-- The knobs are those learnt (MIDI learn), and those of midi.cc: each CC on the channel of the
-- first TG that has it. Set Device to the controller's name here: the console's "stats" command
-- lists those that have sent something. It must be connected both ways. Most controllers have a
-- setting that lets CCs move the LEDs
-- (often "MIDI feedback", or "external LED control").
--
-- (Written with no such controller at hand to try it on: only what it sends has been checked.)

local config = require "config"
local hooks = require "hooks"
local learn = require "learn"
local midi = require "midi"
local sched = require "sched"
local synth = require "synth"
local targets = require "targets"

local Device = "umidi1"
local Channel = 1               -- for a CC that is not one TG's ("reverb.size"), if it was not learnt
local EveryMs = 50              -- how often the values are looked at
local MostAtOnce = 8            -- CCs sent then, at most: a slow controller is not overrun

local knobs = {}                -- { ch, cc, t (the target), last (the value the controller has) }

local function add(list, seen, ch, cc, path)
  local key = ch * 128 + cc
  local t = targets.find(path)
  -- (what has no value to show, such as the mod wheel or a pedal, is left out)
  if seen[key] or not t or targets.position(t) == nil then return end
  seen[key] = true
  local was
  for _, k in ipairs(knobs) do if k.ch == ch and k.cc == cc then was = k.last end end
  list[#list + 1] = { ch = ch, cc = cc, t = t, last = was }
end

local function find_knobs()
  local list, seen = {}, {}
  for _, x in ipairs(learn.list()) do add(list, seen, x.channel, x.cc, x.path) end
  for cc, name in pairs(config.get("midi.cc")) do
    if type(name) == "string" and not name:match("^action:") then
      local t = targets.find(name)
      if t and t.per_tg and not t.tg then
        for tg = 1, synth.tg_count() do
          local ch = synth.channel(tg)
          if type(ch) == "number" then add(list, seen, ch, cc, ("tg%d.%s"):format(tg, name)) end
        end
      elseif t then
        add(list, seen, Channel, cc, name)
      end
    end
  end
  knobs = list
end

-- What the controller sends, it shows already
hooks.on("midi.cc", function(ch, cc, value, msg)
  if msg.device ~= Device then return end
  for _, k in ipairs(knobs) do
    if k.ch == ch and k.cc == cc then k.last = value end
  end
end)

local at = 0
sched.every(EveryMs, function()
  local sent = 0
  for _ = 1, #knobs do
    at = at % #knobs + 1
    local k = knobs[at]
    local v = targets.position(k.t)
    -- (a value set by a CC may read as one less or more, rounded: that is no change)
    if v and (k.last == nil or math.abs(v - k.last) > 1 or (v ~= k.last and (v == 0 or v == 127))) then
      k.last = v
      midi.send(Device, string.char(0xB0 + k.ch - 1, k.cc, v))
      sent = sent + 1
      if sent >= MostAtOnce then return end
    end
  end
end)

-- The knobs there are change with a performance (its channels) and with what is learnt
hooks.on("performance.applied", find_knobs)
hooks.on("learn.learnt", function() sched.after(0, find_knobs) end)
sched.every(2000, find_knobs)
find_knobs()
