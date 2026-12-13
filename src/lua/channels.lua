-- channels.lua: MIDI channel values, as the TGs, menus, performances and
-- settings use them. A channel is 0..15, or Omni (every channel) or
-- Disabled (none): CMIDIDevice::OmniMode and Disabled.

local M = {}

M.Omni = 16
M.Disabled = 17

-- A channel as the settings and performance files give it (1-16, "omni"
-- or "off"; nil: off), as the synth has it
function M.from_file(v)
	if v == nil or v == "off" then return M.Disabled end
	if v == "omni" then return M.Omni end
	return v - 1
end

-- And back
function M.to_file(ch)
	if ch == M.Omni then return "omni" end
	if ch == M.Disabled then return "off" end
	return ch + 1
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
