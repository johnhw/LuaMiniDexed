-- hdmistatus.lua: the HDMI screen in three framed panes: the log on the
-- left, Lua's own lines at the top right, and a status pane below them (the
-- performance, the volume, and each TG's voice, channel and notes sounding),
-- written five times a second. Writing what is already there draws nothing,
-- so it is written in full each time.
--
-- Unloaded, the screen goes back to the setting's layout (screen.panes).
-- The same layout can be the setting itself, in minidexed.lua:
--
--   screen.panes = {
--     { name = "log", x = 0, y = 0, w = 120, h = 60, border = "double", title = "Log" },
--     ...
--   }
-- with a script that only fills the status pane (screen.pane("status")).

local screen = require "screen"
local sched = require "sched"
local synth = require "synth"
local performance = require "performance"
local config = require "config"
local native = require "native"

assert(screen.layout {
  { name = "log", x = 0, y = 0, w = 120, h = 60, border = "double", title = "Log",
    level = "notice" },
  { name = "lua", x = 119, y = 0, w = 73, h = 24, border = "double", title = "Lua",
    source = "lua", align = "right" },
  { name = "status", kind = "text", x = 119, y = 23, w = 73, h = 37, border = "single",
    title = "Status", fg = "bright_white", bg = "blue", title_fg = "bright_yellow" },
})

local status = screen.pane("status")
local Rows = 30                 -- TG rows at most

local function draw()
  local volume = synth.master_volume()
  status:field(0, "Performance", performance.name(performance.current()))
  status:field(1, "Volume     ", ("%d"):format(volume))
  status:put(0, 2, ("Master      "))
  status:bar(12, 2, 40, volume / 127, "bright_green")
  status:put(0, 4, "TG  Voice       Ch    Notes", "bright_cyan")
  for tg = 1, math.min(synth.tg_count(), Rows) do
    local channel = synth.get(tg, "channel")
    local sounding = synth.voice_count(tg)
    local poly = math.max(native.md_tg_voices(tg), 1)
    local col = status:put(0, 4 + tg, ("%-3d %-10s  %-4s  "):format(tg, synth.voice_name(tg),
                                                                tostring(channel or "-")))
    col = status:bar(col, 4 + tg, 16, sounding / poly, "bright_yellow")
    status:put(col, 4 + tg, (" %2d"):format(sounding))
  end
end

draw()
sched.every(200, draw)
print("hdmistatus: the status pane is drawn five times a second")

return {
  unload = function()
    if not screen.layout(config.get("screen.panes")) then screen.layout() end
  end,
}
