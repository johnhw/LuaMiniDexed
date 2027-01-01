-- Test of display.format. Run with the console command "test display".
--
-- Formats generated writes: menu, parameter and value strings of lengths
-- from empty to longer than the display (with control and high bytes), both
-- arrow settings, and widths of 1 to 40 columns. Each write is checked: the
-- first line exactly as wide as the display, the second placed by a cursor
-- move and no wider, the arrows at the ends. The hash covers the bytes.

local display = require "display"
local hash = require "tests.hash"

local M = {}

-- A small LCG, so the cases are the same every run
local function rng(seed)
  local s = seed
  return function()
    s = (s * 1103515245 + 12345) % 2147483648
    return s / 2147483648
  end
end

-- Mostly printable, sometimes any byte but 0 (C strings end there)
local function text(rnd, columns)
  local len = math.floor(rnd() * (columns * 1.5 + 3))
  local t = {}
  for i = 1, len do
    local c
    if rnd() < 0.9 then c = 32 + math.floor(rnd() * 95)
    else c = 1 + math.floor(rnd() * 255) end
    t[i] = string.char(c)
  end
  return table.concat(t)
end

local ESC = "\27"
local Head, Line2 = ESC .. "[H" .. ESC .. "[?25l", ESC .. "[2;1H"

-- What is wrong with a write, or nil
local function problem(out, columns, menu, value, down, up)
  if out:sub(1, #Head) ~= Head then return "no home" end
  local line1 = out:sub(#Head + 1, #Head + columns)
  if #line1 ~= columns then return "line 1 short" end
  if #menu <= columns and display.is_part(menu) and line1:sub(columns - #menu + 1) ~= menu then
    return "menu not at the right"
  end
  local rest = out:sub(#Head + columns + 1)
  if rest:sub(1, #Line2) ~= Line2 then return "no line 2 move" end
  rest = rest:sub(#Line2 + 1)
  local line2 = rest:match("^[^\27]*")
  if #line2 > columns then return "line 2 too long" end
  -- (one column has room for one arrow: ">")
  if down and not (up and columns < 2) and line2:sub(1, 1) ~= "<" then return "no <" end
  if up then
    if #line2 ~= columns or line2:sub(-1) ~= ">" then return "no >" end
  end
  return nil
end

function M.run(log)
  local volume = assert(require("menu").target_value("tg1.volume"))
  assert(volume.value == require("synth").get(1, "volume"))
  local h = hash.new()
  local rnd = rng(1)
  local cases, failed = 0, 0
  for columns = 1, 40 do
    for _ = 1, 500 do
      local menu, param, value = text(rnd, columns), text(rnd, columns), text(rnd, columns)
      local down, up = rnd() < 0.5, rnd() < 0.5
      local out = display.format(columns, menu, param, value, down, up)
      local p = problem(out, columns, menu, value, down, up)
      if p then
        failed = failed + 1
        if failed <= 10 then
          log(("FAILED %d columns: %s"):format(columns, p))
        end
      end
      h:add(out)
      cases = cases + 1
    end
  end
  log(("%d cases, %d failed"):format(cases, failed))

  -- Where there is no room for both: the text before the title, but the TG's number whole; the MIDI mark in
  -- the last column, or between the two if they need that
  local activity = display.midi_activity
  for _, c in ipairs {
    { true, "TG1", "001:001", "001:001     TG1 " },
    { true, "TG16", "Osc Key Sync", "Osc Key Syn TG16" },
    { true, "TG1", "Osc Key Sync", "Osc Key Sync TG1" },
    { false, "TG1", "Osc Key Sync", "Osc Key Sync TG1" },
    { true, "Use at start", "Saved", "Saved Use at sta" },
    { true, "Dattorro", "In diffusion 1", "In diffusion 1  " },
    { true, "", "Sixteen columns.", "Sixteen columns." },
    { true, "Dattorro", "Low cut", "Low cut Dattorro" },
    { false, "Save", "Now: First Light", "Now: First Light" },
    { false, display.marked("MUTED", "TG16"), "Osc Key Sync", "Osc Key S M:TG16" },
    { false, display.marked("Learn", "OP1"), "Output Level", "Output Lev L:OP1" },
    { false, display.marked("MUTED", "Effects"), "Tone", "Tone       MUTED" },
  } do
    display.midi_activity = c[1]
    local got = display.lines(16, c[2], c[3], "", false, false)
    if got ~= c[4] then failed = failed + 1 log(("FAILED %s, %s: %q"):format(c[2], c[3], got)) end
  end
  display.midi_activity = activity
  for _, c in ipairs {          -- a part's title: whole, shorter, without the TG if it has a number, and then the name is cut
    { "Coarse", 3, "Osc 1", "O1", "Coarse TG3 Osc 1" }, { "Waveform", 3, "Osc 1", "O1", "Waveform  TG3 O1" }, { "Depth", 12, "Route 1", "R1", "Depth    TG12 R1" },
    { "Strike Rate", 3, "Drum 8", "D8", "Strike Rate   D8" }, { "Strike Rate One", 3, "Drum 8", "D8", "Strike Rate O D8" }, { "L Key Depth", 3, "Envelope", "Env", "L Key Depth  TG3" },
    { "Rate 1", 3, "Envelope", "Env", "Rate 1   TG3 Env" }, { "Output Level", nil, "Envelope", "Env", "Output Level Env" }, { "Rate", 2, "LFO 2", nil, "Rate   TG2 LFO 2" },
  } do
    local part = display.part(c[2], c[3], c[4])
    local got = display.lines(16, part.forms[1], c[1], "", false, false, part)
    if got ~= c[5] then failed = failed + 1 log(("FAILED %s, %s: %q"):format(part.forms[1], c[1], got)) end
  end

  local ok = M.run_update(log, h)
  log("hash " .. h:hex())
  return failed == 0 and ok
end

-- A model of Circle's CCharDevice (addon/display/chardevice.cpp), in the
-- autopage mode display.boot sets: what a display shows after some bytes
local function screen(columns, rows)
  local sc = { x = 0, y = 0, cursor = false, cells = {} }
  for y = 0, rows - 1 do
    sc.cells[y] = {}
    for x = 0, columns - 1 do sc.cells[y][x] = " " end
  end
  function sc.feed(bytes)
    local i = 1
    while i <= #bytes do
      local c = bytes:sub(i, i)
      if c == ESC then
        local seq = bytes:match("^%[[%d;?]*%a", i + 1)
        i = i + 1 + #seq
        local r, col = seq:match("^%[(%d+);(%d+)H$")
        if seq == "[H" then
          sc.x, sc.y = 0, 0
        elseif r then
          r, col = tonumber(r) - 1, tonumber(col) - 1
          if r < rows and col < columns then sc.x, sc.y = col, r end
        elseif seq == "[K" then
          for x = sc.x, columns - 1 do sc.cells[sc.y][x] = " " end
        elseif seq == "[?25l" then
          sc.cursor = false
        elseif seq == "[?25h" then
          sc.cursor = true
        else
          error("escape sequence not modelled: " .. seq)
        end
      else
        sc.cells[sc.y][sc.x] = c
        sc.x = sc.x + 1
        if sc.x >= columns then -- a new line; autopage
          sc.x, sc.y = 0, sc.y + 1
          if sc.y >= rows then sc.y = 0 end
        end
        i = i + 1
      end
    end
  end
  function sc.state()
    local t = {}
    for y = 0, rows - 1 do t[#t + 1] = table.concat(sc.cells[y], "", 0, columns - 1) end
    if sc.cursor then t[#t + 1] = ("cursor %d,%d"):format(sc.x, sc.y) end
    return table.concat(t, "|")
  end
  return sc
end

-- Printable or high bytes (control characters make display.update give up)
local function printable(rnd, len)
  local t = {}
  for i = 1, len do
    t[i] = string.char(rnd() < 0.95 and 32 + math.floor(rnd() * 95)
           or 128 + math.floor(rnd() * 128))
  end
  return table.concat(t)
end

-- Changes a few characters of S, sometimes its length
local function mutate(rnd, s, columns)
  if rnd() < 0.1 then return printable(rnd, math.floor(rnd() * (columns + 2))) end
  local t = { s:byte(1, -1) }
  for _ = 1, 1 + math.floor(rnd() * 3) do
    if #t > 0 then t[1 + math.floor(rnd() * #t)] = 32 + math.floor(rnd() * 95) end
  end
  return string.char(unpack(t))
end

-- display.update against whole writes: sequences of writes that change a
-- few characters (and the arrows, and a cursor tail as the name editor
-- sends), each applied as a whole write to one model display and as
-- display.update's bytes to another. The two must show the same, cursor
-- included, after every write. Also: control characters give nil.
function M.run_update(log, h)
  local rnd = rng(2)
  local writes, failed, full_bytes, diff_bytes = 0, 0, 0, 0
  for _, columns in ipairs { 1, 2, 3, 8, 16, 20, 40 } do
    local a, b = screen(columns, 2), screen(columns, 2)
    local shown
    local menu, param, value = "TG1", "Voice", "1 E.PIANO 1"
    for _ = 1, 400 do
      local r = rnd()
      if r < 0.2 then menu = mutate(rnd, menu, columns)
      elseif r < 0.4 then param = mutate(rnd, param, columns)
      elseif r < 0.95 then value = mutate(rnd, value, columns) end
      local down, up = rnd() < 0.8, rnd() < 0.8
      local v = value
      if rnd() < 0.2 then
        v = v .. ESC .. "[?25h" .. ESC .. "[2;" .. (2 + math.floor(rnd() * columns)) .. "H"
      end
      local full = display.format(columns, menu, param, v, down, up)
      local l1, l2, tail = display.lines(columns, menu, param, v, down, up)
      local new = display.screen(columns, l1, l2, tail)
      local bytes = display.update(shown, new) or full
      shown = new
      a.feed(full)
      b.feed(bytes)
      full_bytes, diff_bytes = full_bytes + #full, diff_bytes + #bytes
      h:add(bytes)
      writes = writes + 1
      if a.state() ~= b.state() then
        failed = failed + 1
        if failed <= 10 then
          log(("FAILED update, %d columns: [%s] vs [%s]"):format(columns,
            a.state(), b.state()))
        end
      end
    end
  end
  local old = { columns = 4, rows = { "abcd", "efgh" }, tail = "" }
  if display.update(old, { columns = 4, rows = { "ab\ncd", "efgh" }, tail = "" }) ~= nil
     or display.update(old, { columns = 5, rows = { "abcde", "efghi" }, tail = "" }) ~= nil then
    failed = failed + 1
    log("FAILED update: control characters or a new width not refused")
  end
  log(("%d update writes, %d failed; bytes %d whole, %d as updates"):format(writes,
    failed, full_bytes, diff_bytes))
  return failed == 0
end

return M
