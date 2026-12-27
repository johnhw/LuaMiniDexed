-- See safeboot.sh. Argument: the repository; a scratch folder
-- lualint: globals print (what the modules print is kept; or left out)
local repo, dir = arg[1], arg[2]
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua"
local warned = {}
package.preload.fault = function()     -- (the device's: native; here the warnings kept)
  return { warn = function(file, text) warned[#warned + 1] = file .. ": " .. text end }
end
print = function() end                  -- the loader's log lines
local config = require "config"

local failed = 0
local function check(label, ok)
  if not ok then
    failed = failed + 1
    io.stderr:write("safeboot: " .. label .. ": FAILED\n")
  end
end

local function write(path, text)
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

config.File = dir .. "/minidexed.lua"
config.LastGood = dir .. "/minidexed.last-good.lua"
write(config.File, 'return { sound = { device = "i2s" }, network = { enabled = true, hostname = "Mine" }, screen = { enabled = true } }')
local function load(level, last_good)
  os.remove(config.LastGood)
  if last_good then write(config.LastGood, last_good) end
  warned = {}
  local pf = { Model = 4, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true, SafeLevel = level }
  return assert(config.load(config.File, pf))
end
local function said(pattern)
  for _, w in ipairs(warned) do if w:find(pattern) then return true end end
  return false
end
local Good = 'return { sound = { device = "pwm", also_usb = true }, network = { enabled = true, hostname = "Good" }, screen = { enabled = true } }'

-- 0: the file's
local c = load(0, Good)
check("level 0: the file's", c.sound.device == "i2s" and c.network.enabled and c.network.hostname == "Mine")
check("level 0: no warning", not said("safe boot"))
-- 1: the last good settings, as they are; else the file's
c = load(1, Good)
check("level 1: the last good ones", c.sound.device == "pwm" and c.network.hostname == "Good" and c.network.enabled)
check("level 1: no USB sound", c.sound.also_usb == false)
check("level 1: said", said("a safe boot %(level 1%): the last good settings"))
c = load(1, nil)
check("level 1, none kept: the file's", c.sound.device == "i2s" and said("no last good settings"))
-- 2: the last good ones without the network and the screen (nor HDMI sound)
c = load(2, Good)
check("level 2: the last good ones", c.sound.device == "pwm" and c.network.hostname == "Good")
check("level 2: no network, no screen", c.network.enabled == false and c.screen.enabled == false)
check("level 2: no HDMI or USB sound", c.sound.also_hdmi == false and c.sound.also_usb == false)
-- 3: the defaults, without them too
c = load(3, Good)
check("level 3: the defaults", c.sound.device == config.default("sound.device") and c.network.hostname == "MiniDexed")
check("level 3: no network, no screen", c.network.enabled == false and c.screen.enabled == false)
check("level 3: said", said("a safe boot %(level 3%): every setting's default"))
-- boot.mode (bootmode.h): the file's, whatever settings a safe boot uses (the
-- last good ones, or the defaults, would open the card); a request over it
local function mode(text, more, last_good)
  write(config.File, "return " .. text)
  os.remove(config.LastGood)
  if last_good then write(config.LastGood, last_good) end
  warned = {}
  local pf = { Model = 4, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true, SafeLevel = 0 }
  for k, v in pairs(more or {}) do pf[k] = v end
  return assert(config.load(config.File, pf))
end
local Iron = [[{ boot = { mode = "Iron" }, network = { enabled = true, ftp = true, telnet = true } }]]
c = mode(Iron)
check("iron: the mode, as C++ takes it too", c.boot.mode == "iron" and c.boot.mode_id == 2)
check("iron: FTP, live reload and scripts by MIDI off, Telnet not",
  not c.network.ftp and not c.lua.live_reload and not c.lua.script_sysex and c.network.telnet and c.network.enabled)
c = mode([[{ boot = { mode = "readonly" }, network = { ftp = true }, lua = { restore_modules = true } }]])
check("readonly: FTP stays, restore_modules off",
  c.boot.mode_id == 1 and c.network.ftp and not c.lua.restore_modules and c.lua.script_sysex)
check("none set: normal", mode("{}").boot.mode_id == 0)
c = mode([[{ boot = { mode = "steel" } }]])
check("not a mode: normal, said", c.boot.mode_id == 0 and said("boot.mode"))
for level = 1, 3 do
  c = mode(Iron, { SafeLevel = level }, Good)
  check("level " .. level .. ": the file's mode", c.boot.mode == "iron" and not c.network.ftp)
end
c = mode(Iron, { BootMode = "normal" })
check("asked to be normal: so, with FTP", c.boot.mode_id == 0 and c.network.ftp)
check("asked to be iron", mode("{ network = { ftp = true } }", { BootMode = "iron" }).network.ftp == false)
c = mode(Iron, { CanLock = false })
check("a Pi that loses its RAM: normal, said", c.boot.mode_id == 0 and c.network.ftp and said("not used"))
c = mode("{ network = { ftp = true } }", { CardUnfinished = true })
check("a sync that could not be finished: readonly, said, with FTP", c.boot.mode == "readonly" and c.network.ftp and said("could not be finished"))
check("... also asked to be normal", mode("{}", { CardUnfinished = true, BootMode = "normal" }).boot.mode == "readonly")
check("... and iron stays iron", mode(Iron, { CardUnfinished = true }).boot.mode == "iron")
c = mode("this is not Lua", nil, "return " .. Iron)
check("a file that cannot run: the last good one's mode", c.boot.mode == "iron")
for level = 0, 3 do
  c = mode("{ network = { ftp = true } }", { SafeLevel = level }, "return " .. Iron)
  check("level " .. level .. ": the file has no mode: normal, whatever the last good one had",
    c.boot.mode == "normal" and c.boot.mode_id == 0)
end

-- The reset button's pin is the file's too (C++ keeps it for the next power-on)
local Old = "return { reset_button = { pin = 5, hold = 500 } }"
for level = 1, 3 do
  c = mode("{ reset_button = { pin = 6 } }", { SafeLevel = level }, Old)
  check("level " .. level .. ": the file's reset button", c.reset_button.pin == 6)
  c = mode("{}", { SafeLevel = level }, Old)
  check("level " .. level .. ": the file has none", c.reset_button.pin == nil)
end
c = mode("this is not Lua", { SafeLevel = 1 }, Old)
check("a file that cannot run: the last good one's", c.reset_button.pin == 5)

-- What stopped a boot, whatever the level
c = mode("{ lua = { watchdog_stop = 1, watchdog_hardware = 1 }, spi = { clock_khz = 15 } }")
check("watchdogs too short: held, said", c.lua.watchdog_stop == 100 and c.lua.watchdog_hardware == 5
  and said("watchdog_stop: 1 is not 0") and said("watchdog_hardware: 1 is not 0"))
check("an SPI clock in MHz", c.spi.clock_khz == 1000 and said("spi.clock_khz"))
c = mode("{ lua = { watchdog_stop = 0, watchdog_hardware = 0, late_note = 0 } }")
check("watchdogs off", c.lua.watchdog_stop == 0 and c.lua.watchdog_hardware == 0 and c.lua.late_note == 0
  and not said("watchdog") and not said("late_note"))
c = mode("{ lua = { late_note = 1 } }")
check("a late note of 1 ms: held, said", c.lua.late_note == 20 and said("late_note: 1 is not 0"))
c = mode("{ sound = { sample_rate = 8000, chunk_size = 4096 } }", { MultiCore = false, AllToneGenerators = 1, Model = 1 })
check("one core: two chunks a second at most", c.sound.sample_rate == 22050 and c.sound.chunk_size * 2 <= c.sound.sample_rate)
c = mode("{ midi_led = { pin = 35 }, controls = { buttons = { { pin = 50, click = 'home' }, { pin = 27, click = 'home' } } } }")
check("the Pi's own pins", c.midi_led.pin == nil and #c.controls.buttons == 1 and said("midi_led.pin") and said("controls.buttons"))
c = mode("{ sound = { device = 'i2s' }, spi = { bus = 6 }, controls = { buttons = { { pin = 27, click = 'home' } } } }")
check("SPI 6's pins", said("SPI 6: pin 18 is also used by the I2S DAC") and #c.controls.buttons == 0)

write(config.File, 'return { sound = { device = "i2s" } }')
-- A safe boot does not keep its settings as the last good ones
load(1, nil)
config.keep()
check("a safe boot keeps nothing", io.open(config.LastGood, "rb") == nil)

-- Slips in the file that Lua takes without a word (LONGRUN-3, 7): said, and the
-- file not kept as the last good one
local function file(text, last_good)
  write(config.File, text)
  os.remove(config.LastGood)
  if last_good then write(config.LastGood, last_good) end
  warned = {}
  local cfg = config.load(config.File, { Model = 4, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true, SafeLevel = 0 })
  config.keep()
  return cfg, io.open(config.LastGood, "rb") ~= nil
end
local kept
c, kept = file("sound = { device = hdmi }")
check("no quotes: said", said('hdmi: no such name.*"hdmi"') and not kept)
c, kept = file("sound = { device = \226\128\156i2s\226\128\157 }")
check("curly quotes: said", said('i2s: no such name.*"i2s"') and not kept)
c, kept = file("network.enabled = true\nnetwork = { enabled = false, ftp = true }")
check("above its section: said", said("network.enabled: set above") and not said("network.ftp") and not kept)
c, kept = file("sound = { device = 'i2s', sample_rate = 44100 }\nengine.polyphony = 8\nsound = { sample_rate = 44100 }")
check("a section twice: what is lost said", said("sound.device: set above") and not said("sound.sample_rate")
  and not said("engine") and not kept and c.sound.device == "pwm" and c.engine.polyphony == 8)
c, kept = file("sound.device = 'i2s'\nreturn { sound = { sample_rate = 44100 } }")
check("a file that returns its table: the same", said("sound.device: set above") and not kept)
c, kept = file("sound = nil\nsound = { device = 'i2s' }")
check("a section emptied first: nothing lost", c.sound.device == "i2s" and #warned == 0 and kept)
c = file("network.ip_address = '192.168.1.20'")
check("an address with DHCP on: said", said("network.ip_address: not used"))
c = file("network = { dhcp = false, ip_address = '192.168.1.20' }")
check("an address without: not", #warned == 0 and c.network.ip_address[4] == 20)
c = file("sound.master_volume = 300 engine.polyphony = 1000")
check("the volume out of its range: its default, not full", c.sound.master_volume == 27 and said("sound.master_volume: 300"))
check("another number: the nearest", c.engine.polyphony == 64)
c, kept = file("network = { enabled = false }\nnetwork.enabled = true\nif platform.Model == 4 then sound.device = 'i2s' end")
check("below it: used, nothing said, kept", c.network.enabled and c.sound.device == "i2s" and #warned == 0 and kept)
os.remove(config.File)
config.File = dir .. "/not-there.lua"
write(config.LastGood, Good)
warned = {}
c = config.load(config.File, { Model = 4, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true, SafeLevel = 0 })
check("no file: the last good one, said", c.network.hostname == "Good" and said("not there: the last good"))

-- A board named in a file with every setting, as releases up to lua-1.6 had them, their own board's
-- written in: what is as it came gives way. In a short file what is written counts
config.BoardDir = repo .. "/hwconfig"
config.File = dir .. "/minidexed.lua"
local every = {}
for _, s in ipairs(config.schema) do every[#every + 1] = s[3] ~= nil and s[1] .. " = " .. require("datafile").serialize(s[3]) or nil end
local card = 'sound.device = "i2s" display.type = "hd44780" hd44780.i2c_address = 0x27 network.enabled = true\n'
local whole = table.concat(every, "\n") .. "\n" .. card
c = file(whole .. 'board = "pirate_audio"')
check("the card's display gives way to the board's", c.display.type == "st7789" and c.network.enabled)
c = file(whole .. 'board = "luaminidexed"')
check("its own board: as written", c.display.type == "hd44780" and c.hd44780.i2c_address == 0x27)
c = file(whole)
check("no board: as written", c.display.type == "hd44780" and c.sound.device == "i2s")
c = file(whole .. 'board = "pirate_audio" display.type = "ssd1306"')
check("one changed is the user's", c.display.type == "ssd1306")
c = file('board = "pirate_audio"\n' .. card)
check("a short file: its own", c.display.type == "hd44780")

-- The release's card: its board named
c = file('board = "luaminidexed"')
check("the release's preset", c.engine.preset == "16x32x2x48" and c.engine.tone_generators == 16 and #c.controls.encoders == 2)
c = file('board = "luaminidexed" engine.preset = "TG32 48kHz"')
check("the user's preset over the release's", c.engine.preset == "TG32 48kHz" and c.engine.tone_generators == 32)

-- What the sound runs with is the boot's: neither config.set nor a file read by a full reset
-- (config.cpp's Reload gives it) changes the time a chunk has
local pf = { Model = 4, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true, SafeLevel = 0 }
write(config.File, "sound = { chunk_size = 256, sample_rate = 48000 }")
c = config.load(config.File, pf)
local frames, us = config.audio_chunk(config.current)
check("a chunk", frames == 128 and math.floor(us) == 2666)
config.set("sound.chunk_size", 128)
config.set("sound.sample_rate", 96000)
check("a chunk, set for the next boot", c.sound.chunk_size == 128 and config.audio_chunk(c) == 128)
check("a chunk of other settings", config.audio_chunk(config.resolve({ sound = { chunk_size = 512 } }, pf)) == 256)
write(config.File, "sound = { chunk_size = 1024 }")
pf.Sound = { chunk_size = 256, sample_rate = 48000, quad_dac_8chan = false }
c = config.load(config.File, pf)
check("a chunk after a full reset", c.sound.chunk_size == 1024 and config.audio_chunk(c) == 128)
pf.Sound = nil

-- Pins that only the next start takes: the knob there works until then
write(config.File, "display = { type = 'none' } controls = { encoders = { { clock = 10, data = 9, turn = 'menu' } } }")
c = config.load(config.File, pf)
config.set("spi.bus", 0)
config.set("display.columns", 12)
check("a knob on pins for the next start", #c.controls.encoders == 1 and c.spi.bus == 0)
write(config.File, "spi.bus = 0 controls = { encoders = { { clock = 10, data = 9, turn = 'menu' } } }")
check("a knob on pins the boot has given away", #config.load(config.File, pf).controls.encoders == 0)

print = io.write
io.write(("safeboot: %s\n"):format(failed == 0 and "levels 0-3, boot.mode, slips and boards as they should be" or failed .. " failed"))
os.exit(failed == 0 and 0 or 1)
