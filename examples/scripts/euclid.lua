-- euclid.lua: Euclidean rhythms. Each of four lines spreads so many hits as evenly as they go over so many steps: 3 over 8 is
-- a tresillo, 5 over 8 a cinquillo. Lines of unequal lengths go round against each other.
--
-- Menu: Euclid (at the end of the main menu)
--   Play      Press: start or stop
--   Step      a step's length, in beats
--   Line 1 to 4:
--     Hits, Steps   how many over how many; Hits 0: the line is silent
--     Rotate        begun so many steps later
--     Note, Channel, Velocity   what a hit plays. A drum synth, or a TG for each line
--
-- All may be turned as it plays, by a knob too (script.euclid.hits1), or moved by a route. The settings are saved with the
-- performance. A line's place goes by the beat alone: a sequencer that starts at the top has them all at their first step.
-- The swing is tempo.swing. The action euclid starts and stops it: controls.buttons = { { pin = 16, click = "euclid" } }

local actions = require "actions"
local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"
local performance = require "performance"
local tempo = require "tempo"

local Lines = 4
local Ahead = 30                -- ms that a note is handed over early: exact, whatever the main loop does
local Beats = { ["1/8"] = 0.125, ["1/4"] = 0.25, ["1/3"] = 1 / 3, ["1/2"] = 0.5, ["1"] = 1 }

local rows = { { "step", "choice", "1/4", choices = { "1/8", "1/4", "1/3", "1/2", "1" } } }
for n = 1, Lines do
  local first = n == 1
  for _, row in ipairs {
    { "hits", "number", first and 3 or 0, min = 0, max = 32 },
    { "steps", "number", first and 8 or 16, min = 1, max = 32 },
    { "rotate", "number", 0, min = 0, max = 31 },
    { "note", "number", ({ 48, 55, 60, 67 })[n], min = 0, max = 127, format = require("util").note_name },
    { "channel", "number", 1, min = 1, max = 16 },
    { "velocity", "number", 100, min = 1, max = 127 },
  } do
    row.label = row[1]:gsub("^%l", string.upper)
    row[1] = row[1] .. n
    rows[#rows + 1] = row
  end
end

local task, step_beats          -- while it plays; the step that it was begun with
local start
local cfg = performance.script_settings("euclid", rows,
  function() if task then start() end end, function(_, key) if key == "step" and task then start() end end)

-- Whether step k (from 0) of a line has a hit: k * hits goes round steps just there
local function hit(hits, steps, k) return k * hits % steps < hits end

local function play(beat, delay)
  local k = math.floor(beat / step_beats + 0.5)
  for n = 1, Lines do
    local steps = cfg["steps" .. n]
    if hit(math.min(cfg["hits" .. n], steps), steps, (k - cfg["rotate" .. n]) % steps) then
      local channel, note = cfg["channel" .. n], cfg["note" .. n]
      midi.note_on(channel, note, cfg["velocity" .. n], delay)
      midi.note_off(channel, note, delay + tempo.ms(step_beats / 2))
    end
  end
end

local function stop()
  if task then task:cancel() end
  task = nil
end
function start()
  stop()
  step_beats = Beats[cfg.step]
  task = tempo.every(step_beats, play):early(Ahead)
end
local function toggle()
  if task then stop() else start() end
  menu.message("Euclid", task and "Playing" or "Stopped", "")
end

actions.register("euclid", toggle)
hooks.on("midi.panic", function(ch) if ch == nil then stop() end end)
hooks.on("menu.build", function(menus)
  local items = {
    menu.command_item { name = "Play", run = toggle, live = true, format = function() return task and "Press: stop" or "Press: start" end },
    menu.setting_item(cfg, "step"),
  }
  for n = 1, Lines do
    local line = {}
    for _, key in ipairs { "hits", "steps", "rotate", "note", "channel", "velocity" } do line[#line + 1] = menu.setting_item(cfg, key .. n) end
    items[#items + 1] = menu.submenu_item("Line " .. n, line)
  end
  menu.add(menus.main, menu.submenu_item("Euclid", items))
end)

return { unload = stop }
