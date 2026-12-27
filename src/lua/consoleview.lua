-- consoleview.lua: a Lua console over the whole HDMI screen, instead of the
-- dashboard: one panel (panels.overlay) within the screen's margins. It is a
-- console of its own (screenconsole.lua): what is typed and shown here is not
-- in the dashboard's, nor the other way round, and of the log only what its
-- lines print is shown. It keeps its text while the dashboard is shown.
--
--   consoleview.open()      shown: true, or nil and why (no screen)
--   consoleview.close()     the dashboard again, the keys as they were
--   consoleview.Title       the frame's title: it says how to go back
--   consoleview.banner()    the lines it starts with: a list of { text,
--                           colour }
--
-- The action "console_view" (F11: pckeyboard.Bindings) goes from one to the
-- other. A script that lays the screen out meanwhile takes it away.

local actions = require "actions"
local help = require "help"
local panels = require "panels"
local screen = require "screen"
local screenconsole = require "screenconsole"
local synth = require "synth"
local util = require "util"

local M = {}

M.Title = "Lua console: F11 for the dashboard"

function M.banner()
  local ok, build = pcall(require, "buildinfo")         -- (made at build time)
  return {
    { ("**** LuaMiniDexed %s ****"):format(ok and build.tag:gsub("^lua%-", "V") or ""), "bright_white" },
    { ("%d tone generators   %d MB free   %s"):format(synth.tg_count(), util.heap_kb() / 1024, jit.version) },
    { "" },
    { "Tab completes a name, or shows what a function takes. Try:" },
    { "  send_midi{note_on=64, length=500}" },
    { '  send_osc("/tg1/cutoff", 70)' },
    { '  synth.set(1, "voice", 5)' },
    { "" },
    { "Ready." },
  }
end

local view = panels.overlay()   -- (its keys: screenconsole.lua's own)
local begun = false             -- the banner is there
local focused_before = false    -- the dashboard's console had the keys

function M.open()
  if screenconsole.viewing() then return true end
  if screen.size() == 0 then return nil, "consoleview: no screen" end
  help.close()
  if screenconsole.viewing() then return true end       -- (it was under the help)
  local focused = screenconsole.focused()
  if not begun then
    begun = true
    for _, l in ipairs(M.banner()) do screenconsole.say(l[1], l[2]) end
  end
  local ok, err = view:open { rows = { { name = "console_view", title = M.Title, align = "left",
    role = "console", widgets = { panels.console { view = true } } } } }
  if not ok then return nil, err end
  focused_before = focused
  return true
end

function M.close()
  if not screenconsole.viewing() then return end
  view:close()
  screenconsole.focus(focused_before)
end

actions.register("console_view", function()
  if screenconsole.viewing() then M.close() return true end
  local ok, err = M.open()
  if not ok then return false, err end
  return true
end, false)

return M
