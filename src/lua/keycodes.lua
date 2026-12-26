-- keycodes.lua: a USB PC keyboard's key codes and modifier bits, by name.
--
--   keycodes.Ctrl, .Shift, .Alt   modifier bits (left and right keys both)
--   keycodes.Enter, .KeypadEnter, .Escape, .Backspace, .Tab, .Delete,
--     .Home, .End, .PageUp, .PageDown, .Right, .Left, .Down, .Up, .F1, .F11, .F12,
--     .Comma, .Period, .Slash, .Semicolon, .Equal, .BracketLeft,
--     .BracketRight, .KeypadMinus, .KeypadPlus, .KeypadSlash, .KeypadStar
--                                 USB HID codes
--   keycodes.letter(c)            the code of letter c ("A".."Z")
--   keycodes.digit(c)             the code of digit c ("1".."9", "0")
--   keycodes.Chars[code]          { plain, shifted } characters (a US layout;
--                                 the keypad's have no shifted one)
--   keycodes.char(code, mods)     the character a key types with these
--                                 modifiers, or nil (none, or Ctrl or Alt held)
--   keycodes.Repeats[code]        true for a key that repeats while held when
--                                 editing: arrows, Backspace, Delete, pages
--   keycodes.Slots                key codes in a report, after its modifier
--                                 byte (a boot keyboard's: 6)
--   keycodes.ErrorRollOver, .PostFail, .ErrorUndefined   codes a report
--                                 has in every slot when it holds no keys
--                                 but an error (too many keys down)
--
-- A key report's modifier byte has 0x01 left Ctrl, 0x02 left Shift, 0x04 left
-- Alt, 0x08 left GUI, 0x10-0x80 the right ones (hooks.lua, the keys point).

local bit = require "bit"

local M = {}

M.Ctrl, M.Shift, M.Alt = 0x11, 0x22, 0x44

M.Enter, M.Escape, M.Backspace, M.Tab = 0x28, 0x29, 0x2A, 0x2B
M.F1, M.F11, M.F12 = 0x3A, 0x44, 0x45
M.Home, M.PageUp, M.Delete, M.End, M.PageDown = 0x4A, 0x4B, 0x4C, 0x4D, 0x4E
M.Right, M.Left, M.Down, M.Up = 0x4F, 0x50, 0x51, 0x52
M.Equal, M.BracketLeft, M.BracketRight, M.Semicolon = 0x2E, 0x2F, 0x30, 0x33
M.Comma, M.Period, M.Slash = 0x36, 0x37, 0x38
M.KeypadSlash, M.KeypadStar = 0x54, 0x55
M.KeypadMinus, M.KeypadPlus, M.KeypadEnter = 0x56, 0x57, 0x58
M.ErrorRollOver, M.PostFail, M.ErrorUndefined = 0x01, 0x02, 0x03
M.Slots = 6

function M.letter(c) return 0x04 + c:upper():byte() - ("A"):byte() end
function M.digit(c) return c == "0" and 0x27 or 0x1E + c:byte() - ("1"):byte() end

M.Chars = {
  [0x2C] = { " ", " " }, [0x2D] = { "-", "_" }, [M.Equal] = { "=", "+" },
  [M.BracketLeft] = { "[", "{" }, [M.BracketRight] = { "]", "}" }, [0x31] = { "\\", "|" },
  [M.Semicolon] = { ";", ":" }, [0x34] = { "'", "\"" }, [0x35] = { "`", "~" },
  [M.Comma] = { ",", "<" }, [M.Period] = { ".", ">" }, [M.Slash] = { "/", "?" },
  [M.KeypadSlash] = { "/" }, [M.KeypadStar] = { "*" }, [M.KeypadMinus] = { "-" },
  [M.KeypadPlus] = { "+" },
  [0x63] = { "." }, [0x62] = { "0" },
}
local Shifted = "!@#$%^&*()"
for d = 1, 10 do                                              -- 1..9, 0
  M.Chars[0x1D + d] = { tostring(d % 10), Shifted:sub(d, d) }
end
for d = 1, 9 do M.Chars[M.KeypadEnter + d] = { tostring(d) } end  -- (the keypad's 1..9 follow its Enter)
for c = 0, 25 do
  local l = string.char(97 + c)
  M.Chars[0x04 + c] = { l, l:upper() }
end

function M.char(code, mods)
  if bit.band(mods, M.Ctrl + M.Alt) ~= 0 then return nil end
  local c = M.Chars[code]
  return c and (bit.band(mods, M.Shift) ~= 0 and c[2] or c[1])
end

M.Repeats = {
  [M.Right] = true, [M.Left] = true, [M.Down] = true, [M.Up] = true,
  [M.Backspace] = true, [M.Delete] = true, [M.PageUp] = true, [M.PageDown] = true,
}

return M
