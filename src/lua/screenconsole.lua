-- screenconsole.lua: a Lua console on the HDMI screen, typed on a PC
-- keyboard (notes/hdmi-menu.md §12.1). Its place is a panel with
-- panels.console() (a log with an input row); panels.lua attaches it when
-- one is shown, and takes it away when the panels go.
--
-- While a console is attached, the action "console" (actions.lua; F12 in
-- pckeyboard.Bindings) gives it the keys: then they play no notes and work
-- no menus. F12 again, or Esc on an empty line, gives them back; so does
-- a layout without a console (a relayout of the panels keeps them). A line
-- typed (lineedit.lua: the keys there) runs on Enter, in the main loop:
-- Lua, an expression's values printed (console.eval: interpreted, so the
-- watchdog can stop it), an error in red; a line that is not yet a whole
-- chunk ("function f()") waits for more (">>"). A line starting with ":"
-- is a console command (":help", ":test keys"). A module loaded is known
-- by its name (synth.tg_count()). While a console is attached, what is
-- printed (the hook print: a script's print, and so Lua's log lines)
-- shows there too. Page Up and Page Down page its output; it follows the
-- newest lines again at Enter, or once the keys go back. The action and
-- the print handler are MiniDexed's, made once: with no console attached
-- they do nothing.
--
--   screenconsole.attach(panel)   its place (nil: none; panels.lua)
--   screenconsole.focus(on)       the keys to it (true) or back
--   screenconsole.focused()       true while it has the keys
--   screenconsole.run(line)       as if typed and Enter pressed
--   screenconsole.Prompt, .More   the input row's prompt, and the prompt
--                                 while a chunk waits for more lines
--   screenconsole.Hint            the input row's text while unfocused
--   screenconsole.Colours         { prompt, echo (a line run), value,
--                                 error, idle (unfocused) }
--   screenconsole.Env             the lines' globals: the real ones, then
--                                 the modules loaded, by name; what a line
--                                 sets is a real global

local screen = require "screen"
local sched = require "sched"
local native = require "native"
local hooks = require "hooks"
local actions = require "actions"
local console = require "console"
local keycodes = require "keycodes"
local pckeyboard = require "pckeyboard"
local lineedit = require "lineedit"

local M = {}

M.Prompt, M.More = "> ", ">> "
M.Hint = "F12: Lua console"
-- (names, not palette places: screen.define takes places for scripts'
-- colours from 255 down)
M.Colours = { prompt = "bright_green", echo = "grey", value = "bright_cyan", error = "bright_red",
              idle = "dim" }

local place                     -- the panel
local is_focused = false
local resume = false            -- focused when detached: a relayout gives it back
local ed = lineedit.new()
local chunk                     -- the lines of a chunk not yet whole

local function out(text, fg)
  if place then place.log_pane:print(text, fg) end
end

-- The hook print: each line printed shows here too
local function printed(text) out(text) end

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
    if col + 1 < width then
      runs[#runs + 1] = screen.raw(text:sub(col + 2)); runs[#runs + 1] = fg
    end
  end
  pane:put(0, 0, runs)
end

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
  repeats = function(code) return keycodes.Repeats[code] == true end,
  key = function(code, mods)
    if not place then return false end
    if code == keycodes.F12 then M.focus(false) return true end
    if code == keycodes.PageUp or code == keycodes.PageDown then
      place.log_pane:page(code == keycodes.PageUp and -1 or 1)
      return true
    end
    local r = ed:key(code, mods)
    if r == "enter" then
      place.log_pane:page(nil)        -- (back to the newest lines)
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
  pckeyboard.set_focus(is_focused and Handler or nil)
  if place and not is_focused then place.log_pane:page(nil) end  -- (nothing left to page it)
  draw()
end

function M.focused() return is_focused end

-- The action "console": the keys to the console, or back
actions.register("console", function()
  if place then M.focus(not is_focused) end
end, false)
hooks.on("print", printed, { name = "screenconsole", owner = false })

-- A relayout of the panels detaches the console and attaches the new one
-- in one go (panels.lua): the keys stay with it. A layout without one
-- leaves them unfocused (resume is forgotten in the next pass).
local function settled() resume = false end

function M.attach(panel)
  if panel == place then return end
  place = panel
  if panel then
    if resume then resume = false; M.focus(true) else draw() end
  else
    resume = resume or is_focused
    if resume then sched.after(0, settled) end
    M.focus(false)
  end
end

return M
