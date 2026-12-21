-- channels.lua: MIDI channel values, as Lua, the settings and the
-- performance files have them: 1-16, Omni ("omni": every channel) or
-- Disabled ("off": none). Only C++ (md_tg_midi_channel) has them 0..15 and
-- its own omni and off: M.engine converts.

-- Native is required where used: the host tools load this module.

local M = {}

M.Omni = "omni"
M.Disabled = "off"

-- Whether a message on channel ch (1-16) is for a selector (a channel,
-- Omni or Disabled)
function M.matches(sel, ch)
  return sel ~= M.Disabled and (ch == sel or sel == M.Omni)
end

-- A channel value as C++ takes it
-- (native.lua, read on first use: the files and settings are checked on
-- the host too, without it)
function M.engine(ch)
  if ch == M.Omni then return require("native").constants.ChannelOmni end
  if ch == M.Disabled then return require("native").constants.ChannelDisabled end
  return ch - 1
end

-- A channel as the n of a SysEx's 0n byte: 0-15, and 0 for Omni and Off
-- (a DX7 dump's channel byte has no omni)
function M.sysex(ch)
  return type(ch) == "number" and ch - 1 or 0
end

-- Our SysEx messages' id, after F0: the non-commercial manufacturer ID
-- (7D), then "MD" (4D 44). scripts.lua's protocol and the operators'
-- extension (synth.ExtSysEx) start F0 7D 4D 44.
M.SysExId = { 0x7D, 0x4D, 0x44 }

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
