-- screentest.lua: what the HDMI screen's tests share (not a test itself).
--
--   screentest.available(log)    true if there is a screen; if not, says so
--   screentest.settled(check, what)   frames until the pixels match the
--                                cells, at most 15 of 200 ms (a slow host
--                                needs many); then check(ok, "WHAT: the
--                                pixels match the cells (N, N wrong)")
--                                (what nil: no "WHAT: ")
--   screentest.held(fn, margins)  fn() with the log held off the panes and
--                                the cells cleared, the panels in their own
--                                colours (no theme: panels.Theme's) (margins
--                                0: the screen's margins 0 too); after it, even if it
--                                throws, the panels stopped, the margins
--                                and the screen as the settings have them,
--                                the log let go. Returns fn's results; an
--                                error is raised again after
--   screentest.bytes(s)          s as hex bytes ("41 42 ")
--   screentest.until_(fn, ms)    waits until fn() is true or ms pass;
--                                returns whether it was
--   screentest.code_of(c)        the key code and modifier bits that type
--                                character c (not the keypad's)
--   screentest.typed(key, text)  key(code, mods) for each character

local N = require "native"
local T = N.test
local screen = require "screen"
local panels = require "panels"
local config = require "config"
local keycodes = require "keycodes"
local themes = require "themes"

local M = {}

function M.available(log)
  if screen.stats().available ~= 0 then return true end
  log("no screen (screen.enabled false, or no framebuffer)")
  return false
end

function M.settled(check, what)
  local off, on
  for _ = 1, 15 do
    N.md_watchdog_kick()                -- (at 1080p a Pi's reset would come before a long test's end)
    T.md_test_screen_run(200, 0)
    off, on = T.md_test_screen_verify(0), T.md_test_screen_verify(1)
    if off == 0 and on == 0 then break end
  end
  check(off == 0 and on == 0, ("%sthe pixels match the cells (%d, %d wrong)")
        :format(what and what .. ": " or "", off, on))
end

-- (the screen as the settings have it again, then fn's results or its error)
local function restore(ok, ...)
  panels.stop()
  config.set("screen.margin_x", nil)
  config.set("screen.margin_y", nil)
  config.set("screen.theme", nil)
  themes.t_none = nil
  T.md_test_screen_clear()
  screen.reset()
  T.md_test_screen_hold(0)
  if not ok then error((...), 0) end
  return ...
end

function M.held(fn, margins)
  T.md_test_screen_hold(1)
  T.md_test_screen_clear()
  themes.t_none = {}
  config.set("screen.theme", "t_none")
  if margins then
    config.set("screen.margin_x", margins)
    config.set("screen.margin_y", margins)
  end
  return restore(pcall(fn))
end

function M.bytes(s)
  return (s:gsub(".", function(c) return ("%02X "):format(c:byte()) end))
end

function M.until_(fn, ms)
  local limit = N.md_clock_us() + ms * 1000
  while not fn() do
    if N.md_clock_us() >= limit then return false end
    N.md_watchdog_kick()
  end
  return true
end

-- each character's key: the lowest code that types it, plain before shifted
local Codes = {}
for code = 0, 0x53 do                   -- (0x54 on: the keypad's)
  local c = keycodes.Chars[code]
  if c then
    if not Codes[c[1]] then Codes[c[1]] = { code, 0 } end
    if c[2] and not Codes[c[2]] then Codes[c[2]] = { code, keycodes.Shift } end
  end
end

function M.code_of(c)
  local k = Codes[c]
  if not k then error("screentest: no key types " .. c, 2) end
  return k[1], k[2]
end

function M.typed(key, text)
  for c in text:gmatch(".") do key(M.code_of(c)) end
end

return M
