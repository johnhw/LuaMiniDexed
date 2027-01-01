-- display.lua: what is shown on the display.
--
-- The display drivers stay in C++; md_lcd_write() sends them bytes, with
-- the escape sequences of Circle's character devices (CCharDevice):
--
--   ESC [ H        cursor home         ESC [ J    clear the screen
--   ESC [ K        clear to line end   ESC [ ? 25 l   cursor off
--   ESC d +        autopage mode
--
-- The menus write two lines (M.write), each cut and padded to the width:
--
--   +----------------+
--   |PARAM       MENU|
--   |[<]VALUE     [>]|
--   +----------------+
--
-- Which display, and its pins, address and look, are the settings' (display.type
-- and the section of that name). M.open starts it, in place of the one
-- open; the boot does (M.boot), and a change of those settings,
-- M.ReopenMs after the last of them (they come one by one: a type, then its
-- pins). While it starts the main loop waits, an ST7789 0.6 s:
--   display.open(cfg)       true, or nil and why not (then there is none)
--   display.answers(cfg)    whether cfg's display is there, asked over I2C: true, or
--                           false, and its address (and the error); nil and why if
--                           it cannot be asked
-- A full reset starts it again too: it may have lost its power. One on I2C that did
-- not take all it was sent (a loose lead, slow to start) is started again, and all of
-- it written, once it answers: looked at every M.RetryMs.
--
-- The display's size is the display.columns and display.rows settings,
-- taken at the first use:
--   display.columns(), display.rows()   its size in characters
--   display.set_size(columns, rows)     another size (a test's; nil: the
--                                       settings' again)
--
-- With one row, it shows the second of the menus' two lines, the value.
-- More rows (the display.rows setting: a 4-line HD44780, an SSD1306 of 64
-- pixels): the menus use the first two; scripts fill the rest, or change
-- any, with the display.draw hook (hooks.lua):
--
--   hooks.on("display.draw", function(rows, columns)
--     rows[3] = ("Voices %d"):format(...)    -- cut or padded to columns
--   end)
--   display.redraw()           draws the screen again (the hook runs)
--
-- A character display is slow (an HD44780 on I2C took about 2 ms a
-- character before circle-hd44780-fast.diff, about 0.2 ms in a run since,
-- by its timings; the notes wait while the main loop writes it), so
-- M.write sends only the characters that changed since the last write,
-- and C++ sends the display at most md_lcd_chunk_set bytes per main-loop
-- pass (M.Chunk). While the display is still behind, a new write
-- waits: only the latest one is sent (M.flush, every main-loop pass).
--   M.Diff = false             always send the whole screen
--   M.Join = 2                 unchanged characters a run of changed ones
--                              may take in rather than move the cursor: a
--                              move is 6-7 bytes of M.Chunk; on the display,
--                              an HD44780 sends it as one byte, as it does
--                              a character, and the others for nothing
--   M.Coalesce = false         send every write, even if the display is
--                              behind (the tests: then what is sent does
--                              not depend on timing)
--   display.chunk()            bytes per pass; display.set_chunk(n)
--   M.Chunk = { hd44780 = 8 }  the bytes per pass set at the boot, by
--                              display.type; M.ChunkOther for the rest
-- Anything else written to the display (M.raw, md_lcd_write, C++) makes
-- the next write send the whole screen.
--
-- A message and a welcome (menu.lua's, the display.welcome setting) are
-- layers over the writes, which go on underneath: when they
-- end, the last write shows. The welcome is over the message.
--   display.message(menu, param, value, ms [, passive])   a message for ms, laid out as a
--                             write (scripts have menu.message, its ms optional).
--                             passive: a menu key ends it and acts as well
--   display.dismiss()         it ends now: true if one showed
--   display.message_text()    its three lines while it shows, and whether it is passive; or nil
--   display.shown_text()      the three lines shown: the message's, else the last write's
--   display.tick()            the message's end, when it is due (menu.tick)
-- The hook menu.shown runs as a message comes and goes, as after a write of the menus'.
--   display.welcome(lines)    shows lines (a list of strings), each centred
--                             on the columns, the block on the rows; nil:
--                             the welcome ends
--   display.welcome_lines()   the lines shown, or nil
--   display.centred(lines, columns, rows)   the rows of a screen columns
--                             by rows that show lines so (strings padded
--                             to the columns; a view of the menus uses it)
--
-- The MIDI activity mark (the display.midi_activity setting, mirrored as
-- M.midi_activity; display.configure(cfg) applies it): the last column of
-- line 1, or the space before the title where the texts need that column, shows M.ActivityNote after a note and M.ActivityCC after a CC
-- (midi.lua calls M.activity), for M.ActivityTime ms.

local ffi = require "ffi"
local native = require "native"
local fault = require "fault"
local trace = require "trace"
local config = require "config"
local sched = require("sched").own           -- (its clock)
local hooks = require "hooks"
local i2c = require "i2c"
local log = require("util").logger("display")
local shortly = require "shortly"

local M = {}

-- (buildinfo is made at build time: tools/buildinfo.py; its stamp is the
-- version, or the commit's date and hash)
local built, buildinfo = pcall(require, "buildinfo")
M.BootText = "LuaMiniDexed\n" .. (built and buildinfo.stamp ~= "" and buildinfo.stamp or "Loading...")

local ESC = "\27"

local size = nil                -- { columns, rows }, taken at the first use

function M.set_size(columns, rows)
  size = columns and { columns, rows or M.rows() } or nil
end

local function get_size()
  if not size then
    local cfg = config.current
    size = cfg and { cfg.display.columns, cfg.display.rows } or config.Displays.none.size()
  end
  return size
end
function M.columns() return get_size()[1] end
function M.rows() return get_size()[2] end

-- Bytes straight to the display
function M.raw(bytes)
  native.md_lcd_write(bytes, #bytes)
end

M.Diff = true
M.Join = 2
M.Coalesce = true

M.midi_activity = false
M.ActivityNote, M.ActivityCC = "*", "~"
M.ActivityTime = 150            -- ms
local mark, mark_until = " ", 0
local last = nil                -- the last write's arguments
local over = nil                -- the message's, while it shows (M.message), its time (its end) and passive
local welcome = nil             -- the welcome's lines while it shows (M.welcome)
local fit                       -- (below)

function M.chunk() return native.md_lcd_chunk_get() end
function M.set_chunk(n) native.md_lcd_chunk_set(n) end

M.Chunk = { hd44780 = 8 }       -- (an I2C one's characters take 0.2-0.3 ms each)
M.ChunkOther = 100

-- A title that says which TG or part it is ("TG16", "OP1", "TG2 OP1", and marked: "M:TG16"). One of another look ("TG3 Drum 8",
-- "Envelope") is known by what M.part makes of it, which goes with the write
function M.is_part(title) return title:find("^%u?:?%u%u+%d+$") ~= nil or title:find("^%u?:?TG%d+ %u+%d+$") ~= nil end
-- A part's title, for a write: its forms, the longest first, of which line 1 has the first that leaves the item's name whole, and tg.
-- tg: nil where there is one TG alone. name: "Drum 8", "Envelope"; short: "D8", "Env", if it has one.
-- The TG goes last, and only where the part has a number of its own
function M.part(tg, name, short)
  local forms, tight = {}, name:gsub(" (%d+)$", "%1")
  local function add(form) if form ~= forms[#forms] then forms[#forms + 1] = form end end
  for _, where in ipairs { tg and "TG" .. tg .. " " or "", "" } do
    if where ~= "" or #forms == 0 or name:find("%d$") then
      add(where .. name)
      add(where .. tight)
      if short then add(where .. short) end
    end
  end
  if tg and not name:find("%d$") then add("TG" .. tg) end
  return { tg = tg, forms = forms }
end
local function forms_of(title, part)
  if part then return part.forms end
  if not M.is_part(title) then return nil end
  local alone = title:gsub("TG%d+ (.)", "%1")
  return alone ~= title and { title, alone } or { title }
end
-- A part's title with the letter of a state before it ("M:TG16"); nil if the title is no part's
local function lettered(letter, title, part)
  local forms = forms_of(title, part)
  if not forms then return nil end
  local out = {}
  for i, form in ipairs(forms) do out[i] = letter .. ":" .. form end
  return out[1], { tg = part and part.tg or tonumber(title:match("TG(%d+)")), forms = out }
end
-- The mark of a state ("Learn") in the title's place; a part's stays, with the mark's letter before it: the title, and its part
function M.marked(mark, title, part)
  local marked, its = lettered(mark:sub(1, 1), title, part)
  if not marked then return mark end
  return marked, its
end

-- The two lines of a write on a display of COLUMNS columns, and what
-- follows them. Each line is cut to the width, the first padded. What PARAM says
-- counts more than MENU, the title, which is cut, or left out, where there is no room for both; but
-- for a title that says which TG or part it is (PART: M.part's): a shorter form of it, and then PARAM is cut. VALUE is
-- cut to fit between the arrows. It may end in
-- escape sequences (from ESC on: the tail, not cut or counted).
function M.lines(columns, menu, param, value, down, up, part)
  local marked = M.midi_activity and columns > 1
  -- (the activity mark has the last column; if the texts need that, the space between them)
  local function room() return #param + #menu + (#param > 0 and #menu > 0 and 1 or 0) end
  local w = marked and room() < columns and columns - 1 or columns
  if room() > w then
    local forms = forms_of(menu, part)
    for _, form in ipairs(forms or {}) do
      menu = form
      if room() <= w then break end
    end
    if room() > w and not forms then
      menu = menu:sub(1, math.max(w - #param - 1, 0))
      if #param > 0 and #menu < 3 then menu = "" end
    end
    param = param:sub(1, math.max(w - #menu - (#menu > 0 and 1 or 0), 0))
    menu = menu:sub(1, w)
  end
  local gap = (" "):rep(w - #param - #menu)
  if marked and w == columns and #gap > 0 and #menu > 0 then gap = gap:sub(2) .. mark end
  local line1 = param .. gap .. menu
  if w < columns then line1 = line1 .. mark end

  local esc = value:find(ESC, 1, true)
  local tail = esc and value:sub(esc) or ""
  if esc then value = value:sub(1, esc - 1) end
  local line = (down and "<" or " ") .. value
  if up then
    line = line:sub(1, math.max(columns - 1, 0))
    line = line .. (" "):rep(columns - #line - 1) .. ">"
  end
  line = line:sub(1, columns)
  return line1, line, tail
end

-- The bytes for the whole two-line write; the second line is placed with a
-- cursor move
function M.format(columns, menu, param, value, down, up)
  return M.format_rows(columns, M.lines(columns, menu, param, value, down, up))
end

-- The bytes for a whole write of lines (M.lines' results), then rows 3 on
-- (extra: their texts, as wide as the display), each placed with a cursor
-- move; line 2 last, so that the tail follows it. line1 nil: a display of one
-- row, line.
function M.format_rows(columns, line1, line, tail, extra)
  local clear = #line < columns and ESC .. "[K" or ""
  if not line1 then return ESC .. "[H" .. ESC .. "[?25l" .. line .. clear .. tail end
  local more = {}
  for i, text in ipairs(extra or {}) do
    more[i] = ("%s[%d;1H%s"):format(ESC, i + 2, text)
  end
  return ESC .. "[H" .. ESC .. "[?25l" .. line1 .. table.concat(more) ..
         ESC .. "[2;1H" .. line .. clear .. tail
end

-- What the display shows after a write (for M.update): the lines as wide
-- as the display, the tail, and the cursor's place after line 2 as a whole
-- write leaves it (the tail may move the cursor from there)
function M.screen(columns, line1, line2, tail, extra)
  local row, col = line1 and 2 or 1, #line2 + 1
  if col > columns then row, col = 1, 1 end     -- wrapped (autopage)
  local rows = { line1 }                        -- (nil: one row, line2)
  rows[#rows + 1] = line2 .. (" "):rep(columns - #line2)
  for _, text in ipairs(extra or {}) do rows[#rows + 1] = text end
  return { columns = columns, rows = rows,
     tail = tail, after = ("%s[%d;%dH"):format(ESC, row, col) }
end

-- The bytes that turn screen OLD into screen NEW (M.screen), or nil if
-- only a whole write will do (no OLD, another width, control characters, which
-- the display interprets). Runs of changed characters are sent with a
-- cursor move each; runs M.Join characters or less apart are joined. The
-- tail is sent again after any change, from where a whole write leaves
-- the cursor (the tail may move it, or turn it on: then it is turned off
-- first).
function M.update(old, new)
  if not old or old.columns ~= new.columns or #old.rows ~= #new.rows then return nil end
  local out = {}
  for row = 1, #new.rows do
    local a, b = old.rows[row], new.rows[row]
    if b:find("[%z\1-\31]") then return nil end
    if a ~= b then
      local i = 1
      while i <= #b do
        if a:byte(i) ~= b:byte(i) then
          local j, last = i, i
          local reach = M.Join + 1
          while j <= #b and j - last <= reach do
            if a:byte(j) ~= b:byte(j) then last = j end
            j = j + 1
          end
          out[#out + 1] = ("%s[%d;%dH%s"):format(ESC, row, i, b:sub(i, last))
          i = last + 1
        else
          i = i + 1
        end
      end
    end
  end
  if #out == 0 and new.tail == old.tail then return "" end
  local off = old.tail ~= "" and ESC .. "[?25l" or ""
  local after = new.tail ~= "" and new.after or ""
  return off .. table.concat(out) .. after .. new.tail
end

local shown = nil       -- what the display shows (M.update), nil: not known
local pending = nil     -- the latest write, not sent yet
local writes = -1       -- md_lcd_writes() after our last write

local show                      -- (below)
local function rewrite()        -- (the top layer again)
  local w = over or last
  if w then show(w) end
end

-- Written again: the title's mark (M.mark_title) is another
function M.refresh() rewrite() end
M.mark = nil                    -- fn(tg) -> the word and the letter of a TG's state, tg nil: of any; or nil (mutesolo.lua)

-- A MIDI message arrived ("note" or "cc"): the mark shows it
function M.activity(kind)
  if not M.midi_activity then return end
  mark_until = sched.now() + M.ActivityTime * 1000
  local m = kind == "note" and M.ActivityNote or M.ActivityCC
  if m ~= mark then
    mark = m
    rewrite()
  end
end

-- Sends the latest write, unless the display is still behind
local muted = 0                 -- (md_mute_get's, as last shown)
function M.flush()
  if native.md_mute_get() ~= muted then
    muted = native.md_mute_get()
    rewrite()
  end
  if mark ~= " " and sched.now() >= mark_until then
    mark = " "
    rewrite()
  end
  if not pending or (M.Coalesce and native.md_lcd_queued() > 0) then return end
  local new = pending
  pending = nil
  local bytes = M.Diff and native.md_lcd_writes() == writes and M.update(shown, new)
  if not bytes then
    bytes = new.full
  end
  if bytes ~= "" then M.raw(bytes) end
  writes = native.md_lcd_writes()
  local controls = table.concat(new.rows):find("[%z\1-\31]")
  shown = not controls and new or nil
end

-- A row's text as a string cut to the display's width, and padded to it if
-- pad (line 2 is not: a whole write clears the rest of it)
function fit(text, columns, pad)
  text = tostring(text or ""):sub(1, columns)
  return pad and text .. (" "):rep(columns - #text) or text
end

-- For the trace: control characters, bytes above 126, \ and | as \xNN
local function escape(text)
  return (text:gsub("[%z\1-\31\127-\255\\|]", function(c)
    return ("\\x%02X"):format(c:byte())
  end))
end

-- The screen as these rows, sent (M.flush)
local function send(columns, line1, line2, tail, extra)
  pending = M.screen(columns, line1, line2, tail, extra)
  pending.full = M.format_rows(columns, line1, line2, tail, extra)
  M.flush()
end

-- Line 1 with the mark of a state: the output's mute ("MUTED", X), a TG's (M.mark: M, S). A part's title has the letter
-- before it ("M:TG3"), and only of its own TG. Another title gives way to the word, or the letter where there is no room for it; but
-- one that is the item's own name (no param) stays, with the mark beside it
function M.stated(menu, param, part)
  local out = muted == 1
  if forms_of(menu, part) then
    local tg = part and part.tg or not part and tonumber(menu:match("TG(%d+)")) or nil
    local _, letter
    if out then letter = "X" elseif tg and M.mark then _, letter = M.mark(tg) end
    if not letter then return menu, param, part end
    menu, part = lettered(letter, menu, part)
    return menu, param, part
  end
  local word, letter
  if out then word, letter = "MUTED", "X" elseif M.mark then word, letter = M.mark() end
  if not word then return menu, param, part end
  if param == "" then param = menu end
  local left = M.columns() - #param - 1
  return #word <= left and word or #letter <= left and letter or "", param, part
end

-- Shows w, a write's arguments (under the welcome: only traced)
function show(w)
  local menu, param, value, down, up, part = w[1], w[2], w[3], w[4], w[5], w.part
  if w.short then value = w.short end
  if trace.enabled("lcd") then
    trace.write("lcd", "%s|%s|%s|%s%s", escape(menu), escape(param),
          escape(value), down and "<" or " ", up and ">" or " ")
  end
  if welcome then return end            -- (shown when it ends)
  -- (as long as it lasts, in the place of the menu's title: else a box that is silent looks like any other)
  if w == last and not param:find("%?$") then   -- (a question has the line)
    menu, param, part = M.stated(menu, param, part)
  end
  local columns = M.columns()
  local line1, line2, tail = M.lines(columns, menu, param, value, down, up, part)
  local extra = nil
  local nrows = M.rows()
  local hooked = hooks.lists["display.draw"]
  if nrows < 2 then
    local rows = { line2 }
    if hooked then hooks.run("display.draw", rows, columns) end
    line1, line2 = nil, fit(rows[1], columns, false)
  elseif hooked or nrows > 2 then       -- (rows 3 on: blank if no hook fills them)
    local rows = { line1, line2 }
    for r = 3, nrows do rows[r] = "" end
    if hooked then hooks.run("display.draw", rows, columns) end
    line1 = fit(rows[1], columns, true)
    line2 = fit(rows[2], columns, false)
    extra = {}
    for r = 3, nrows do extra[r - 2] = fit(rows[r], columns, true) end
    if hooked and trace.enabled("lcd") then
      for r = 1, nrows do
        local text = r == 1 and line1 or r == 2 and line2 or extra[r - 2]
        trace.write("lcd", "row %d|%s", r, escape(text))
      end
    end
  end
  send(columns, line1, line2, tail, extra)
end

-- part: the title's (M.part), if it is one
function M.write(menu, param, value, down, up, part)
  last = { menu, param, value, down, up, part = part }
  if not over then show(last) end
end

local Nothing = { "", "", "" }
function M.shown_text()
  local w = over or last or Nothing
  return w[1], w[2], w[3]
end

local function set_over(w)
  over = w
  rewrite()
  hooks.run("menu.shown", M.shown_text())
end

-- The structured value behind an external edit, only while its message is up.
function M.edit() return over and over.edit end

local said_cut = {}             -- [reason] = true: in the log once
function M.message(menu, param, value, ms, passive, edit, part)
  local short, cut                      -- (a reason, in the words that there is room for; message_text has all of it)
  if not edit and type(value) == "string" and not value:find(ESC, 1, true) then
    short, cut = shortly.say(value, M.columns() - 1)
    if cut and param:find("^Not ") and not said_cut[value] then       -- (a name may be cut: that is no reason)
      said_cut[value] = true
      log("cut: %s", value)
    end
  end
  set_over { menu, param, value, short = short, time = sched.now() + ms * 1000, passive = passive, edit = edit, part = part }
end

function M.dismiss()
  if not over then return false end
  set_over(nil)
  return true
end

function M.message_text()
  if over then return over[1], over[2], over[3], over.passive end
end

function M.tick()
  if over and sched.now() >= over.time then M.dismiss() end
end

-- Draws the screen again: the last write, the display.draw hook run anew
function M.redraw()
  rewrite()
end

function M.centred(lines, columns, nrows)
  local rows = {}
  local top = math.max(math.floor((nrows - #lines) / 2), 0)
  for r = 1, nrows do
    local text = (lines[r - top] or ""):sub(1, columns)
    rows[r] = fit((" "):rep(math.floor((columns - #text) / 2)) .. text, columns, true)
  end
  return rows
end

function M.welcome(lines)
  welcome = lines
  if trace.enabled("lcd") then
    trace.write("lcd", "welcome|%s", lines and escape(table.concat(lines, "|")) or "end")
  end
  if not lines then
    rewrite()
    return
  end
  local columns, nrows = M.columns(), M.rows()
  local rows = M.centred(lines, columns, nrows)
  if nrows < 2 then
    send(columns, nil, rows[1], "")
  else
    send(columns, rows[1], rows[2], "", { unpack(rows, 3) })
  end
end

function M.welcome_lines() return welcome end

-- The display settings applied at once (again when they change: config.set)
function M.configure(cfg)
  M.midi_activity = cfg.display.midi_activity
end
config.on_change({ "display.midi_activity" }, M.configure)

---------------------------------------------------------------------------
-- Which display

M.MinSpiKhz = 1000              -- an ST7789's clock at least

-- How a display's settings fill in what md_display_open takes (luaapi.h's
-- md_display_spec, all 0: no such pin), by display.type
M.Specs = {
  hd44780 = function(spec, cfg)
    local h = cfg.hd44780
    spec.kind = ffi.C.MD_DISPLAY_HD44780
    spec.i2c_address = h.i2c_address or 0
    if h.i2c_address then return end
    spec.data = { h.pin_data4, h.pin_data5, h.pin_data6, h.pin_data7 }
    spec.enable, spec.register_select = h.pin_enable, h.pin_register_select
    spec.read_write = h.pin_read_write or 0
  end,
  ssd1306 = function(spec, cfg)
    local d = cfg.ssd1306
    spec.kind = ffi.C.MD_DISPLAY_SSD1306
    spec.i2c_address, spec.width, spec.height = d.i2c_address, d.width, d.height
    spec.rotate, spec.mirror = d.rotate and 1 or 0, d.mirror and 1 or 0
    spec.sh1106 = d.controller == "sh1106" and 1 or 0
  end,
  st7789 = function(spec, cfg)
    local d = cfg.st7789
    spec.kind = ffi.C.MD_DISPLAY_ST7789
    spec.dc, spec.reset, spec.backlight = d.data or 0, d.reset or 0, d.backlight or 0
    spec.select, spec.rotation, spec.small_font = d.select, d.rotation, d.small_font and 1 or 0
    spec.width, spec.height = d.width, d.height
    -- (its start clears the screen three times, 115 KB each at 240x240: at 100 kHz
    -- the watchdog restarted the Pi in it, at every boot)
    spec.spi_mode, spec.spi_khz = cfg.spi.mode, math.max(cfg.spi.clock_khz, M.MinSpiKhz)
  end,
}

-- Why md_display_open did not start one
local Refusals = {
  [-1] = "not found",
  [-2] = "there is no SPI bus yet: it needs a reboot (spi.bus)",
  [-3] = "a pin, address or size is not set, or not valid",
  [-4] = "one of its pins is the reset button's or the fault LED's until a restart",
}

M.ReopenMs = 500
M.RetryMs = 2000

-- An output on the I2S DAC's pins ends its sound until a restart, and one that is
-- shorted (pinguard.lua) harms the Pi: the pin of cfg's display that is one of
-- them, and why it cannot be used, or nil
local function bad_pin(cfg)
  local i2s = {}
  if cfg.sound.device == "i2s" then
    for _, pin in ipairs(config.HardwarePins.i2s) do i2s[pin] = "the I2S DAC's" end
  end
  for _, p in ipairs(config.display_pins(cfg)) do
    for _, pin in pairs(p[2]) do
      local why = i2s[pin] or config.pins_bad[pin]
      if why then return pin, why end
    end
  end
end

function M.open(cfg)
  local kind, spec = cfg.display.type, nil
  local fill, pin, why = M.Specs[kind], bad_pin(cfg)
  if pin then
    native.md_display_open(nil)
    return nil, ("%s: pin %d is %s"):format(kind, pin, why)
  end
  if fill then
    spec = ffi.new("md_display_spec")
    spec.columns, spec.rows = cfg.display.columns, cfg.display.rows
    fill(spec, cfg)
  end
  local result = native.md_display_open(spec)   -- (no spec: none)
  size, shown, pending = nil, nil, nil
  if result < 0 then return nil, ("%s: %s"):format(kind, Refusals[result] or result) end
  M.set_chunk(M.Chunk[kind] or M.ChunkOther)
  M.raw(ESC .. "[H" .. ESC .. "[J")             -- cursor home, clear the screen
  M.raw(ESC .. "[?25l" .. ESC .. "d+")          -- cursor off, autopage mode
  return true
end

-- How each is asked (its I2C address, and what to do there), or nil and why not
local Ask = {
  none = function() return nil, "none set up" end,
  ssd1306 = function(cfg)       -- a NOP command (0xE3, after its control byte): changes nothing
    return cfg.ssd1306.i2c_address, function(a) return i2c.write(a, { 0x80, 0xE3 }) end
  end,
  hd44780 = function(cfg)       -- the backpack's port read (a write would change its pins: the LCD's)
    if not cfg.hd44780.i2c_address then return nil, "on GPIO pins: not readable" end
    return cfg.hd44780.i2c_address, function(a) return i2c.read(a, 1) end
  end,
  st7789 = function() return nil, "on SPI: not readable" end,
}

function M.answers(cfg)
  local address, ask = Ask[cfg.display.type](cfg)
  if not address then return nil, ask end
  local ok, err = ask(address)
  if ok == nil then return false, ("I2C 0x%02X: %s"):format(address, err) end
  return true, ("I2C 0x%02X"):format(address)
end

local function open_or_warn(cfg, booting)
  local ok, why = M.open(cfg)
  if not ok then
    fault.warn("display", why .. ": no display")
    return false
  end
  -- (the drivers do not look. It is written to all the same: it may be slow to start)
  local there, address = M.answers(cfg)
  if there == false then
    -- (at boot no problem: a card set up for a display is used without one too)
    local text = ("%s does not answer (%s)"):format(cfg.display.type, address)
    if booting then log("%s", text) else fault.warn("display", text) end
  end
  return true
end

-- The boot screen, from C++ (CUserInterface::Initialize) as soon as there can
-- be a display, before main.start()
local started = false
function M.boot()
  started = true
  if open_or_warn(config.current or config.resolve({}), true) then M.raw(M.BootText) end
end

-- After a full reset the display of the settings as they are now, started again: main.lua
function M.start(cfg)
  if not started then open_or_warn(cfg, true) end
  started = true
end

-- What was shown, on the display just opened
local function write_again()
  if welcome then M.welcome(welcome) else rewrite() end         -- (or a message is over the menus)
end

local reopening = nil
local function reopen()
  reopening = nil
  local wanted = config.asked("display.type")
  if config.current.display.type ~= wanted then         -- (an ST7789 without its D/C pin)
    fault.warn("display", wanted .. ": a pin is not set: no display")
  end
  if not open_or_warn(config.current) then return end
  write_again()                 -- (the menus write anew if it is of another width: menu.tick)
end
config.on_change({ "display.type", "display.columns", "display.rows", "hd44780", "ssd1306", "st7789" }, function()
  if reopening then reopening:cancel() end
  reopening = sched.after(M.ReopenMs, reopen)
end)

-- The display lost something it was sent: started again once it answers
sched.every(M.RetryMs, function()
  local cfg = config.current
  if reopening or native.md_lcd_failed() == 0 or not M.answers(cfg) then return end
  if M.open(cfg) then
    log("%s: started again (it had not taken all it was sent)", cfg.display.type)
    write_again()
  end
end)

return M
