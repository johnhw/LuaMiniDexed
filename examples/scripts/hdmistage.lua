-- hdmistage.lua: a large, glanceable HDMI dashboard for a live set.
-- Set screen.dashboard = "hdmistage" in minidexed.lua, or try `set screen.dashboard "hdmistage"`
-- in the console. The fonts of the name and the tempo are chosen in the main menu's Stage Fonts: a built-in one, or
-- one of SD:/fonts (docs/hdmi_stage.md). Copy this file to use your own labels and cue sources.
-- Its layout is restored by panels when the script is unloaded.

local fault = require "fault"
local hooks = require "hooks"
local menu = require "menu"
local P = require "panels"
local performance = require "performance"
local screenfont = require "screenfont"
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

local cfg, show

-- Large text in the font chosen; in the usual one, if that cannot be read (its file gone, or damaged)
local function large(text, key, usual, fg)
  local font, why = screenfont.load(cfg[key])
  if not font then
    fault.warn("hdmistage", tostring(why))
    font = assert(screenfont.load(usual))
  end
  local compact = assert(screenfont.load("compact"))
  return assert(P.big_text(text, { font = font, smaller = compact.height <= font.height and { compact } or nil, fg = fg, align = "centre" }))
end

local fonts = screenfont.list()
cfg = performance.script_settings("hdmistage", { box = true,
  { "name_font", "choice", "block", choices = fonts, label = "Name" },
  { "tempo_font", "choice", "tall", choices = fonts, label = "Tempo" },
}, nil, function() show() end)

hooks.on("menu.build", function(menus) menu.add(menus.main, menu.settings("Stage Fonts", cfg)) end)

function show() assert(P.show {
  rows = {
    { name = "set", title = "Performance", weight = 4, widgets = {
      P.gap(4),
      large(performance.name, "name_font", "block", "bright_white"),
      P.gap(3),
      P.row(
        -- (of a clock that drives, and nothing with none: a stage does not want to read STOPPED, with nothing there to run)
        assert(P.indicator("STOPPED", function() return tempo.source() == "midi" and not tempo.running() end, {
          font = "compact", off_text = "", fg = "bright_white", bg = 237,
        })),
        P.label("", { width = 2 }),
        assert(P.indicator("MIDI CLOCK", midi_clock, {
          font = "compact",
          off_text = "", fg = "black", bg = "bright_cyan",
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
      large(bpm, "tempo_font", "tall", "bright_cyan"),
      P.gap(),
      P.label("BPM", { align = "centre" }),
    } },
  },
}) end

show()
