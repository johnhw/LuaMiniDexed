-- Test of what is said of a USB audio interface (lua/usbsound.lua). Run with the console command "test usbsound".
--
-- No interface is there, and only a Pi 4 or 5 has the driver: its two natives are stood in for. Checked: the setting off,
-- none there, one that plays, one that is refused (a problem, once), one whose transfers all fail, one that goes; the
-- descriptors as the host test usbaudio reads them.

local ffi = require "ffi"
local fault = require "fault"
local native = require "native"
local usbsound = require "usbsound"

local M = {}

function M.run(log)
  local C = require("tests.check").new(log)
  local check = C.ok
  local audio_usb, descriptors = native.md_audio_usb, native.md_audio_usb_descriptors
  local dev, out = { wanted = 1 }, {}
  native.md_audio_usb = function(o, i)
    ffi.fill(o, ffi.sizeof(o))
    ffi.fill(i, ffi.sizeof(i))
    for k, v in pairs(out) do o[k] = v end
    for k, v in pairs(dev) do i[k] = v end
  end
  local bytes = ffi.new("uint8_t[7]", { 3, 1, 0x82, 2, 5, 9, 1 })       -- (the last says 9 bytes, and has 2)
  native.md_audio_usb_descriptors = function(p, size)
    ffi.copy(p, bytes, math.min(size, 7))
    return 7
  end

  local ok, err = pcall(function()
    dev.wanted = 0
    check(usbsound.state() == nil and usbsound.lines()[1]:find("^off"), "the setting off")
    dev.wanted = 1
    check(usbsound.lines()[1] == "no interface", "none there")

    local problems = fault.problem_count
    dev = { wanted = 1, events = 1, vendor = 0x1397, product = 0x0507, high_speed = 1, version = 2, rate = 48000, channels = 2,
            bits = 24, bytes = 4, sync = 1, feedback = 1, feedback_ppm = -12 }
    out = { running = 1, queue = 1024, fill = 180, fill_avg = 176, ppm = 14, dry = 1 }
    usbsound.look()
    local lines = usbsound.lines()
    check(usbsound.state() == "1397:0507", "its USB ID")
    check(lines[1]:find("Audio Class 2 on fast USB, 2 channels, 24 bits in 4 bytes, asynchronous sync, its feedback -12 ppm (0 bad); it says 48000 Hz", 1, true),
      "what it is: " .. lines[1])
    check(lines[2]:find("fill 180 (average 176), +14 ppm, ran dry 1, refused 0; transfers failed 0, stalled 0", 1, true), "its counts: " .. lines[2])
    check(fault.problem_count == problems, "no problem")
    dev.feedback = 0
    check(usbsound.lines()[1]:find("no feedback: it may click", 1, true), "asynchronous without feedback")

    dev.failing, dev.errors = 1, 40
    usbsound.look()
    usbsound.look()
    check(fault.problem_count == problems + 1, "its transfers fail: a problem, once")
    check(usbsound.lines()[2]:find("failed 40 (all of them now)", 1, true), "and in the line")
    dev.failing = 0
    usbsound.look()

    local why = ffi.new("char[?]", 64, "its clock does not run at sound.sample_rate")
    dev = { wanted = 1, events = 2, vendor = 0x1397, product = 0x0507, rate = 44100, why = why }
    out = {}
    usbsound.look()
    usbsound.look()
    check(fault.problem_count == problems + 2, "one refused: a problem, once")
    check(usbsound.lines()[1] == "1397:0507 is not used: its clock does not run at sound.sample_rate (it says 44100 Hz)", usbsound.lines()[1])

    dev = { wanted = 1, events = 3 }
    usbsound.look()
    check(fault.problem_count == problems + 2 and usbsound.lines()[1] == "no interface", "it has gone")

    local text = usbsound.descriptors()
    check(table.concat(text, "|") == "full|03 01 82|02 05|09 01", "its descriptors: " .. table.concat(text, "|"))
  end)
  native.md_audio_usb, native.md_audio_usb_descriptors = audio_usb, descriptors
  check(ok, tostring(err))
  return C.done()
end

return M
