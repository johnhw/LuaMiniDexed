-- See safeboot.sh. Argument: the repository; a scratch folder
local repo, dir = arg[1], arg[2]
package.path = repo .. "/src/lua/?.lua"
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
local Good = 'return { sound = { device = "pwm" }, network = { enabled = true, hostname = "Good" }, screen = { enabled = true } }'

-- 0: the file's
local c = load(0, Good)
check("level 0: the file's", c.sound.device == "i2s" and c.network.enabled and c.network.hostname == "Mine")
check("level 0: no warning", not said("safe boot"))
-- 1: the last good settings, as they are; else the file's
c = load(1, Good)
check("level 1: the last good ones", c.sound.device == "pwm" and c.network.hostname == "Good" and c.network.enabled)
check("level 1: said", said("a safe boot %(level 1%): the last good settings"))
c = load(1, nil)
check("level 1, none kept: the file's", c.sound.device == "i2s" and said("no last good settings"))
-- 2: the last good ones without the network and the screen (nor HDMI sound)
c = load(2, Good)
check("level 2: the last good ones", c.sound.device == "pwm" and c.network.hostname == "Good")
check("level 2: no network, no screen", c.network.enabled == false and c.screen.enabled == false)
check("level 2: no HDMI sound", c.sound.also_hdmi == false)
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
c = mode("this is not Lua", nil, "return " .. Iron)
check("a file that cannot run: the last good one's mode", c.boot.mode == "iron")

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
c, kept = file("network = { enabled = false }\nnetwork.enabled = true\nif platform.Model == 4 then sound.device = 'i2s' end")
check("below it: used, nothing said, kept", c.network.enabled and c.sound.device == "i2s" and #warned == 0 and kept)
os.remove(config.File)
config.File = dir .. "/not-there.lua"
write(config.LastGood, Good)
warned = {}
c = config.load(config.File, { Model = 4, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true, SafeLevel = 0 })
check("no file: the last good one, said", c.network.hostname == "Good" and said("not there: the last good"))

-- A board named on the release's card, whose file has its own board's settings written in
config.BoardDir = repo .. "/hwconfig"
config.File = dir .. "/minidexed.lua"
local card = 'sound = { device = "i2s" }\ndisplay = { type = "hd44780" }\nhd44780 = { i2c_address = 0x27 }\nnetwork = { enabled = true }\n'
c = file('board = "pirate_audio"\n' .. card)
check("the card's display gives way to the board's", c.display.type == "st7789" and c.network.enabled)
c = file('board = "luaminidexed"\n' .. card)
check("its own board: as written", c.display.type == "hd44780" and c.hd44780.i2c_address == 0x27)
c = file('board = "pirate_audio"\n' .. card:gsub("hd44780", "ssd1306", 1))
check("one changed is the user's", c.display.type == "ssd1306")

print = io.write
io.write(("safeboot: %s\n"):format(failed == 0 and "levels 0-3, boot.mode, slips and boards as they should be" or failed .. " failed"))
os.exit(failed == 0 and 0 or 1)
