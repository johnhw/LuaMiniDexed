-- channels.lua: MIDI channel values, as Lua, the settings and the
-- performance files have them: 1-16, Omni ("omni": every channel) or
-- Disabled ("off": none). Only C++ (md_midi_channel) has them 0..15, 16
-- and 17 (CMIDIDevice::OmniMode and Disabled): M.engine converts.

local M = {}

M.Omni = "omni"
M.Disabled = "off"

-- Whether a message on channel ch (1-16) is for a selector (a channel,
-- Omni or Disabled)
function M.matches(sel, ch)
	return sel ~= M.Disabled and (ch == sel or sel == M.Omni)
end

-- A channel value as C++ takes it
function M.engine(ch)
	if ch == M.Omni then return 16 end
	if ch == M.Disabled then return 17 end
	return ch - 1
end

-- Every channel value in order (the menus step through them)
M.All = {}
for ch = 1, 16 do M.All[ch] = ch end
M.All[17], M.All[18] = M.Omni, M.Disabled

-- As a menu shows it: "1".."16", "Omni", "Off"
function M.name(ch)
	if ch == M.Omni then return "Omni" end
	if ch == M.Disabled then return "Off" end
	return tostring(ch)
end

return M
