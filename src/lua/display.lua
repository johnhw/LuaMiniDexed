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
-- M.columns, if set, overrides the display.columns setting.
--
-- A character display is slow (an HD44780 on I2C takes about 2 ms a
-- character, and the notes wait while the main loop writes it), so
-- M.write sends only the characters that changed since the last write,
-- and C++ sends the display at most md_lcd_chunk() bytes per main-loop
-- pass (8 for the HD44780). While the display is still behind, a new write
-- waits: only the latest one is sent (M.flush, every main-loop pass).
--   M.Diff = false             always send the whole screen
--   M.Coalesce = false         send every write, even if the display is
--                              behind (the tests: then what is sent does
--                              not depend on timing)
--   display.chunk(n)           bytes per pass (returns the previous value)
-- Anything else written to the display (M.raw, md_lcd_write, C++) makes
-- the next write send the whole screen.
--
-- The MIDI activity mark (display.midi_activity, M.Activity): the last
-- column of line 1 shows M.ActivityNote after a note and M.ActivityCC
-- after a CC (midi.lua calls M.activity), for M.ActivityTime us.

local native = require "native"
local trace = require "trace"
local config = require "config"
local sched = require "sched"		-- (its clock: md_clock_us() wraps)

local M = {}

M.BootText = "MiniDexed\nLoading..."
M.columns = nil

local ESC = "\27"

function M.get_columns()
	local cfg = config.current
	return M.columns or (cfg and cfg.display.columns) or 16
end

-- Bytes straight to the display
function M.raw(bytes)
	native.md_lcd_write(bytes, #bytes)
end

M.Diff = true
M.Coalesce = true

M.Activity = false
M.ActivityNote, M.ActivityCC = "*", "~"
M.ActivityTime = 150000
local mark, mark_until = " ", 0
local last = nil		-- the last write's arguments

function M.chunk(n)
	return native.md_lcd_chunk(n or 0)
end

-- The two lines of a write on a display of COLUMNS columns, and what
-- follows them. Each line is cut to the width, the first padded: PARAM is
-- cut before MENU, and VALUE to fit between the arrows. VALUE may end in
-- escape sequences (from ESC on: the tail, not cut or counted).
function M.lines(columns, menu, param, value, down, up)
	menu = menu:sub(1, columns)
	param = param:sub(1, math.max(columns - #menu - (#menu > 0 and 1 or 0), 0))
	local line1 = param .. (" "):rep(columns - #param - #menu) .. menu

	local esc = value:find(ESC, 1, true)
	local tail = esc and value:sub(esc) or ""
	if esc then value = value:sub(1, esc - 1) end
	local line = (down and "<" or " ") .. value
	if up then
		line = line:sub(1, math.max(columns - 1, 0))
		line = line .. (" "):rep(columns - #line - 1) .. ">"
	end
	line = line:sub(1, columns)
	if M.Activity and columns > 1 then
		line1 = line1:sub(1, columns - 1) .. mark
	end
	return line1, line, tail
end

-- The bytes for the whole two-line write; the second line is placed with a
-- cursor move
function M.format(columns, menu, param, value, down, up)
	local line1, line, tail = M.lines(columns, menu, param, value, down, up)
	local clear = #line < columns and ESC .. "[K" or ""
	return ESC .. "[H" .. ESC .. "[?25l" .. line1 .. ESC .. "[2;1H" .. line .. clear .. tail
end

-- What the display shows after a write (for M.update): the lines as wide
-- as the display, the tail, and the cursor's place after line 2 as a whole
-- write leaves it (the tail may move the cursor from there)
function M.screen(columns, line1, line2, tail)
	local row, col = 2, #line2 + 1
	if col > columns then row, col = 1, 1 end	-- wrapped (autopage)
	return { columns = columns, rows = { line1, line2 .. (" "):rep(columns - #line2) },
		 tail = tail, after = ("%s[%d;%dH"):format(ESC, row, col) }
end

-- The bytes that turn screen OLD into screen NEW (M.screen), or nil if
-- only a whole write will do (no OLD, another width, control characters, which
-- the display interprets). Runs of changed characters are sent with a
-- cursor move each; runs two characters or less apart are joined. The
-- tail is sent again after any change, from where a whole write leaves
-- the cursor (the tail may move it, or turn it on: then it is turned off
-- first).
function M.update(old, new)
	if not old or old.columns ~= new.columns then return nil end
	local out = {}
	for row = 1, 2 do
		local a, b = old.rows[row], new.rows[row]
		if b:find("[%z\1-\31]") then return nil end
		if a ~= b then
			local i = 1
			while i <= #b do
				if a:byte(i) ~= b:byte(i) then
					local j, last = i, i
					while j <= #b and j - last <= 3 do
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

local shown = nil	-- what the display shows (M.update), nil: not known
local pending = nil	-- the latest write, not sent yet
local writes = -1	-- md_lcd_writes() after our last write

local function rewrite()
	if last then M.write(last[1], last[2], last[3], last[4], last[5]) end
end

-- A MIDI message arrived ("note" or "cc"): the mark shows it
function M.activity(kind)
	if not M.Activity then return end
	mark_until = sched.now() + M.ActivityTime
	local m = kind == "note" and M.ActivityNote or M.ActivityCC
	if m ~= mark then
		mark = m
		rewrite()
	end
end

-- Sends the latest write, unless the display is still behind
function M.flush()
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
	local controls = (new.rows[1] .. new.rows[2]):find("[%z\1-\31]")
	shown = not controls and new or nil
end

-- For the trace: control characters, bytes above 126, \ and | as \xNN
local function escape(text)
	return (text:gsub("[%z\1-\31\127-\255\\|]", function(c)
		return ("\\x%02X"):format(c:byte())
	end))
end

function M.write(menu, param, value, down, up)
	last = { menu, param, value, down, up }
	if trace.enabled("lcd") then
		trace.write("lcd", "%s|%s|%s|%s%s", escape(menu), escape(param),
			    escape(value), down and "<" or " ", up and ">" or " ")
	end
	local columns = M.get_columns()
	local line1, line2, tail = M.lines(columns, menu, param, value, down, up)
	pending = M.screen(columns, line1, line2, tail)
	pending.full = M.format(columns, menu, param, value, down, up)
	M.flush()
end

-- The boot screen, drawn from C++ (CUserInterface::Initialize) as soon as
-- the display exists, before main.start()
function M.boot()
	M.raw(ESC .. "[H" .. ESC .. "[J")		-- cursor home, clear the screen
	M.raw(ESC .. "[?25l" .. ESC .. "d+")		-- cursor off, autopage mode
	M.raw(M.BootText)
end

return M
