-- phasing.lua: one phrase played twice, by two TGs, that move apart and come together again, as Steve Reich has two players do.
--
-- Menu: Phasing (at the end of the main menu)
--   Play        Press: start, both together, or stop; the line shows how many steps the second is ahead
--   Enter       Press: then play the phrase, one key after another, each a step; the sustain pedal is a rest.
--               Press again at its end. 32 steps at the most. (Until then it is a phrase of this script's own)
--   Mode        Steps: after some turns the second leaves a step out, and so is one ahead. Drift: it is a little faster
--   Turns       Steps: how many times round before the next
--   Drift       Drift: how much faster, %. At 1 % a phrase of 12 steps is a step ahead after 8 turns
--   Step        a step's length, in beats
--   Gate        how much of it a note sounds, %
--   Channel 1, 2    the two players'. Two TGs with a channel each, one panned left and one right
--
-- The settings and the phrase are saved with the performance. The action phasing starts and stops it:
-- controls.buttons = { { pin = 16, click = "phasing" } }

local actions = require "actions"
local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"
local performance = require "performance"
local tempo = require "tempo"

local Most = 32                 -- steps
local Ahead = 30                -- ms that a note is handed over early: exact, whatever the main loop does
local Beats = { ["1/8"] = 0.125, ["1/4"] = 0.25, ["1/3"] = 1 / 3, ["1/2"] = 0.5, ["1"] = 1 }
local Own = { { 57, 100 }, { 64, 80 }, { 69, 90 }, { 71, 100 }, { 64, 80 }, { 74, 100 }, { 69, 80 }, { 64, 70 }, { 72, 100 }, { 71, 90 } }

local stop
local cfg = performance.script_settings("phasing", {
  { "mode", "choice", "Steps", choices = { "Steps", "Drift" } },
  { "turns", "number", 4, min = 1, max = 32 },
  { "drift", "real", 1, min = 0.1, max = 10, step = 0.1, format = function(v) return ("%.1f%%"):format(v) end },
  { "step", "choice", "1/4", choices = { "1/8", "1/4", "1/3", "1/2", "1" } },
  { "gate", "number", 60, min = 10, max = 95, format = function(v) return v .. "%" end },
  { "channel1", "number", 1, min = 1, max = 16, label = "Channel 1" },
  { "channel2", "number", 2, min = 1, max = 16, label = "Channel 2" },
  { "phrase", "data" },         -- { { note, velocity } or {} (a rest), ... } (nil: Own)
}, function() stop() end)

-- The players: n, i (the steps played), skipped (the steps it has left out), next (the beat of its next), task
local players, entering = nil, nil      -- (entering: the phrase that is being played in)

local function phrase() return cfg.phrase and #cfg.phrase > 0 and cfg.phrase or Own end

local function length(p)
  return Beats[cfg.step] / (p.n == 2 and cfg.mode == "Drift" and 1 + cfg.drift / 100 or 1)
end

local function play(_, delay, p)
  local steps = phrase()
  if p.n == 2 and cfg.mode == "Steps" and p.i > 0 and p.i % (#steps * cfg.turns) == 0 then p.skipped = p.skipped + 1 end
  local e = steps[(p.i + p.skipped) % #steps + 1]
  if e[1] then
    midi.note_on(cfg["channel" .. p.n], e[1], e[2], delay)
    midi.note_off(cfg["channel" .. p.n], e[1], delay + tempo.ms(length(p) * cfg.gate / 100))
  end
  p.i, p.next = p.i + 1, p.next + length(p)
  local late = tempo.beat() - p.next    -- (the beat jumped on: what was passed is not made up)
  if late > 0 then
    local missed = math.ceil(late / length(p))
    p.i, p.next = p.i + missed, p.next + missed * length(p)
  end
  p.task = tempo.at(p.next, play, p):early(Ahead)
end

function stop()
  for _, p in ipairs(players or {}) do p.task:cancel() end
  players = nil
end

local function start(from)
  stop()
  players = {}
  for n = 1, 2 do
    local p = { n = n, i = 0, skipped = 0, next = from }
    p.task = tempo.at(from, play, p):early(Ahead)
    players[n] = p
  end
end

-- How many steps the second is ahead, in the phrase
local function apart()
  local a, b = players[1], players[2]
  return math.floor((b.skipped + b.i - a.i + (a.next - b.next) / Beats[cfg.step]) % #phrase() + 0.01)
end

local function toggle()
  if players then stop() else entering = nil start(tempo.next(Beats[cfg.step])) end
  menu.message("Phasing", players and "Playing" or "Stopped", #phrase() .. " steps")
end

local function enter()
  if entering then
    if #entering > 0 then cfg.phrase = entering end
    menu.message("Phasing", #entering > 0 and "Phrase" or "As was", #phrase() .. " steps")
    entering = nil
  else
    stop()
    entering = {}
  end
end

local function add(e)
  if entering and #entering < Most then entering[#entering + 1] = e end
end
hooks.on("midi.note_on", function(_, note, velocity) add { note, velocity } end)
hooks.on("midi.cc", function(_, cc, value)
  if entering and cc == 64 then
    if value >= 64 then add {} end
    return true
  end
end)

-- (a song begun again, or gone on with somewhere else: together again from there)
hooks.on("tempo.start", function() if players then start(0) end end)
hooks.on("tempo.continue", function() if players then start(tempo.next(Beats[cfg.step])) end end)
hooks.on("midi.panic", function(ch) if ch == nil then stop() end end)
actions.register("phasing", toggle)

hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.settings("Phasing", cfg, {
    menu.command_item { name = "Play", run = toggle, live = true, title = function() return players and "+" .. apart() or "Phasing" end,
      format = function() return players and "Press: stop" or "Press: start" end },
    menu.command_item { name = "Enter", run = enter, live = true,
      format = function() return entering and #entering .. ": end" or #phrase() .. " steps" end },
  }))
end)

return { unload = stop }
