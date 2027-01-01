-- soundcue.lua: you hear which performance has loaded, without a look at the display: its number in beeps, or just one
-- beep that it is there. A low beep for each ten and a high one for each unit: 23 is two low and three high. (A hundred
-- is one lower still.)
--
-- Menu: Sound Cue (at the end of the main menu)
--   Cue       Number, or Beep
--   Level     how loud, in dB below the most there is; the master volume does not move it
--   Try       Press: as the one that plays would sound
--
-- It goes to the output, where the audience hears it too; a recording of the sound has none of it. The settings are the
-- box's, for every performance (SD:/scripts/soundcue.lua). Choose Always in Performance > Scripts.

local click = require "click"
local hooks = require "hooks"
local menu = require "menu"
local performance = require "performance"
local sched = require "sched"

local cfg = performance.script_settings("soundcue", { box = true,
  { "cue", "choice", "Number", choices = { "Number", "Beep" } },
  { "level", "number", -24, min = -48, max = 0, format = function(v) return v .. " dB" end },
})

local Every, Pause = 170, 130   -- ms from one beep to the next, and more where the pitch changes
local waiting = {}              -- the beeps still to come

local function cue()
  for _, task in ipairs(waiting) do task:cancel() end
  waiting = {}
  if cfg.cue == "Beep" then click.play(1000, cfg.level, 120) return end
  local number, at = performance.current(), 0
  for _, part in ipairs { { math.floor(number / 100), 350 }, { math.floor(number / 10) % 10, 600 }, { number % 10, 1200 } } do
    for _ = 1, part[1] do
      waiting[#waiting + 1] = sched.after(at, click.play, part[2], cfg.level, 110)
      at = at + Every
    end
    if part[1] > 0 then at = at + Pause end
  end
end

hooks.on("performance.applied", cue)
hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.settings("Sound Cue", cfg, { "cue", "level", menu.command_item { name = "Try", run = cue, format = function() return "Press: play" end } }))
end)
