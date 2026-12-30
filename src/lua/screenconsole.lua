-- screenconsole.lua: the Lua consoles on the HDMI screen, typed on a PC
-- keyboard (notes/hdmi.md). There are two, each with its own line, history
-- and output: the dashboard's, and the one over the whole screen
-- (consoleview.lua). Their places are panels with panels.console() (a log
-- with an input row; { view = true }: the whole screen's); panels.lua
-- attaches the one shown, and takes it away when the panels go.
--
-- While the dashboard's is attached, the action "console" (actions.lua; F12
-- in pckeyboard.Bindings) gives it the keys: then they play no notes and
-- work no menus. F12 again, or Esc on an empty line, gives them back; so does
-- a layout without a console (a relayout of the panels keeps them). The
-- whole screen's has the keys as long as it is shown. F11 (the action
-- "console_view") goes to that one and back, from either.
--
-- A line typed (lineedit.lua: the keys there) runs on Enter, in the main loop:
-- Lua, an expression's values printed (console.eval: interpreted, so the
-- watchdog can stop it), an error in red; a line that is not yet a whole
-- chunk ("function f()") waits for more (">>"). A line starting with ":"
-- is a console command (":help", ":test keys"). A module loaded is known
-- by its name (synth.tg_count()). Tab completes the word before the cursor
-- (complete.lua), lists what it may be, or shows a function's parameters.
-- Page Up and Page Down page the output; it follows the
-- newest lines again at Enter, or once the keys go back.
--
-- Ctrl+C is the panic (pckeyboard.Anywhere), and ends a wait and drops the commands that wait, as on telnet.
--
-- What is printed (the hook print: a script's print, and so Lua's log lines)
-- shows in the dashboard's while it is attached. The whole screen's shows
-- only what its own lines print: as they run, and later by a function typed
-- there (a task's). It keeps its last screenconsole.Keep lines while it is
-- not shown. The action and the print handler are MiniDexed's, made once:
-- with no console attached they do nothing.
--
--   screenconsole.attach(panel)   its place (nil: none; panels.lua)
--   screenconsole.focus(on)       the keys to it (true) or back
--   screenconsole.focused()       true while it has the keys
--   screenconsole.viewing()       true while the whole screen's is shown
--   screenconsole.run(line)       as if typed and Enter pressed
--   screenconsole.say(text, fg)   a line into the whole screen's, shown or not
--   screenconsole.Prompt, .More   the input row's prompt, and the prompt
--                                 while a chunk waits for more lines
--   screenconsole.Hint            the input row's text while unfocused
--   screenconsole.Colours         { prompt, echo (a line run), value,
--                                 error, idle (unfocused), names (Tab's) }
--   screenconsole.Env             the lines' globals: send_midi and send_osc
--                                 (send.lua), the real ones, then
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
local send = require "send"
-- Complete is required where used: the boot does not load it.

local M = {}

M.Prompt, M.More = "> ", ">> "
M.Hint = "F12: Lua console"
-- (names, not palette places: screen.define takes places for scripts'
-- colours from 255 down)
M.Colours = { prompt = "bright_green", echo = 246, value = "bright_cyan", error = "bright_red",
              idle = "dim", names = "bright_yellow" }
M.Keep = 200                    -- the whole screen's output kept, in lines

-- A console: { ed, chunk (the lines of a chunk not yet whole), kept (the whole
-- screen's: its output, { text, colour } a line) }
local Dash = { ed = lineedit.new() }
local View = { ed = lineedit.new(), kept = {} }

local con = Dash                -- the one attached last
local place                     -- its panel (nil: none attached)
local is_focused = false
local resume                    -- the one focused when detached: a relayout gives it back
local running = false           -- a line of the whole screen's console runs

-- A line (or several) into console c: shown if it is the one attached
local function out(c, text, fg)
  if c.kept then
    for line in (tostring(text) .. "\n"):gmatch("([^\n]*)\n") do
      c.kept[#c.kept + 1] = { line, fg }
      if #c.kept > M.Keep then table.remove(c.kept, 1) end
    end
  end
  if place and con == c then place.log_pane:print(text, fg) end
end
function M.say(text, fg) out(View, text, fg) end

-- The hook print: each line printed shows in the dashboard's console; in
-- the whole screen's, those of its own lines
local function printed(text)
  if running then out(View, text) elseif con == Dash then out(Dash, text) end
end

-- fn(...) as a line of the whole screen's console: what it prints shows there
local function ran(before, ok, ...)
  running = before
  if not ok then error((...), 0) end
  return ...
end
local function as_view(fn, ...)
  local before = running
  running = true
  return ran(before, pcall(fn, ...))
end

-- The input row: the prompt, the line (scrolled to keep the cursor in
-- view), the cursor a cell in reversed colours; unfocused, dim, with a hint
local function draw()
  local pane = place and place.input_pane
  if not pane then return end
  local c, ed = M.Colours, con.ed
  local fg, bg = place.fg, place.bg
  local prompt = con.chunk and M.More or M.Prompt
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

M.Env = setmetatable({ send_midi = send.midi, send_osc = send.osc }, {
  __index = function(_, k)
    local v = _G[k]
    if v == nil then v = package.loaded[k] end
    return v
  end,
  __newindex = _G,
})

-- (the whole screen's: its print shows there whenever it runs, a task's too)
local function view_print(...) as_view(print, ...) end
Dash.env = M.Env
View.env = setmetatable({}, {
  __index = function(_, k)
    if k == "print" then return view_print end
    return M.Env[k]
  end,
  __newindex = _G,
})

local function execute(c, line)
  native.md_watchdog_kick()     -- (the line is timed on its own)
  if not c.chunk and line:sub(1, 1) == ":" then
    console.execute(line:sub(2))        -- (its "> line" and its lines: print, so here too)
    return
  end
  out(c, (c.chunk and M.More or M.Prompt) .. line, M.Colours.echo)
  local text = c.chunk and (c.chunk .. "\n" .. line) or line
  if not text:match("%S") then c.chunk = nil return end
  local ok, result, more = console.eval(text, "screen", c.env, true)
  if not ok and more == "incomplete" then
    c.chunk = text
  else
    c.chunk = nil
    if not ok then
      out(c, result, M.Colours.error)
      if result:find("')' expected near '='", 1, true) then
        out(c, "(names with values go in braces: send_midi{note_on=64})", M.Colours.names)
      end
    elseif result then out(c, result, M.Colours.value) end
  end
  draw()
end

-- Runs in the main loop (not in the key's handling): what it does may take
-- a while, or load things
function M.run(line)
  if con == View then sched.after(0, as_view, execute, View, line)
  else sched.after(0, execute, Dash, line) end
end

-- Names in columns, as many as fit
local function list(names)
  local widest = 0
  for _, name in ipairs(names) do widest = math.max(widest, #name) end
  local columns = math.max(1, math.floor(place.log_pane.w / (widest + 2)))
  local rows = math.ceil(#names / columns)
  for r = 1, rows do
    local line = {}
    for i = r, #names, rows do line[#line + 1] = names[i] .. (" "):rep(widest + 2 - #names[i]) end
    out(con, table.concat(line), M.Colours.names)
  end
end

-- Tab: the word before the cursor completed as far as it is certain; if
-- that adds nothing, what it may be, or the parameters of the function called
local function tab()
  local ed = con.ed
  local word_end = ed.pos
  local complete = require "complete"
  local c = complete.at(ed.text:sub(1, word_end), con.env)
  if #c.names == 0 then
    if c.hint then out(con, c.hint, M.Colours.names) end
    return
  end
  local word = ed.text:sub(c.from + 1, word_end)
  local text = complete.common(c.names)
  if #c.names == 1 then
    local ending = c.ending(text)
    if ed.text:sub(word_end + 1, word_end + #ending) ~= ending then text = text .. ending end
  end
  if #text >= #word and text ~= word then ed:replace(c.from, text)
  elseif #c.names > 1 then list(c.names)
  elseif c.hint then out(con, c.hint, M.Colours.names) end
end

local Handler = {
  interrupt = function() console.cancel() end,  -- (Ctrl+C, a panic: and what it does on telnet)
  repeats = function(code) return keycodes.Repeats[code] == true end,
  key = function(code, mods)
    if not place then return false end
    local ed = con.ed
    if code == keycodes.F11 then actions.run("console_view") return true end
    if code == keycodes.F12 then
      if con ~= View then M.focus(false) end    -- (the whole screen's keeps them)
      return true
    end
    if code == keycodes.PageUp or code == keycodes.PageDown then
      place.log_pane:page(code == keycodes.PageUp and -1 or 1)
      return true
    end
    if code == keycodes.Tab then
      place.log_pane:page(nil)
      tab()
      draw()
      return true
    end
    local r = ed:key(code, mods)
    if r == "enter" then
      place.log_pane:page(nil)        -- (back to the newest lines)
      local line = ed:submit()
      if line:match("%S") or con.chunk then M.run(line) end
    elseif r == "esc" then
      if con ~= View and ed.text == "" and not con.chunk then M.focus(false) return true end
      ed:set("")
      con.chunk = nil
    end
    draw()
    return true                 -- (every key is the console's)
  end,
}

function M.focus(on)
  is_focused = (on and place ~= nil) or false
  if is_focused then pckeyboard.take(Handler) else pckeyboard.leave(Handler) end
  if place and not is_focused then place.log_pane:page(nil) end  -- (nothing left to page it)
  draw()
end

function M.focused() return is_focused end
function M.viewing() return place ~= nil and con == View end

-- The action "console": the keys to the console, or back
actions.register("console", function()
  if place and con ~= View then M.focus(not is_focused) end
end, false)
hooks.on("print", printed, { name = "screenconsole", owner = false })

-- A relayout of the panels detaches the console and attaches the new one
-- in one go (panels.lua): the keys stay with it. A layout without one
-- leaves them unfocused (resume is forgotten in the next pass).
local function settled() resume = nil end

function M.attach(panel)
  if panel == place then return end
  if panel then
    place, con = panel, panel.console_view and View or Dash
    if con == View then         -- (what C++ kept of it, if anything, is not all)
      place.log_pane:clear()
      for _, l in ipairs(View.kept) do place.log_pane:print(l[1], l[2]) end
    end
    if resume == con or con == View then resume = nil; M.focus(true) else draw() end
  else
    resume = resume or is_focused and con or nil
    if resume then sched.after(0, settled) end
    place = nil
    M.focus(false)
  end
end

return M
