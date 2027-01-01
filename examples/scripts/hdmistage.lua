-- hdmistage.lua: a large, glanceable HDMI dashboard for a live set.
-- Set screen.dashboard = "hdmistage" in minidexed.lua, or try `set screen.dashboard "hdmistage"`
-- in the console. Copy this file to use your own labels, fonts and cue sources.
-- Its layout is restored by panels when the script is unloaded.

local P = require "panels"
local performance = require "performance"
local synth = require "synth"
local tempo = require "tempo"

local function bpm()
  return math.floor(tempo.bpm() + 0.5)
end

local function midi_clock()
  return tempo.source() == "midi"
end

local function midi_clock_lost()
  return midi_clock() and not tempo.moving() and tempo.running()
end

assert(P.show {
  rows = {
    { name = "set", title = "Performance", weight = 4, widgets = {
      P.gap(4),
      assert(P.big_text(performance.name, { font = "block", smaller = { "compact" }, fg = "bright_white", align = "centre" })),
      P.gap(3),
      P.row(
        assert(P.indicator("RUNNING", tempo.running, {
          font = "compact",
          off_text = "STOPPED", off_fg = "bright_white", off_bg = 237,
          fg = "black", bg = "bright_green",
        })),
        P.label("", { width = 2 }),
        assert(P.indicator("MIDI CLOCK", midi_clock, {
          font = "compact",
          off_text = "INTERNAL", off_fg = "bright_white", off_bg = 237,
          fg = "black", bg = "bright_cyan",
          highlight = { when = midi_clock_lost, fg = "black", bg = "bright_yellow", period = 900 },
        })),
        P.label("", { width = 2 }),
        assert(P.indicator("MUTED", synth.muted, {
          font = "compact",
          off_text = "SOUND", off_fg = "bright_white", off_bg = 237,
          fg = "bright_white", bg = "red",
        }))
      ),
    } },
    { name = "beat", title = "Tempo", weight = 3, widgets = {
      P.gap(3),
      assert(P.big_text(bpm, { font = "tall", fg = "bright_cyan", align = "centre" })),
      P.gap(),
      P.label("BPM", { align = "centre" }),
    } },
  },
})
