-- screenui.lua: the HDMI screen's dashboard chosen, the screen blanked when no
-- one is at it, and its system log paged.
--
--   screenui.dashboard(cfg)   applies cfg.screen.dashboard (main.lua's boot;
--                             again when the setting changes)
--   screenui.configure(cfg)   applies cfg.screen.blank_after_ms (main.lua's
--                             boot; again when the setting changes)
--   screenui.input()          someone is at it: the idle time starts again,
--                             and a blank screen is shown again (at the
--                             next main-loop pass)
--   screenui.page_log(n)      the system log paged n pages forward, to the
--                             newer lines (< 0: back; whole pages,
--                             rounded down; nil: following the newest
--                             lines again): the rows it is back, or nil and
--                             why (no system log on the screen)
--   screenui.blank_after_ms   the setting, as applied (0: never)
--   screenui.CheckMs          ms between looks at the time and at MIDI
--                             (taken at the first configure)
--   screenui.GraceMs          ms after an action blanks the screen in which
--                             input does not show it again
--   screenui.LogPane          the system log's pane, by name ("": the
--                             first log pane showing every source's lines:
--                             the plain screen's, hdmilayout.lua's panel
--                             "log")
--   screenui.HoldMs           ms after the last page before the log follows
--                             the newest lines again (0: only log_follow)
--   screenui.PagedText, PagedColour   the mark over a paged log (its
--                             rows back for %d, as at the last page), on
--                             the row above it
--
-- The dashboard (screen.dashboard): a script that lays the screen out,
-- loaded by scripts.choose. None without a screen, in safe mode, or while
-- a script of the card has laid out the screen itself (its layout is kept;
-- a notice in the log says so). One that cannot be loaded is a problem
-- (the menu's Problems), and the screen stays as screen.panes has it.
--
-- Blanking (screen.blank: black, nothing drawn; for burn-in on a stage TV
-- or an OLED panel): after screen.blank_after_ms with no input, or at
-- once by an action. Input shows it again, and does what it always does
-- (a note played sounds, a key or button does its action): the controls
-- and the PC keyboard (the hook ui.input), MIDI from any device but its
-- clock and active sensing (midi.counts, looked at every CheckMs: nothing
-- on the notes' path), and menu events from anywhere (the hook ui.event).
-- Input within GraceMs of an action blanking it does not show it again:
-- that is the release of the key, or the MIDI button's, that blanked it.
--
-- Paging: the system log's pane is paged a page (its rows less one) at a
-- time, and follows the newest lines again HoldMs after the last page,
-- or at log_follow. While paged, PagedText shows on the row above the pane
-- (a frame's top line), at its right; what was there comes back after.
-- While the screen's Lua console has the keys (F12), Page Up and Down page
-- its own output instead.
--
-- Without a screen (its size is fixed at boot) none of the hooks or the
-- actions below is made.
--
-- Actions (actions.lua), MiniDexed's own:
--   screen_off, screen_on, screen   black, shown, or the one it is not
--   log_page_up, log_page_down (1)  the system log back or forward this
--                             many pages (an encoder: a page a detent);
--                             nothing to do (false) with no system log
--                             shown
--   log_follow                the system log follows the newest lines
-- pckeyboard.lua binds Shift+Page Up, Shift+Page Down and Shift+End to the
-- log's.

local screen = require "screen"
local sched = require "sched"
local config = require "config"
local hooks = require "hooks"
local actions = require "actions"
local midi = require "midi"
local scripts = require "scripts"
local fault = require "fault"
local native = require "native"
local log = require("util").logger("screen")

local M = {}

M.CheckMs = 100
M.GraceMs = 1000
M.LogPane = ""
M.HoldMs = 30000
M.PagedText = " paged back %d rows "
M.PagedColour = "bright_yellow"

M.blank_after_ms = 0

local task                      -- the looks at the time and at MIDI
local last_input = 0            -- us (sched.now)
local grace_until = 0           -- us: input before then does not show it
local waking = false            -- a pass to show it again is due
local midi_seen = 0             -- midi.counts' messages, last looked at

---------------------------------------------------------------------------
-- Blanking

local function show()
  last_input = sched.now()
  screen.blank(false)
end

local function blank_by_action()
  grace_until = sched.now() + M.GraceMs * 1000
  screen.blank(true)
end

-- (A pass later: an input's own action runs first, so the action screen
-- shows a blank screen rather than blanking the one its input showed.)
local function wake()
  waking = false
  if screen.blanked() and sched.now() >= grace_until then show() end
end

function M.input()
  local now = sched.now()
  last_input = now
  if screen.blanked() and not waking and now >= grace_until then
    waking = true
    sched.after(0, wake).keep = true
  end
end

local function check()
  local n = midi.device_count("")
  if n ~= midi_seen then
    midi_seen = n
    M.input()
  end
  local after = M.blank_after_ms
  if after > 0 and not screen.blanked() and sched.now() - last_input >= after * 1000 then
    screen.blank(true)
  end
end

function M.configure(cfg)
  M.blank_after_ms = cfg.screen.blank_after_ms
  last_input = sched.now()
  if task or screen.size() == 0 then return end
  midi_seen = midi.device_count("")
  task = sched.every(M.CheckMs, check)
  task.keep = true              -- (through a System Reset)
end

---------------------------------------------------------------------------
-- Paging the system log

local paged                     -- the mark: { pane, back, x, y, under (a picture) }
local follow                    -- the task that follows the newest lines again

local function log_pane()
  if M.LogPane ~= "" then
    local pane = screen.pane(M.LogPane)
    return pane and pane.kind == "log" and pane or nil
  end
  for _, pane in ipairs(screen.panes) do
    if pane.kind == "log" and pane.level > 0 and pane.source == "" then return pane end
  end
end

-- The mark taken away: what it covered back (unless its layout has gone)
local function unmark()
  local m = paged
  paged = nil
  if m and not m.pane.gone then screen.blit(nil, m.x, m.y, m.under) end
end

-- The mark over pane, paged back rows (none at 0, or with no row above)
local function mark(pane, back)
  unmark()
  if back == 0 or pane.y == 0 then return end
  local text = screen.cells(M.PagedText:format(back)):sub(1, pane.w)
  local x, y = pane.x + pane.w - #text, pane.y - 1
  local chars, attrs = screen.background:read(x, y, #text)
  local bytes = {}
  for i, a in ipairs(attrs) do bytes[i] = string.char(a % 256, math.floor(a / 256)) end
  paged = { pane = pane, back = back, x = x, y = y,
            under = { colours = 256, rows = { { chars, table.concat(bytes) } } } }
  screen.text(x, y, screen.raw(text), M.PagedColour, math.floor((attrs[1] or 0) / 256))
end

-- The mark drawn again (panels.lua, once its frames are drawn over it)
function M.remark()
  if paged and not paged.pane.gone then
    local pane, back = paged.pane, paged.back
    paged = nil                 -- (what it covered is drawn again)
    mark(pane, back)
  end
end

function M.page_log(n)
  local pane = log_pane()
  if not pane then return nil, "screen: no system log shown (screenui.LogPane)" end
  if n ~= nil and not (type(n) == "number" and math.abs(n) < math.huge) then   -- (nor NaN)
    return nil, ("screen: %s is not a number of pages"):format(tostring(n))
  end
  local back = pane:page(n and math.floor(n))
  mark(pane, back)
  if follow then follow:cancel() end
  follow = nil
  if back > 0 and M.HoldMs > 0 then
    follow = sched.after(M.HoldMs, M.page_log)
    follow.keep = true
  end
  return back
end

-- The background drawn again: the mark again; a new layout: the mark on
-- its pane of the same name if C++ kept that paged (a log pane in the
-- same place keeps its paging, SC4), else none (its panes follow the log)
hooks.on("screen.layout", function()
  if not paged then return end
  local pane, back = paged.pane, paged.back
  paged = nil                   -- (what it covered is drawn again)
  if pane.gone then
    local now = pane.name and screen.pane(pane.name)
    if now and not now.gone and now:back() > 0 then
      mark(now, now:back())     -- (the follow, if any, goes on)
      return
    end
    if follow then follow:cancel() end
    follow = nil
  else
    mark(pane, back)
  end
end, { name = "screenui", owner = false, order = 100 })   -- (after the frames' handlers)

---------------------------------------------------------------------------
-- The dashboard

local Slot = "screen.dashboard"

function M.dashboard(cfg)
  local name = screen.size() > 0 and cfg.screen.dashboard or ""
  local owner, mine = screen.layout_owner(), scripts.held[Slot]
  local why = name ~= "" and (native.safe and "safe mode"
    or owner and owner ~= name and not (mine and mine[owner])
       and tostring(owner) .. " lays out the screen")
  if why then
    log("dashboard %s: not loaded (%s)", name, why)
    name = ""
  end
  local ok, err = scripts.choose(Slot, name)
  if not ok then fault.warn(Slot, err) end
end

---------------------------------------------------------------------------
-- Input, and the actions

if screen.size() == 0 then return M end

-- (before every other: a handler that uses the input up, the welcome
-- message's at -1000, still leaves the screen shown)
local Order = -2000
hooks.on("ui.input", M.input, { name = "screenui", owner = false, order = Order })
hooks.on("ui.event", M.input, { name = "screenui", owner = false, order = Order })

-- false if there is no system log to page (a key bound to it does what it
-- would unbound)
local function paging(sign)
  return function(amount, steps)
    return M.page_log(sign * math.floor((amount or 1) * (steps or 1))) ~= nil
  end
end

actions.register("screen_off", blank_by_action, false)
actions.register("screen_on", show, false)
actions.register("screen", function()
  if screen.blanked() then show() else blank_by_action() end
end, false)
actions.register("log_page_up", paging(-1), false)
actions.register("log_page_down", paging(1), false)
actions.register("log_follow", function() return M.page_log(nil) ~= nil end, false)
config.on_change("screen.blank_after_ms", M.configure)
config.on_change(Slot, M.dashboard)

return M
