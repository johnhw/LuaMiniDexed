-- page.lua: pinsafe's findings on the HDMI screen, over the dashboard
-- (panels.cover), as the help page is: until Esc or Enter, or page.close().
-- The knobs and buttons go on working, so that they can be tried with it
-- there, and so does a PC keyboard, but for those two keys.
--
--   page.show(findings, summary, picture)   shown, or drawn again: true, or nil and
--                       why (no screen). picture: the header's, a list of lines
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
  if not shown then
    shown = true
    focus_before = pckeyboard.focus
    pckeyboard.focus = Focus
  end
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
