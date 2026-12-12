-- channels.lua: MIDI channel values, as the TGs, menus, performances and
-- settings use them. A channel is 0..15, or Omni (every channel) or
-- Disabled (none): CMIDIDevice::OmniMode and Disabled.

local M = {}

M.Omni = 16
M.Disabled = 17

-- A channel setting's number (0: off, 1..16: that channel, more: omni)
function M.from_setting(n)
	if n == 0 then return M.Disabled end
	return n <= 16 and n - 1 or M.Omni
end

-- Whether a message on channel ch (0..15) is for a selector (a channel,
-- Omni or Disabled)
function M.matches(sel, ch)
	return sel ~= M.Disabled and (ch == sel or sel == M.Omni)
end

-- As a menu shows it: "1".."16", "Omni", "Off"
function M.name(ch)
	if ch == M.Omni then return "Omni" end
	if ch == M.Disabled then return "Off" end
	return tostring(ch + 1)
end

return M
