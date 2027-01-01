-- chance.lua: music by chance, that can be had again. It plays notes of a scale at random, on one channel, in
-- time with the tempo; each piece has a number, and the same number plays the same notes in the same order.
--
-- Menu: Chance (at the end of the main menu)
--   Play      Press: start (from the piece's first note), or stop; the line shows the piece's number
--   Keep      Press: the piece that plays, or was the last to, goes into Piece: it plays again from now on, and
--             is saved with the performance
--   Piece     0, New: another each time it starts; else its number, 1 to 999999 (the one played is said as it starts)
--   Density   how many of the steps have a note, %
--   Step      a step's length, in beats
--   Low, High the lowest and the highest note
--   Channel   the MIDI channel that it plays on: what the TGs there play
--
-- The settings are saved with the performance. The action chance starts and stops it:
-- controls.buttons = { { pin = 16, click = "chance" } }
--
-- Its numbers are its own (rng.lua): nothing else that draws moves them. The notes are every key of its range:
-- give the TG a tuning (its menu's Scale) for others.

local actions = require "actions"
local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"
local performance = require "performance"
local rng = require "rng"
local sched = require "sched"
local tempo = require "tempo"

local cfg = performance.script_settings("chance", {
  { "piece", "number", 0, min = 0, max = rng.MostSeed, format = function(v) return v == 0 and "New" or tostring(v) end },
  { "density", "number", 50, min = 1, max = 100 },
  { "step", "choice", "1/2", choices = { "1/4", "1/2", "1", "2", "4" } },
  { "low", "number", 48, min = 0, max = 127, format = require("util").note_name },
  { "high", "number", 72, min = 0, max = 127, format = require("util").note_name },
  { "channel", "number", 1, min = 1, max = 16 },
})
local Beats = { ["1/4"] = 0.25, ["1/2"] = 0.5, ["1"] = 1, ["2"] = 2, ["4"] = 4 }

local run = 0                   -- counts the stops
local task, piece, r            -- while it plays: its task, the piece's number and its numbers

local function stop()
  if task then task:cancel() end
  task, run = nil, run + 1
  midi.release_own()
end

local standing = false          -- a sequencer's Stop: till it goes on, or Play is pressed (its clock may go, and the beat go on)
hooks.on("tempo.stop", function() standing = true end)
hooks.on("tempo.start", function() standing = false end)
hooks.on("tempo.continue", function() standing = false end)

local function step()
  if standing then return end
  -- (as many draws each time, whatever is played: Density leaves notes out, and changes no other)
  local here, place, loud, long = r(100), r(), r(50, 110), r(1, 4)
  if here > cfg.density then return end
  local low, high = math.min(cfg.low, cfg.high), math.max(cfg.low, cfg.high)
  local note = low + math.floor(place * (high - low + 1))
  local channel, mine = cfg.channel, run
  midi.note_on(channel, note, loud)
  -- (in ms: the beat stands still once a DAW stops)
  sched.after(tempo.ms(long * Beats[cfg.step] * 0.9), function()
    if run == mine then midi.note_off(channel, note) end       -- (stopped since: the key may be a player's)
  end)
end

local function toggle()
  if task then
    stop()
    menu.message("Chance", "Stopped", "Piece " .. piece)
    return
  end
  piece, standing = cfg.piece ~= 0 and cfg.piece or rng.fresh(), false
  r = rng.new(piece)
  task = tempo.every(Beats[cfg.step], step)
  menu.message("Chance", "Playing", "Piece " .. piece)
end

local function keep()
  if not piece then menu.message("Chance", "Not kept", "None played") return end
  cfg.piece = piece
  menu.message("Chance", "Kept", "Piece " .. piece)
end

actions.register("chance", toggle)
hooks.on("midi.panic", function(ch) if ch == nil or ch == cfg.channel then stop() end end)

hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.settings("Chance", cfg, {
    menu.command_item { name = "Play", run = toggle, live = true, title = function() return task and tostring(piece) or "Chance" end,
      format = function() return task and "Press: stop" or "Press: play" end },
    menu.command_item { name = "Keep", run = keep, live = true,
      format = function()
        if not piece then return "None played" end
        return (cfg.piece == piece and "Kept: " or "Keep ") .. piece
      end },
  }))
end)

return { unload = stop }
