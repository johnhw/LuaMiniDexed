-- help.lua: the HDMI screen's help page: the PC keyboard's keys, a game pad's buttons, and how
-- to get about the menus and the Lua console, over the whole screen
-- (panels.overlay), until Esc, Enter or F1. While it is shown the keyboard's
-- keys do nothing else (no notes, no menus, no actions); a knob or
-- button still works the menus (the LCD shows them).
--
--   help.open()      the help page shown: true, or nil and why (no screen)
--   help.close()     the screen as it was before
--   help.shown()     true while it is shown
--   help.Keys        the keys that close it ([code] = true)
--   help.Pages       the page's text: { { title, { line, ... } }, ... },
--                    a panel each, side by side; a line is text, or
--                    { keys, what } (the keys in a column of their own)
--
-- The action "help" (F1: pckeyboard.Bindings) opens it, or closes it.
--
-- KEEP THIS UP TO DATE (test menukeys has each key and pad's button bound named here, but
-- cannot tell if what is said of it is true): the keys here are pckeyboard.lua's, menukeys.lua's,
-- lineedit.lua's, screenconsole.lua's and gamepad.lua's (notes/hdmi.md). Only
-- how to use the screen: nothing of the menus' structure or the Lua API,
-- which change.

local actions = require "actions"
local keycodes = require "keycodes"
local panels = require "panels"
local screen = require "screen"
local util = require "util"

local M = {}

local K = keycodes
M.Keys = { [K.Escape] = true, [K.Enter] = true, [K.KeypadEnter] = true, [K.F1] = true }

M.Pages = {
  { "Keyboard", {
    "In the menus",
    { "↑ ↓", "move up and down the list" },
    { "→ Enter", "open the item (→: a value's step up; Save: Enter only)" },
    { "← Esc Backspace", "go back (← on a value: a step down)" },
    { "Home", "back to the top of the menus" },
    { "Alt+↑ ↓  Shift+↑ ↓", "the same item of the next or previous TG (or operator)" },
    { "Tab  Shift+Tab", "the next or previous TG" },
    "",
    "Changing the value highlighted",
    { "→  ←", "a step up, down" },
    { "Shift+arrow", "by 1, where a step is larger" },
    { "Ctrl+arrow", "10 steps" },
    { "Home End", "the least, the most" },
    { "Delete", "back to its default" },
    { "Enter", "type a number; flip a switch; a list of the choices" },
    "",
    "Anywhere",
    { "Ctrl+F", "search the list, or the names a value can take" },
    { "Ctrl+C", "panic: every note off, whatever is shown" },
    { "Ctrl+Z", "undo a change made in the menus" },
    { "Ctrl+Y  Ctrl+Shift+Z", "redo it" },
    { "Page Up  Page Down", "the next or previous program" },
    { "Keypad +  -", "the master volume" },
    { "Keypad *  /", "the notes' octave, up or down" },
    { "Shift+Page Up  Down", "page back through the system log" },
    { "Shift+End", "the system log's newest lines again" },
    { "Ctrl+Page Up  Down", "page the TGs' table" },
    { "F1", "this help" },
    { "F11", "a full-screen Lua console" },
    { "F12", "the Lua console" },
    "",
    "Playing",
    { "Z S X D C V ... ,", "notes, an octave from C2 (60 is C3), as a piano's keys" },
    { "Q 2 W 3 E R ... U", "the octave above, from C3" },
  } },
  { "Using the menus", {
    "The menus are a list: the highlighted line is where you",
    "are. Open an item to go into it, or to change its value;",
    "go back to return. The Menu panel and the LCD show the",
    "same menus, and a knob and buttons work them too:",
    "turning moves (or changes the value), pressing opens.",
    "",
    "A change takes effect at once. Ctrl+Z undoes it.",
    "",
    "Typing a number (Enter on a value): a number (64, 2.5k,",
    "300 ms), a sum (64-12), or a change of the value shown",
    "(+5, *2, /2). Enter sets it, Esc leaves it as it was;",
    "one that cannot be taken turns red.",
    "",
    "A list of names (Ctrl+F, or Enter on a choice): type to",
    "narrow it, ↑ ↓ Page Up/Down Home End to move, Enter to",
    "take one, Esc to close it.",
    "",
    "A name (a performance's, a voice's): type over it; ← →",
    "Home End move, Backspace and Delete delete, Enter",
    "stores it, Esc goes back.",
    "",
    "A game pad (its bindings, if they were not changed)",
    { "D-pad  A  B", "as the arrows, Enter and Esc" },
    { "Back  -", "to the top of the menus, from anywhere" },
    { "X", "plays a chord, while held (PlayStation: Square)" },
    { "Left stick", "bends the pitch; up: the mod wheel" },
    { "LT RT", "the sustain pedal, the pressure on the keys" },
    { "LB RB", "the performance before, after" },
    { "Start  +", "panic: every note off" },
    { "Y with LB RB", "the TG before, after" },
    { "Y with LT RT", "the program before, after" },
    { "Y with D-pad ↑ ↓", "as turned with the switch held" },
    { "Back with Start", "start again, as at power on" },
    { "- with +", "the same, on a Switch pad" },
    { "Guide", "this help" },
    "Others, or other notes: gamepad.bindings, in the",
    "settings file.",
  } },
  { "The Lua console", {
    "F12 gives the keyboard to the console (its input row);",
    "F12 again, or Esc on an empty line, gives it back.",
    "While it has the keyboard, keys play no notes and do",
    "not work the menus.",
    "",
    "Type a line of Lua and press Enter: it runs, and the",
    "values it gives are printed (an error in red). A line",
    "that is not finished (function f()) waits for more.",
    "",
    { "↑ ↓", "earlier lines again" },
    { "← → Home End", "move along the line" },
    { "Ctrl+← →", "by a word" },
    { "Ctrl+U  Ctrl+K", "delete to the start, to the end" },
    { "Tab", "complete a name, or list them" },
    { "Page Up  Down", "page the console's output" },
    "",
    "To play a note, or set a value by its name:",
    "  send_midi{note_on=64, length=500}",
    '  send_osc("/tg1/cutoff", 70)',
    "",
    "F11 is a console of its own over the whole screen, with",
    "nothing of the log in it. F11 again: the dashboard.",
    "",
    "A line starting with : is a command: :help lists them.",
  } },
}

M.KeyColumn = 22                -- the keys' column in a line { keys, what }

-- A line of the page as those it takes in width columns: text, or the keys padded to their
-- column and what they do beside it
local function lines_of(l, width)
  if type(l) == "string" then return #screen.cells(l) > width and util.wrap(l, width) or { l } end
  local keys = "  " .. l[1]
  local at = math.max(#screen.cells(keys) + 1, M.KeyColumn + 2)
  local out = util.wrap(l[2], math.max(width - at, 10))
  for i, text in ipairs(out) do
    out[i] = (i == 1 and keys .. (" "):rep(at - #screen.cells(keys)) or (" "):rep(at)) .. text
  end
  return out
end

local function tree()
  local cols = {}
  local _, _, columns = screen.area()
  local width = math.floor(columns / #M.Pages) - 4      -- (within the frame and its margin)
  for _, page in ipairs(M.Pages) do
    local widgets = {}
    for _, l in ipairs(page[2]) do
      for _, text in ipairs(lines_of(l, width)) do widgets[#widgets + 1] = panels.label(text) end
    end
    cols[#cols + 1] = { name = "help." .. page[1], title = page[1], align = "left",
                        role = "help", widgets = widgets }
  end
  return { rows = {
    { size = 3, name = "help", border = "double", role = "title", widgets = {
      panels.label("MiniDexed: the screen's keys.  Esc, Enter or F1 to close.",
                   { align = "centre" }) } },
    { cols = cols },
  } }
end

-- (the keyboard while it is open: Esc, Enter, F1 close it, the rest do nothing)
local page = panels.overlay {
  key = function(code)
    if M.Keys[code] then M.close() end
    return true
  end,
  repeats = function() return false end,
}

function M.shown() return page:shown() end

function M.open()
  if page:shown() then return true end
  if screen.size() == 0 then return nil, "help: no screen" end
  return page:open(tree())
end

function M.close() page:close() end

actions.register("help", function()
  if M.shown() then M.close() return true end
  local ok, err = M.open()
  if not ok then return false, err end
  return true
end, false)

return M
