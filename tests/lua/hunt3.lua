-- Test of the faults the third bug hunt found (December 2026), each as it
-- would have shown: run with the console command "test hunt3".
--
--   data files     a file of LuaJIT bytecode is refused (it could crash)
--   waves          an operator's wave of NaN: refused, not an error
--   tunings        a .kbm degree of 1.5 or 1e300: refused, not an error;
--                  a tuning of infinite Hz plays at most 30 kHz
--   settings       a chunk size not of whole blocks is rounded; the reset
--                  button or the MIDI LED on the I2S DAC's pins is left
--                  out; an empty settings file is not kept as the last
--                  good one, which is used
--   SPI            a clock or length Circle would assert on: refused
--   effects        a route into a bus nothing else needs: no NULL bus (a
--                  smoke test: QEMU and the Pi write through it, at 0)
--   mono           three keys on one voice: the last one sounds
--   transpose      a key the voice's transpose takes below note 0: silent
--   banks          a bank left as its .md-old only is put back; a user's
--                  own .old is left alone
--   old files      so are those of a user's scripts
--
-- Leaves TG 1 as the performance had it, silent.

local N = require "native"
local S = require "synth"
local ffi = require "ffi"
local lfs = require "lfs"
local hash = require "tests.hash"

local M = {}

local Dir = "SD:/test/hunt3"

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

local function write(path, text)
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

-- The notes TG tg's voices sound, sorted
local function sounding(tg)
  local info, notes = ffi.new("md_voice"), {}
  for v = 1, N.md_tg_voices(tg) do
    if N.md_tg_voice_info(tg, v, info) ~= 0 and info.note >= 0 and info.sounding ~= 0
       and info.down ~= 0 then
      notes[#notes + 1] = info.note
    end
  end
  table.sort(notes)
  return table.concat(notes, " ")
end

function M.run(log)
  local h = hash.new()
  local failed, count = 0, 0
  local function check(cond, what)
    count = count + 1
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end
  local function section(name, fn)
    local ok, err = pcall(fn)
    if not ok then check(false, name .. ": " .. tostring(err):gsub("^.-:%d+: ", "")) end
  end
  lfs.mkdir(Dir)

  section("data files", function()
    local datafile = require "datafile"
    local t, err = datafile.run(string.dump(function() return { tg = {} } end), "bytecode", {})
    check(t == nil and err ~= nil, "data files: bytecode refused")
    t = datafile.run("return { tg = {} }", "text", {})
    check(type(t) == "table", "data files: text read")
  end)

  section("waves", function()
    local patch = require "patch"
    local ok, ext, err = pcall(patch.op_ext_from_table, { wave = 0 / 0 }, ffi.new("uint8_t[?]", require("voices").ExtSize), "", false)
    check(ok and ext == nil and err ~= nil, "waves: NaN refused")
  end)

  section("tunings", function()
    local tuning = require "tuning"
    local scl = "! t.scl\nt\n 2\n 700.0\n 2/1\n"
    for _, d in ipairs { { "1e300", "1" }, { "2", "1.5" } } do     -- the octave's, a key's
      local kbm = "2\n0\n127\n60\n69\n440.0\n" .. d[1] .. "\n0\n" .. d[2] .. "\n"
      local ok, t, err = pcall(tuning.scala, scl, kbm)
      check(ok and t == nil and err ~= nil, "tunings: kbm degrees " .. d[1] .. ", " .. d[2] .. " refused")
    end
    local hz = {}
    for n = 0, 127 do hz[n] = 440 * 2 ^ ((n - 69) / 12) end
    hz[60] = math.huge
    check(tuning.set(1, hz) ~= nil, "tunings: an infinite Hz set")
    local lf = N.test.md_test_tg_note_logfreq(1, 60)
    check(lf > 0 and lf <= math.log(30000) / math.log(2) * 2 ^ 24 + 1, "tunings: at most 30 kHz")
    tuning.set(1, nil)
  end)

  section("settings", function()
    local config = require "config"
    local pi4 = { Model = 4, AllToneGenerators = 32, MaxNotes = 64, MultiCore = true }
    local c, w = config.resolve({ sound = { chunk_size = 192 } }, pi4)
    check(c.sound.chunk_size == 256 and #w == 1, "settings: chunk 192 rounded to 256")
    c = config.resolve({ sound = { device = "hdmi", chunk_size = 256 } }, pi4)
    check(c.sound.chunk_size == 384, "settings: HDMI chunk 256 rounded to 384")
    c = config.resolve({ sound = { chunk_size = 512 } }, pi4)
    check(c.sound.chunk_size == 512, "settings: chunk 512 kept")
    c, w = config.resolve({ sound = { device = "i2s" }, reset_button = { pin = 18 },
                            midi_led = { pin = 19 } }, pi4)
    check(c.reset_button.pin == nil and c.midi_led.pin == nil and #w >= 2,
          "settings: reset button and MIDI LED off the I2S pins")
    c = config.resolve({ sound = { device = "i2s" }, reset_button = { pin = 3 } }, pi4)
    check(c.reset_button.pin == 3, "settings: a reset button on I2C's pin 3 kept (a DAC may have none)")

    local file, last_good, current, loaded = config.File, config.LastGood, config.current, config.loaded
    config.File, config.LastGood = Dir .. "/system.lua", Dir .. "/system.last-good.lua"
    os.remove(config.LastGood)
    write(config.File, [[ sound.device = "i2s" ]])
    config.load(config.File)
    config.keep()
    write(config.File, "")
    c = config.load(config.File)
    config.keep()
    check(c and c.sound.device == "i2s", "settings: an empty file: the last good one used")
    local f = io.open(config.LastGood, "rb")
    local kept = f and f:read("*a")
    if f then f:close() end
    check(kept and kept:find("i2s") ~= nil, "settings: the last good one kept")
    os.remove(config.File)
    os.remove(config.LastGood)
    config.File, config.LastGood, config.current, config.loaded = file, last_good, current, loaded
  end)

  section("SPI", function()
    local spi = require "spi"
    local r, err = spi.transfer({ 1 }, { clock = 1000 })
    check(r == nil and tostring(err):find("bad parameter") ~= nil, "SPI: 1 kHz refused")
    r, err = spi.transfer({ 1 }, { clock = 200000000 })
    check(r == nil and tostring(err):find("bad parameter") ~= nil, "SPI: 200 MHz refused")
    r, err = spi.transfer(("x"):rep(70000))
    check(r == nil and tostring(err):find("bad parameter") ~= nil, "SPI: 70000 bytes refused")
  end)

  section("effects", function()
    local fx = require "fx"
    local route = fx.route()
    local level = fx.setting("reverb", "level")
    local delay, delay_level = fx.setting("delay", "enabled"), fx.setting("delay", "level")
    fx.set("reverb", "level", 0)        -- (the reverb's bus needed by nothing else)
    fx.set("delay", "enabled", true)
    fx.set("delay", "level", 0.5)
    check(fx.route { { effect = "delay", from = "main", to = "reverb" } } == true,
          "effects: delay to reverb set")
    N.md_tg_keydown(1, 60, 100)
    wait_ms(50)                         -- (chunks played: a NULL bus stopped the kernel)
    N.md_tg_keyup(1, 60)
    check(true, "effects: chunks played")
    fx.route(route)
    fx.set("reverb", "level", level)
    fx.set("delay", "level", delay_level)
    fx.set("delay", "enabled", delay)
  end)

  section("mono", function()
    local cap = N.md_voices_get()
    N.md_voices_set(1)
    S.set(1, "mono", true)
    wait_ms(20)
    for _, n in ipairs { 60, 64, 67 } do
      N.md_tg_keydown(1, n, 100)
      wait_ms(20)
    end
    check(sounding(1) == "67", "mono: one voice, the last key sounds (" .. sounding(1) .. ")")
    N.md_tg_keyup(1, 67)
    wait_ms(20)
    for _, n in ipairs { 60, 64 } do N.md_tg_keyup(1, n) end
    S.set(1, "mono", false)
    N.md_voices_set(cap)
    wait_ms(20)
  end)

  section("transpose", function()
    local voice = ffi.new("uint8_t[156]")
    N.md_tg_voice_get(1, voice)
    local was = voice[144]
    local t = ffi.new("uint8_t[1]", 0)          -- transpose -24
    N.md_tg_voice_write(1, 144, t, 1)
    wait_ms(10)
    N.md_tg_keydown(1, 10, 100)                 -- note -14
    wait_ms(20)
    check(sounding(1) == "", "transpose: below note 0, silent")
    N.md_tg_keyup(1, 10)
    t[0] = was
    N.md_tg_voice_write(1, 144, t, 1)
    wait_ms(10)
  end)

  section("banks", function()
    local voices = require "voices"
    local dir = Dir .. "/banks"
    lfs.mkdir(dir)
    for f in lfs.dir(dir) do os.remove(dir .. "/" .. f) end
    local bank = { "\240\67\0\9\32\0" }
    for i = 1, 4096 do bank[#bank + 1] = "\0" end
    bank[#bank + 1] = "\0\247"
    local C, datafile = require("native").constants, require "datafile"
    check(C.RecoveryOldSuffix == datafile.Old and C.RecoveryTempSuffix == datafile.Tmp,
          "banks: FTP's suffixes are datafile's")
    write(dir .. "/000007_x.syx.md-old", table.concat(bank))
    write(dir .. "/000008_y.syx.old", table.concat(bank))   -- (a user's own)
    local banks = voices.load(dir)
    check(banks.file[7] == "000007_x.syx", "banks: a .md-old only put back")
    check(banks.file[8] == nil and lfs.attributes(dir .. "/000008_y.syx.old") ~= nil,
          "banks: a user's .old left alone")
    for f in lfs.dir(dir) do os.remove(dir .. "/" .. f) end
  end)

  section("old files", function()
    local scripts, datafile = require "scripts", require "datafile"
    -- A user's own NAME.lua.old, beside its NAME.lua or alone (a script
    -- turned off by renaming it): never removed, put back or listed
    local dir = scripts.Dir
    scripts.Dir = "SD:/t_h2old"
    check(scripts.store("a", "return 1\n"), "old files: a script stored")
    for _, name in ipairs { "a", "b" } do
      local f = io.open(scripts.Dir .. "/" .. name .. ".lua.old", "wb")
      f:write("return 0\n")
      f:close()
    end
    check(table.concat(scripts.files(), " ") == "a", "old files: a user's .old is not listed")
    check(scripts.store("a", "return 2\n"), "old files: the script stored again")
    check(datafile.read(scripts.Dir .. "/a.lua.old") == "return 0\n"
          and datafile.read(scripts.Dir .. "/b.lua.old") == "return 0\n", "old files: both left alone")
    for file in lfs.dir(scripts.Dir) do os.remove(scripts.Dir .. "/" .. file) end
    os.remove(scripts.Dir)
    scripts.Dir = dir
  end)

  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
