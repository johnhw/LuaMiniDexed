-- page.lua: pinsafe's findings on the HDMI screen, over the dashboard
-- (panels.cover), as the help page is: until Esc or Enter, or page.close().
-- The knobs and buttons go on working, so that they can be tried with it
-- there, and so does a PC keyboard, but for those two keys.
--
--   page.show(findings, summary, picture)   shown, or drawn again: true, or nil and
--                       why (no screen). picture: the header's, a list of lines
--   page.walk(view, picture)   the walkthrough's step in its place (guide.lua: walk.lua's
--                       view, with results, how, at, chooses), drawn when it has changed
--   page.shown()        true while it is shown
--   page.close()

local config = require "config"
local fault = require "fault"
local keycodes = require "keycodes"
local panels = require "panels"
local pckeyboard = require "pckeyboard"
local report = require "pinsafe.report"
local screen = require "screen"
local util = require "util"

local M = {}

M.Keys = { [keycodes.Escape] = true, [keycodes.Enter] = true, [keycodes.KeypadEnter] = true }
M.Colours = { bad = "bright_red", check = "bright_yellow", ok = "bright_green", info = "white" }
M.Marks = { bad = "WRONG ", check = "TRY   ", ok = "WORKS ", info = "      " }
M.RightColumns = 94             -- the header's picture, its frame included; left out
M.LeftColumns = 80              -- if it does not leave the findings so many

local shown = false
local focus_before

local function lines_of(findings, width, rows)
  local by, out = report.sorted(findings), {}
  local function add(text, colour)
    if #out < rows then out[#out + 1] = panels.label(text, { fg = colour }) end
  end
  for _, level in ipairs { "bad", "check", "ok", "info" } do
    for _, f in ipairs(by[level]) do
      for i, line in ipairs(util.wrap(("%s: %s"):format(f.area, f.shown or f.text), width - 6)) do
        add((i == 1 and M.Marks[level] or "      ") .. line, M.Colours[level])
      end
      if level == "bad" or level == "check" then
        for _, step in ipairs(f.fix or {}) do
          for i, line in ipairs(util.wrap(step, width - 10)) do add((i == 1 and "        > " or "          ") .. line) end
        end
        for _, line in ipairs(f.use and report.settings(f.use) or {}) do add("            " .. line, "bright_cyan") end
      end
    end
  end
  return out
end

local Focus = {
  key = function(code)
    if M.Keys[code] and panels.covered() then M.close() return true end
    if not panels.covered() then M.close() end          -- (another layout took the screen)
    return false
  end,
  repeats = function() return false end,
}

function M.shown() return shown and panels.covered() end

function M.show(findings, summary, picture)
  local columns, rows = screen.size()
  if columns == 0 then return nil, "no screen" end
  columns = columns - 2 * config.current.screen.margin_x
  rows = rows - 2 * config.current.screen.margin_y
  local right = {}
  for i, line in ipairs(picture or {}) do right[i] = panels.label(line) end
  local wide = columns - M.RightColumns >= M.LeftColumns and #right > 0
  local cols = { { name = "wiring.findings", title = "What was found", align = "left", role = "help",
                   widgets = lines_of(findings, (wide and columns - M.RightColumns or columns) - 4, rows - 5) } }
  if wide then
    cols[2] = { size = M.RightColumns, name = "wiring.header", title = "The header, as it was found", align = "left",
                role = "help", widgets = right }
  end
  local ok, err = panels.cover { rows = {
    { size = 3, name = "wiring", border = "double", role = "title", widgets = {
      panels.label(("The wiring: %s.  Esc or Enter to close."):format(summary), { align = "centre" }) } },
    { cols = cols } } }
  if not ok then return nil, err end
  if pckeyboard.focus ~= Focus then
    shown = true
    focus_before = pckeyboard.focus
    pckeyboard.focus = Focus
  end
  return true
end

-- The walkthrough: what to do now, large and alone at the top; how to answer; what
-- was done so far; the header
local walk_drawn
local StateColours = { works = "bright_green", off = "bright_yellow", unsure = "bright_yellow", skipped = "white" }
local StateMarks = { works = "[x] ", off = "[-] ", unsure = "[?] ", skipped = "[ ] " }

function M.walk(v, picture)
  local columns, rows = screen.size()
  if columns == 0 then return nil, "no screen" end
  local width = columns - 2 * config.current.screen.margin_x
  local now, plain = {}, { v.n, v.at }
  local function add(list, text, colour, at)
    for _, line in ipairs(text == "" and { "" } or util.wrap(text, at or width - 6)) do
      list[#list + 1] = panels.label(line, { fg = colour })
      plain[#plain + 1] = line
    end
  end
  if v.note then
    local n = v.note
    add(now, "")
    add(now, ("%s: %s"):format(n.title, n.quiet and n.text or n.state == "works" and "it works"
      or n.state == "off" and "switched off for now" or "not tried"), StateColours[n.state])
  else
    add(now, "")
    add(now, v.text, "bright_white")
    add(now, "")
    for _, line in ipairs(v.help or {}) do add(now, line) end
    add(now, "")
    if v.asks then
      for i, what in ipairs { "yes", "again", "off" } do
        local mark = v.chooses and i == v.at and "  > " or "    "
        local line = mark .. ({ "Y  ", "N  ", "D  " })[i] .. v.labels[what]
        now[#now + 1] = panels.label(line, { fg = v.chooses and i == v.at and "bright_green" or "bright_cyan" })
        plain[#plain + 1] = line
      end
    else
      add(now, "It is ticked off as soon as it is seen to work.  N: try again.  D: switch it off for now.", "bright_cyan")
    end
    add(now, "")
    for _, line in ipairs(v.how or {}) do add(now, line) end
  end
  local done = {}
  for _, r in ipairs(v.results or {}) do
    add(done, ("%s%s%s"):format(StateMarks[r.state], r.title, r.text and ": " .. r.text or ""), StateColours[r.state],
      math.max(width - M.RightColumns - 4, 40))
  end
  plain = table.concat(plain, "\n")
  local right = {}
  for i, line in ipairs(picture or {}) do right[i] = panels.label(line) plain = plain .. line end
  if plain == walk_drawn and shown and panels.covered() then return true end
  local below = { { name = "wiring.done", title = "So far", align = "left", role = "help", widgets = done } }
  if width - M.RightColumns >= 40 and #right > 0 then
    below[2] = { size = M.RightColumns, name = "wiring.header", title = "The header", align = "left", role = "help", widgets = right }
  end
  local ok, err = panels.cover { rows = {
    { size = 3, name = "wiring", border = "double", role = "title", widgets = {
      panels.label(("Step %d of %d: %s"):format(v.n, v.count, v.title), { align = "centre" }) } },
    { size = 26, name = "wiring.step", title = "Now", align = "left", role = "help", widgets = now },
    { cols = below } } }
  if not ok then return nil, err end
  shown, walk_drawn = true, plain
  return true
end

function M.close()
  if not shown then return end
  shown = false
  if pckeyboard.focus == Focus then pckeyboard.focus = focus_before end
  focus_before = nil
  if panels.covered() then
    local ok, err = panels.uncover()
    if not ok then fault.warn("wiring", tostring(err)) end
  end
end

return M
