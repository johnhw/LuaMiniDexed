-- metronome.lua: a click in time with the tempo, the first of each bar higher. It is a beep of the output's own
-- (click.lua): it takes no TG, and no recording of the sound has it.
--
-- Menu: Metronome (at the end of the main menu)
--   Play      Press: start or stop
--   Count In  0: it goes on until it is stopped. Else it begins on the next bar line and stops by itself after
--             so many bars: a looper told to record meanwhile begins right there
--   Clicks    how many to a beat
--   Level     how loud, in dB below the most there is; the master volume does not move it
--
-- The settings are the box's, for every performance (SD:/scripts/metronome.lua). The tempo and the bar are
-- MIDI > Tempo and Time Sig, or a MIDI clock's. The action metronome starts and stops it:
-- controls.buttons = { { pin = 16, click = "metronome", long_press = "loop" } }

local actions = require "actions"
local click = require "click"
local hooks = require "hooks"
local menu = require "menu"
local performance = require "performance"
local tempo = require "tempo"

local Ahead = 30                -- ms that a click is handed over early: exact, whatever the main loop does

local cfg = performance.script_settings("metronome", { box = true,
  { "count_in", "number", 0, min = 0, max = 8, format = function(v) return v == 0 and "Off" or v == 1 and "1 bar" or v .. " bars" end },
  { "clicks", "choice", 1, choices = { 1, 2, 3, 4 } },          -- (from the next start)
  { "level", "number", -18, min = -48, max = 0, format = function(v) return v .. " dB" end },
})

local task                      -- while it clicks
local from, ends                -- the beats that it is for

-- From a beat on: for ever, or as long as Count In says
local function count(beat)
  local bars = cfg.count_in
  from, ends = beat, bars > 0 and beat + bars * tempo.bar() or math.huge
end

local function stop()
  if task then task:cancel() end
  task = nil
end

local function start()
  count(cfg.count_in > 0 and tempo.next() or 0)
  task = tempo.every(1 / cfg.clicks, function(beat, delay)
    if beat > ends - 1e-6 then task = nil return false end
    if beat < from - 1e-6 then return end
    local in_bar, in_beat = beat % tempo.bar(), beat % 1
    local first = in_bar < 1e-6 or tempo.bar() - in_bar < 1e-6
    local whole = in_beat < 1e-6 or 1 - in_beat < 1e-6
    click.play(first and 2000 or 1200, cfg.level - (whole and 0 or 9), 30, delay)
  end):early(Ahead)
end

local function toggle()
  if task then stop() else start() end
  menu.message("Metronome", task and "On" or "Off", ("%.0f bpm"):format(tempo.bpm()))
end

-- (the song begun again: its grid too goes back to beat 0, by tempo.lua)
hooks.on("tempo.start", function() count(0) end)
actions.register("metronome", toggle)
hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.settings("Metronome", cfg, {
    menu.command_item { name = "Play", run = toggle, live = true, format = function() return task and "Press: stop" or "Press: start" end },
  }))
end)

return { unload = stop }
