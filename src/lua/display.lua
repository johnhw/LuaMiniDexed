-- display.lua: what is shown on the display (phase G of notes/lua-plan.md).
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
-- M.columns, if set, overrides the LCDColumns setting.

local native = require "native"
local trace = require "trace"
local config = require "config"

local M = {}

M.BootText = "MiniDexed\nLoading..."
M.columns = nil

local ESC = "\27"

function M.get_columns()
	local cfg = config.current
	return M.columns or (cfg and cfg.LCDColumns) or 16
end

-- Bytes straight to the display
function M.raw(bytes)
	native.md_lcd_write(bytes, #bytes)
end

-- The bytes for a two-line write on a display of COLUMNS columns. Each
-- line is cut and padded to the width: PARAM is cut before MENU, and VALUE
-- to fit between the arrows. The second line is placed with a cursor move,
-- and VALUE may end in escape sequences (from ESC on: not cut or counted).
function M.format(columns, menu, param, value, down, up)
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
	local clear = #line < columns and ESC .. "[K" or ""
	return ESC .. "[H" .. ESC .. "[?25l" .. line1 .. ESC .. "[2;1H" .. line .. clear .. tail
end

-- For the trace: control characters, bytes above 126, \ and | as \xNN
local function escape(text)
	return (text:gsub("[%z\1-\31\127-\255\\|]", function(c)
		return ("\\x%02X"):format(c:byte())
	end))
end

function M.write(menu, param, value, down, up)
	if trace.enabled("lcd") then
		trace.write("lcd", "%s|%s|%s|%s%s", escape(menu), escape(param),
			    escape(value), down and "<" or " ", up and ">" or " ")
	end
	M.raw(M.format(M.get_columns(), menu, param, value, down, up))
end

-- The boot screen, drawn from C++ (CUserInterface::Initialize) as soon as
-- the display exists, before main.start()
function M.boot()
	M.raw(ESC .. "[H" .. ESC .. "[J")		-- cursor home, clear the screen
	M.raw(ESC .. "[?25l" .. ESC .. "d+")		-- cursor off, autopage mode
	M.raw(M.BootText)
end

return M
