-- bootmodes.lua: the boot's modes (the setting boot.mode), as a table of what each has.
--
--   bootmodes.Capabilities   the parts of MiniDexed that a mode may be without: { name,
--                            what it is, off = { [setting] = its value without it (false for a pin: none) } }.
--                            With off, that is all it takes: config.lua holds those
--                            settings, whatever the file and the board say. One without
--                            is asked for where it is used: config.has(name), and in C++
--                            boot.has.NAME (CONFIG_FIELDS in config.h)
--   bootmodes.Modes          { name, only = { capability, ... } }: it has those and no
--                            others (one added to the table later is off there until it is
--                            named); or without = { ... }: it has all but those
--   bootmodes.names()        the modes' names, in order: C++'s CBootMode::TMode, from 0
--   bootmodes.has(mode)      { [capability] = true or false } for that mode
--   bootmodes.held(mode)     { [setting] = value }: the settings it holds
--   bootmodes.missing(mode)  the names of what it is without, in order
--
-- Every mode plays: notes, controllers, program changes, pitch bend, (N)RPNs and the MIDI
-- clock, from the serial port and USB, are nowhere in the table. Nor is the one SysEx message that
-- is always taken, the reboot into a mode (CMIDIDevice): the way back.
-- A new mode is a row here, a name in src/support/bootmode.h and .cpp and in the lists of
-- tools/deploy.py and tools/lua-sysex.py, and a column in docs/configuring.md (the host test
-- bootmodes compares them all).
-- This is data only: the host tools load it.

local M = {}

M.Capabilities = {
  { "card", "writing to the SD card" },         -- (C++: CBootMode locks it; card.lua says so)
  { "sdcard", "the SD card in use after the start", off = { ["boot.sdram"] = true } },   -- (its files are in RAM: sdram.lua)
  { "restore", "the built-in modules written to the card", off = { ["lua.restore_modules"] = false } },
  { "ftp", "the FTP server", off = { ["network.ftp"] = false } },
  { "live_reload", "scripts loaded as they are sent", off = { ["lua.live_reload"] = false } },
  { "script_sysex", "scripts and performances over MIDI", off = { ["lua.script_sysex"] = false } },
  { "usb_new", "USB devices plugged in later" },        -- (C++: CKernel, after boot.usb_settle)
  { "network", "the network, and Bluetooth", off = { ["network.enabled"] = false, ["bluetooth.midi"] = false } },
  { "screen", "the HDMI screen", off = { ["screen.enabled"] = false, ["sound.also_hdmi"] = false } },
  -- the user's Lua: scripts, startup.lua, and the modules on the card (C++: CLuaEngine)
  { "scripts", "scripts", off = { ["lua.scripts"] = false } },
  { "sysex", "SysEx" },                                 -- (C++: CMIDIDevice, as it comes in)
  -- PC keyboards, game pads, drives, network adapters (C++: CKernel)
  { "usb_other", "USB devices but MIDI", off = { ["gamepad.enabled"] = false, ["sound.also_usb"] = false } },
  { "record", "recording", off = { ["record.mode"] = "off" } },
  { "tryout", "the demo and the look at the wiring",
    off = { ["debug.demo"] = false, ["debug.pinsafe"] = false, ["debug.walkthrough"] = false } },
  -- (the reset button is C++'s: held at power on, it is looked at in every mode)
  { "controls", "buttons and encoders", off = { ["controls.encoders"] = {}, ["controls.buttons"] = {} } },
  { "menus", "the menus" },                             -- (ui.lua: they would be worked blind, by CCs)
  { "display", "the display", off = { ["display.type"] = "none" } },
  { "leds", "the LEDs", off = { ["midi_led.pin"] = false, ["fault_led.pin"] = false } },
  { "console", "the serial console" },                  -- (its log goes on)
}

M.Modes = {
  { "normal", without = {} },
  { "readonly", without = { "card", "restore" } },
  { "iron", without = { "card", "sdcard", "restore", "ftp", "live_reload", "script_sysex", "usb_new" } },
  { "lockdown", only = { "controls", "menus", "display", "leds", "console" } },
  { "headless-lockdown", only = {} },
}

local function row(mode)
  for _, m in ipairs(M.Modes) do
    if m[1] == mode then return m end
  end
end

function M.names()
  local out = {}
  for i, m in ipairs(M.Modes) do out[i] = m[1] end
  return out
end

function M.has(mode)
  local m, out = row(mode) or M.Modes[1], {}
  local listed = m.only ~= nil          -- (what a capability named in the row is, and the others not)
  for _, c in ipairs(M.Capabilities) do out[c[1]] = not listed end
  for _, name in ipairs(m.only or m.without) do
    assert(out[name] ~= nil, "bootmodes: no capability " .. name)
    out[name] = listed
  end
  return out
end

function M.missing(mode)
  local has, out = M.has(mode), {}
  for _, c in ipairs(M.Capabilities) do
    if not has[c[1]] then out[#out + 1] = c[1] end
  end
  return out
end

function M.held(mode)
  local has, out = M.has(mode), {}
  for _, c in ipairs(M.Capabilities) do
    if not has[c[1]] then
      for path, value in pairs(c.off or {}) do out[path] = value end
    end
  end
  return out
end

return M
