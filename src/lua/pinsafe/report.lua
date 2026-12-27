-- report.lua: pinsafe's findings (advice.lua) as text: the report on the SD
-- card, the lines of the log, a small display's pages. No natives.
--
--   report.Levels               the findings' levels, the worst first: { id, title = in the
--                               report, mark and colour = on the screen, todo = true: with
--                               something to do about it }
--   report.sorted(findings)     { bad = { ... }, check = , ok = , info = }
--   report.text(findings, about)   the whole report. about: { title lines ... ,
--                               header = the header's picture, tried = how the walkthrough
--                               went, foot: each a list of lines }
--   report.lines(findings)      the log's: { { level, text }, ... }; what is
--                               private is left out of it
--   report.settings(use)        a finding's settings as lines for minidexed.lua
--   report.summary(findings)    "2 things are wrong, 3 to try": and "2 wrong" for
--                               a small display
--   report.pages(findings, width)   a small display's: { { area, count, text }, ... },
--                               each text at most width characters

local datafile = require "datafile"
local util = require "util"

local M = {}

M.Width = 96                    -- the report's columns

M.Levels = {
  { id = "bad", title = "WRONG", mark = "WRONG ", colour = "bright_red", todo = true },
  { id = "check", title = "TO TRY, OR TO LOOK AT", mark = "TRY   ", colour = "bright_yellow", todo = true },
  { id = "ok", title = "WORKS", mark = "WORKS ", colour = "bright_green" },
  { id = "info", title = "ALSO", mark = "      ", colour = "white" },
}

function M.sorted(findings)
  local by = {}
  for _, level in ipairs(M.Levels) do by[level.id] = {} end
  for _, f in ipairs(findings) do table.insert(by[f.level], f) end
  return by
end

function M.settings(use)
  local paths, lines = {}, {}
  for path in pairs(use) do paths[#paths + 1] = path end
  table.sort(paths)
  for _, path in ipairs(paths) do
    local v = use[path]
    if type(v) == "string" then v = ("%q"):format(v)
    elseif type(v) == "table" then v = datafile.serialize(v):gsub("%s*\n%s*", " ")
    elseif path:find("address$") then v = ("0x%02X"):format(v) end
    lines[#lines + 1] = ("%s = %s"):format(path, tostring(v))
  end
  return lines
end

local function plural(n, one, many) return ("%d %s"):format(n, n == 1 and one or many) end

function M.summary(findings)
  local by = M.sorted(findings)
  local bad, check = #by.bad, #by.check
  if bad == 0 and check == 0 then return "Nothing wrong was found", "all well" end
  local parts, short = {}, {}
  if bad > 0 then
    parts[1], short[1] = plural(bad, "thing is wrong", "things are wrong"), bad .. " wrong"
  end
  if check > 0 then
    parts[#parts + 1], short[#short + 1] = plural(check, "thing to try, or to look at", "things to try, or to look at"),
      check .. " to try"
  end
  return table.concat(parts, "; "), table.concat(short, ", ")
end

local function paragraph(out, first, rest, text)
  for i, line in ipairs(util.wrap(text, M.Width - #first)) do
    out[#out + 1] = (i == 1 and first or rest) .. line
  end
end

-- (but a setting's name, a file's or a value stays as it is)
local function sentence(text)
  if text:match("^%S+"):find("[%.=_]") then return text end
  return text:sub(1, 1):upper() .. text:sub(2)
end

function M.text(findings, about)
  local by, out = M.sorted(findings), {}
  for _, line in ipairs(about) do out[#out + 1] = line end
  local function part(title, list, numbered)
    if #list == 0 then return end
    out[#out + 1] = ""
    out[#out + 1] = title
    out[#out + 1] = ("-"):rep(#title)
    for i, f in ipairs(list) do
      local mark = numbered and ("%2d. "):format(i) or "  - "
      paragraph(out, mark, "    ", ("%s: %s."):format(f.area, f.shown or f.text))
      for _, step in ipairs(f.fix or {}) do paragraph(out, "     > ", "       ", sentence(step)) end
      for _, line in ipairs(f.use and M.settings(f.use) or {}) do out[#out + 1] = "          " .. line end
      if numbered then out[#out + 1] = "" end
    end
    if numbered then out[#out] = nil end
  end
  if about.tried and #about.tried > 0 then
    out[#out + 1] = ""
    out[#out + 1] = "TRIED WITH YOU (the walkthrough)"
    out[#out + 1] = "--------------------------------"
    for _, line in ipairs(about.tried) do
      local indent = line:match("^ *")
      if indent ~= "" then out[#out + 1] = "      " .. line else paragraph(out, "  - ", "    ", line) end
    end
  end
  for _, level in ipairs(M.Levels) do part(level.title, by[level.id], level.todo) end
  if about.header then
    out[#out + 1] = ""
    out[#out + 1] = "THE HEADER, as it was found"
    out[#out + 1] = "---------------------------"
    out[#out + 1] = "Pin 1 is at the end where the SD card is, in the row nearer the middle of the board. The numbers in"
    out[#out + 1] = "the settings are GPIO numbers, not the pins'."
    out[#out + 1] = ""
    for _, line in ipairs(about.header) do out[#out + 1] = line end
  end
  for _, line in ipairs(about.foot or {}) do out[#out + 1] = line end
  return table.concat(out, "\r\n") .. "\r\n"            -- (for Windows' Notepad too)
end

function M.lines(findings)
  local by, out = M.sorted(findings), {}
  for _, level in ipairs(M.Levels) do
    for _, f in ipairs(by[level.id]) do
      local text = ("%s: %s"):format(f.area, f.text)
      if level.todo and f.fix and f.fix[1] then
        text = ("%s. %s"):format(text, f.private and "The names are in the report on the SD card" or sentence(f.fix[1]))
      end
      for _, line in ipairs(f.use and M.settings(f.use) or {}) do text = ("%s  %s"):format(text, line) end
      out[#out + 1] = { level.id, text }
    end
  end
  return out
end

function M.pages(findings, width)
  local by, out = M.sorted(findings), {}
  local n = #by.bad + #by.check
  local i = 0
  for _, level in ipairs { "bad", "check" } do
    for _, f in ipairs(by[level]) do
      i = i + 1
      for _, text in ipairs(util.wrap(f.short or f.text, math.max(width, 1))) do
        out[#out + 1] = { f.area, ("%d/%d"):format(i, n), text }
      end
    end
  end
  return out
end

return M
