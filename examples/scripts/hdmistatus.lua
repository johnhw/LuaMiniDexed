-- hdmistatus.lua: the HDMI screen in three framed panes: the log on the
-- left, Lua's own lines at the top right, and a status pane below them (the
-- performance, the volume, and each TG's voice, channel and notes sounding),
-- written five times a second. Writing what is already there draws nothing,
-- so it is written in full each time.
--
-- The panes fill the screen within its margins (screen.area()), laid out
-- again when they change (screen.margin_x, screen.margin_y). Unloaded,
-- the screen goes back to the setting's layout (screen.panes). The same
-- layout can be the setting itself, in minidexed.lua:
--
--   screen.panes = {
--     { name = "log", x = 4, y = 2, w = 112, h = 56, border = "double", title = "Log" },
--     ...
--   }
-- with a script that only fills the status pane (screen.pane("status")).

local screen = require "screen"
local sched = require "sched"
local synth = require "synth"
local performance = require "performance"
local config = require "config"
local channels = require "channels"

local Right, Top = 73, 24       -- the right-hand panes' width, the Lua pane's height
local Label = "%-11s"           -- the status pane's labels, lined up (and a space: field's)

local status                    -- the status pane (nil: the layout did not fit)

-- The panes within the margins: true, or nil and why
local function lay_out()
  local x, y, w, h = screen.area()
  local rx = x + w - Right      -- (the frames share their lines)
  local ok, err = screen.layout {
    { name = "log", x = x, y = y, w = w - Right + 1, h = h, border = "double", title = "Log",
      level = "notice" },
    { name = "lua", x = rx, y = y, w = Right, h = Top, border = "double", title = "Lua",
      source = "lua", align = "right" },
    { name = "status", kind = "text", x = rx, y = y + Top - 1, w = Right, h = h - Top + 1,
      border = "single", title = "Status", fg = "bright_white", bg = "blue",
      title_fg = "bright_yellow" },
  }
  status = ok and screen.pane("status")
  if not ok then print("hdmistatus: " .. tostring(err)) end
  return ok, err
end

-- The notes a TG plays at most: its own polyphony, else engine.polyphony
local function polyphony(tg)
  local p = synth.get(tg, "polyphony")
  if not p or p == 0 then p = config.get("engine.polyphony") end
  return math.max(p or 1, 1)
end

local function draw()
  if not status then return end
  local volume = synth.master_volume()
  status:field(0, Label:format("Performance"), performance.name(performance.current()))
  status:field(1, Label:format("Volume"), volume)
  status:put(0, 2, Label:format("Master"), screen.LabelColour)
  local at = #Label:format("") + 1                -- (after the label and a space, as field's)
  status:bar(at, 2, math.max(0, math.min(40, status.w - at)), volume / 127, "bright_green")
  status:put(0, 4, "TG  Voice       Ch    Notes", "bright_cyan")
  for tg = 1, math.min(synth.tg_count(), status.h - 5) do         -- (as many as fit)
    local sounding = synth.voice_count(tg)
    local col = status:put(0, 4 + tg, ("%-3d %-10s  %-4s  "):format(tg, synth.voice_name(tg),
                                                                channels.name(synth.channel(tg))))
    col = status:bar(col, 4 + tg, 16, sounding / polyphony(tg), "bright_yellow")
    status:put(col, 4 + tg, (" %2d"):format(sounding))
  end
end

if not lay_out() then return end
config.on_change({ "screen.margin_x", "screen.margin_y" }, function()
  if lay_out() then draw() end
end)
draw()
sched.every(200, draw)
print("hdmistatus: the status pane is drawn five times a second")
