-- screenconsole.lua: a Lua console on the HDMI screen, typed on a PC
-- keyboard (notes/hdmi-menu.md §12.1). Its place is a panel with
-- panels.console() (a log with an input row); panels.lua attaches it when
-- one is shown, and takes it away when the panels go.
--
-- F12 (pckeyboard.ConsoleKey) gives it the keys: then they play no notes
-- and work no menus. F12 again, or Esc on an empty line, gives them back.
-- A line typed (lineedit.lua: the keys there) runs on Enter, in the main
-- loop: Lua, an expression's values printed (console.eval: interpreted, so
-- the watchdog can stop it), an error in red; a line that is not yet a
-- whole chunk ("function f()") waits for more (">>"). A line starting with
-- ":" is a console command (":help", ":test keys"). A module loaded is
-- known by its name (synth.tg_count()). While a console is on
-- the screen, print (and so Lua's log lines) shows there too. Page Up and
-- Page Down page its output.
--
--   screenconsole.attach(panel)   its place (nil: none; panels.lua)
--   screenconsole.focus(on)       the keys to it (true) or back
--   screenconsole.focused()
--   screenconsole.run(line)       as if typed and Enter pressed

local screen = require "screen"
local sched = require "sched"
local native = require "native"
local pckeyboard = require "pckeyboard"
local lineedit = require "lineedit"

local M = {}

M.Prompt, M.More = "> ", ">> "
M.Hint = "F12: Lua console"
M.Colours = { prompt = "bright_green", echo = 245, value = "bright_cyan", error = "bright_red",
              idle = 240 }

local PageUp, PageDown = 0x4B, 0x4E
local Repeats = { [0x4F] = true, [0x50] = true, [0x51] = true, [0x52] = true, [0x2A] = true,
                  [0x4C] = true, [PageUp] = true, [PageDown] = true }

local place                     -- the panel
local is_focused = false
local ed = lineedit.new({ history = 200 })
local chunk                     -- the lines of a chunk not yet whole
local original                  -- print, as it was before the console wrapped it

local function out(text, fg)
  if place and place.log_pane then place.log_pane:print(text, fg) end
end

local function wrapped(...)
  original(...)
  if not place then return end
  local parts = {}
  for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
  out(table.concat(parts, "\t"))
end

-- The input row: the prompt, the line (scrolled to keep the cursor in
-- view), the cursor a cell in reversed colours; unfocused, dim, with a hint
local function draw()
  local pane = place and place.input_pane
  if not pane then return end
  local c = M.Colours
  local fg, bg = place.fg, place.bg
  local prompt = chunk and M.More or M.Prompt
  local width = math.max(1, pane.w - #prompt)
  local runs = { screen.raw(prompt), is_focused and c.prompt or c.idle }
  if not is_focused then
    local text = ed.text ~= "" and ed.text or M.Hint
    runs[3], runs[4] = screen.raw((text .. (" "):rep(width)):sub(1, width)), c.idle
  else
    local text, col = ed:view(width)
    text = text .. (" "):rep(width - #text)
    if col > 0 then runs[#runs + 1] = screen.raw(text:sub(1, col)); runs[#runs + 1] = fg end
    runs[#runs + 1] = screen.raw(text:sub(col + 1, col + 1)); runs[#runs + 1] = { bg, fg }
    if col + 1 < width then runs[#runs + 1] = screen.raw(text:sub(col + 2)); runs[#runs + 1] = fg end
  end
  pane:put(0, 0, runs)
end

-- The lines' globals: the real ones, then the modules loaded by name
-- (synth, config, panels, ...); what a line sets is a real global
M.Env = setmetatable({}, {
  __index = function(_, k)
    local v = _G[k]
    if v == nil then v = package.loaded[k] end
    return v
  end,
  __newindex = _G,
})

local function execute(line)
  native.md_watchdog_kick()     -- (the line is timed on its own)
  local console = require "console"
  if not chunk and line:sub(1, 1) == ":" then
    console.execute(line:sub(2))        -- (its "> line" and its lines: print, so here too)
    return
  end
  out((chunk and M.More or M.Prompt) .. line, M.Colours.echo)
  local text = chunk and (chunk .. "\n" .. line) or line
  if not text:match("%S") then chunk = nil return end
  local ok, result, more = console.eval(text, "screen", M.Env)
  if not ok and more == "incomplete" then
    chunk = text
  else
    chunk = nil
    if not ok then out(result, M.Colours.error)
    elseif result then out(result, M.Colours.value) end
  end
  draw()
end

-- Runs in the main loop (not in the key's handling): what it does may take
-- a while, or load things
function M.run(line)
  sched.after(0, execute, line)
end

local Handler = {
  repeats = function(code) return Repeats[code] == true end,
  key = function(code, mods)
    if not place then return false end
    if code == PageUp or code == PageDown then
      local rows = math.max(1, place.log_pane.h - 1)
      place.log_pane:page(code == PageUp and rows or -rows)
      return true
    end
    local r = ed:key(code, mods)
    if r == "enter" then
      place.log_pane:page(-1000000)   -- (back to the newest lines)
      local line = ed:submit()
      if line:match("%S") or chunk then M.run(line) end
    elseif r == "esc" then
      if ed.text == "" and not chunk then M.focus(false) return true end
      ed:set("")
      chunk = nil
    end
    draw()
    return true                 -- (every key is the console's)
  end,
}

function M.focus(on)
  is_focused = (on and place ~= nil) or false
  pckeyboard.focus = is_focused and Handler or nil
  draw()
end

function M.focused() return is_focused end

local function toggle()
  if not place then return false end
  M.focus(not is_focused)
  return true
end

function M.attach(panel)
  if panel == place then return end
  place = panel
  if panel then
    if not original then original = _G.print end
    if _G.print ~= wrapped then
      original = _G.print
      _G.print = wrapped
    end
    pckeyboard.on_console_key = toggle
    draw()
  else
    if _G.print == wrapped then _G.print = original end
    if pckeyboard.on_console_key == toggle then pckeyboard.on_console_key = nil end
    M.focus(false)
  end
end

return M
