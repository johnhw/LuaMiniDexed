-- usbsound.lua: what the USB audio interface does (sound.also_usb), in words.
--
-- C++ finds it, sets it up and plays to it (audio/usbsound.h, notes/usb-audio.md). Here each that comes, goes or
-- cannot be used is said: in the log, and in the menu's Problems with the reason. For a report of one that does not
-- work, the console's usbaudio command has all of it in one go, with its descriptors: the host test usbaudio
-- reads them as they are printed (tests/host/usbaudio/devices/).
--
--   usbsound.start(cfg)    the boot: watches, if the setting is on
--   usbsound.state()       nil if it is off; else its name (USB ID), why it is not used (nil: it is, or none is
--                          there), and the natives' two structs (md_usb_audio_info, md_output_info)
--   usbsound.lines()       the same as lines of text
--   usbsound.look()        what is new since the last time, said (every M.WatchMs)
--   usbsound.descriptors() the last one's, for the test: its speed, then bytes in hex; nil: none was seen

local ffi = require "ffi"
local fault = require "fault"
local log = require("util").logger "usb audio"
local native = require "native"
local sched = require("sched").own

local M = {}

M.WatchMs = 500

local Sync = { [0] = "no", "asynchronous", "adaptive", "synchronous" }

local info, output = ffi.new "md_usb_audio_info", ffi.new "md_output_info"

function M.state()
  native.md_audio_usb(output, info)
  if info.wanted == 0 then return nil end
  return ("%04x:%04x"):format(info.vendor, info.product), info.why ~= nil and ffi.string(info.why) or nil, info, output
end

function M.lines()
  local name, why = M.state()
  if not name then return { "off (sound.also_usb)" } end
  local t = {}
  if why then
    t[#t + 1] = ("%s is not used: %s%s"):format(name, why, info.rate ~= 0 and output.running == 0
      and (" (it says %d Hz)"):format(info.rate) or "")
  end
  if output.running ~= 0 then
    t[#t + 1] = ("plays: Audio Class %d on %s USB, %d channels, %d bits in %d bytes, %s sync, %s; it says %s"):format(
      info.version, info.high_speed ~= 0 and "fast" or "slow", info.channels, info.bits, info.bytes, Sync[info.sync],
      info.feedback ~= 0 and ("its feedback %+d ppm (%d bad)"):format(info.feedback_ppm, info.feedback_bad)
        or info.sync == 1 and "no feedback: it may click now and then" or "no feedback",
      info.rate ~= 0 and info.rate .. " Hz" or "no rate")
    t[#t + 1] = ("queue %d, fill %d (average %d), %+d ppm, ran dry %d, refused %d; transfers failed %d%s, stalled %d"):format(
      output.queue, output.fill, output.fill_avg, output.ppm, output.dry, output.refused, info.errors,
      info.failing ~= 0 and " (all of them now)" or "", info.stalls)
  elseif not why then
    t[#t + 1] = "no interface"
  end
  return t
end

function M.descriptors()
  local size = tonumber(native.md_audio_usb_descriptors(ffi.new "char[1]", 0))
  if size == 0 then return nil end
  local bytes = ffi.new("uint8_t[?]", size)
  native.md_audio_usb_descriptors(bytes, size)
  M.state()
  local t, i = { info.high_speed ~= 0 and "high" or "full" }, 0
  while i < size do             -- (a descriptor a line: the first byte is its length)
    local n = math.min(math.max(bytes[i], 1), size - i)
    local line = {}
    for k = i, i + n - 1 do line[#line + 1] = ("%02x"):format(bytes[k]) end
    t[#t + 1] = table.concat(line, " ")
    i = i + n
  end
  return t
end

local events, failing = 0, false

function M.look()
  local name, why = M.state()
  if not name then return end
  if info.events ~= events then
    events = info.events
    if why then
      fault.warn("usb audio", M.lines()[1])
      log("for a report: the console's usbaudio command")
    elseif output.running ~= 0 then
      log("%s %s", name, M.lines()[1])
    else
      log("%s has gone", name)
    end
  end
  local now = info.failing ~= 0
  if now and not failing then fault.warn("usb audio", name .. ": its transfers fail") end
  failing = now
end

function M.start(cfg)
  if cfg.sound.also_usb then sched.every(M.WatchMs, M.look) end
end

return M
