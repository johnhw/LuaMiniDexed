-- small.lua: the walkthrough on a small display, which may be all there is to read: what
-- to do in a few words that stand still, not a sentence that goes by. The rest is in the
-- guide to have beside it (docs/lcd_guide.md), which has each of these words. No natives.
--
--   small.frames(v, say, columns, rows)   what to show, one after another: a list of
--                { menu, param, value, extra = { row 3, ... }, ms = how long }; the first
--                three as menu.message has them. v: walk.lua's view. say: what can answer now:
--                { knob, switch, button, midi, keyboard, pad: true if so; at = the knob's choice;
--                  moved = true: it was just moved; hold = "knob" or "button": what passes over
--                  a part when it is held }
--   small.Width  the letters that a line of a step's brief, hints and means has at most
--
-- Two lines: "2/9  Volume knob" and "Turn right >>"; or a question, and under it
-- ">Yes  No  Skip", where the knob moves the mark. A part that nothing comes from gets more
-- lines in turn: its pins, what the wiring looks like. A display of more rows has them
-- below, all at once.

local util = require "util"
local walk = require "pinsafe.walk"

local M = {}

M.Width = 15                    -- (16 columns: the menus' second line begins with a space)
M.FirstMs, M.PageMs = 4000, 2500        -- what to do stands longer than the rest
M.Words = { "Yes", "No", "Skip" }
M.Means = { "It works", "Try again", "Off for now" }

local function add(list, texts, width)
  if type(texts) == "string" then texts = { texts } end
  for _, text in ipairs(texts or {}) do
    for _, line in ipairs(util.wrap(text, width)) do list[#list + 1] = line end
  end
  return list
end

-- The answers in one line, the knob's choice marked; closer together if they must be
local function choices(words, at, width)
  local out = {}
  for i, word in ipairs(words) do out[i] = (i == at and ">" or " ") .. word end
  local line = table.concat(out, " ")
  return #line <= width and line or table.concat(out)
end

-- How to answer a question with what there is: the line, or the two, under it
local function answers(say, words, width)
  local y, n, d = words[1], words[2], words[3]
  if say.knob then return { choices(words, say.at, width) } end
  if say.button then
    local presses = ("1x %s 2x %s"):format(y, n)
    if #presses > width then return { "1x " .. y, "2x " .. n, "Hold: " .. d } end
    return { presses, "Hold: " .. d }
  end
  if say.midi then return { "C, C, C: " .. y, ("D: %s E: %s"):format(n, d) } end
  if say.keyboard then return { ("Y=%s N=%s"):format(y, n), "D=" .. d } end
  if say.pad then return { ("A=%s B=%s"):format(y, n) } end
  return { "Look, and wait" }
end

-- Lines above and below, on a display of so many rows: what does not fit below them
-- goes on in the next frame
local function frame(menu, param, value, rest, rows, ms)
  local extra = {}
  for i = 1, rows - 2 do extra[i] = rest[i] and " " .. rest[i] or "" end
  return { menu, param, value, extra = extra, ms = ms }
end

function M.frames(v, say, columns, rows)
  local width = math.max(columns - 1, 1)        -- (of either line: the first one's last column may be the MIDI mark's)
  local out = {}
  if v.note then
    local n = v.note
    local brief = n.brief or walk.States[n.state].small
    if type(brief) == "table" then return { frame("", brief[1], brief[2], {}, rows) } end
    return { frame("", v.small, brief, {}, rows) }
  end

  if not v.asks then
    local lines = add({}, v.brief, width)
    local first = #lines
    add(lines, v.hints, width)
    if say.hold then add(lines, "Skip: hold " .. (say.hold == "knob" and "knob" or "btn"), width) end
    if v.optional and not say.hold then add(lines, "None? Wait", width) end
    local at = ("%d/%d"):format(v.n, v.count)
    if #at + 1 + #v.small > width then at = tostring(v.n) end
    if rows > 2 then
      local size = rows - 2
      for from = 2, math.max(#lines, 2), size do
        out[#out + 1] = frame(v.small, at, lines[1], { unpack(lines, from, from + size - 1) }, rows, M.FirstMs)
      end
      return out
    end
    if rows < 2 then add(out, v.small, width) for i, l in ipairs(out) do out[i] = frame("", "", l, {}, rows, M.PageMs) end end
    for i, line in ipairs(lines) do out[#out + 1] = frame(v.small, at, line, {}, rows, i <= first and M.FirstMs or M.PageMs) end
    return out
  end

  local words = v.words or M.Words
  local above, below = {}, answers(say, words, width)
  if say.knob and say.moved then                -- (what the choice is; with no switch, it is taken by itself)
    add(above, (v.means or M.Means)[say.at], width)
    if not say.switch then add(above, "Wait to take it", width) end
  else
    add(above, v.brief, width)
    if say.knob then add(above, say.switch and "Turn, and press" or "Turn, then wait", width) end
  end
  if rows > 2 then
    local rest, size = { unpack(above, 2) }, rows - 2
    for i = 2, #below do rest[#rest + 1] = below[i] end
    for from = 1, math.max(#rest, 1), size do
      out[#out + 1] = frame("", above[1], below[1], { unpack(rest, from, from + size - 1) }, rows, M.FirstMs)
    end
    return out
  end
  if rows < 2 then
    for _, l in ipairs(above) do out[#out + 1] = frame("", "", l, {}, rows, M.PageMs) end
    for _, l in ipairs(below) do out[#out + 1] = frame("", "", l, {}, rows, M.FirstMs) end
    return out
  end
  local both = #above                           -- (the lines below may be more, or fewer)
  while both % #below ~= 0 do both = both + #above end
  for i = 1, both do
    out[i] = frame("", above[(i - 1) % #above + 1], below[(i - 1) % #below + 1], {}, rows, #below > 1 and M.PageMs or i == 1 and M.FirstMs or M.PageMs)
  end
  return out
end

return M
