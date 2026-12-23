-- Test of recording (lua/record.lua, core/recording.h): the modes, a save
-- to the card read back (the header, the length, the samples there), 16-bit,
-- an abort (no file left), a panic's abort, the once mode filling, the loop
-- mode keeping its last seconds, and the errors. Run with the console
-- command "test record". The recorder and the WAV writer are tested on the
-- host too (tests/host/recorder). Each check logs a line only if it fails;
-- the hash covers every check's name and result (never the sound's own
-- values, which depend on timing). Leaves the record settings as they were
-- and removes its files.

local ffi = require "ffi"
local native = require "native"
local record = require "record"
local config = require "config"
local lfs = require "lfs"
local hash = require "tests.hash"

local M = {}

local Folder = "rectest"
local Dir = "SD:/" .. Folder

local function cfg(t)
  local r = { mode = "once", seconds = 1, format = "float", target = "SD:", naming = "custom",
              path = Folder, save_on_stop = false, abort_on_panic = true, reserve_mb = 16 }
  for k, v in pairs(t or {}) do r[k] = v end
  return { record = r }
end

-- Waits until fn() is true, at most ms; whether it became true
local function wait_until(ms, fn)
  local t0 = tonumber(native.md_clock_us())
  while not fn() do
    if tonumber(native.md_clock_us()) - t0 > ms * 1000 then return false end
  end
  return true
end

local function wait_ms(ms)
  local t0 = tonumber(native.md_clock_us())
  while tonumber(native.md_clock_us()) - t0 < ms * 1000 do end
end

-- A save run to its end, as the main loop would (a slice at a time)
local function finish_save()
  local t0 = tonumber(native.md_clock_us())
  while native.test.md_test_record_slice() == 1 do
    if tonumber(native.md_clock_us()) - t0 > 30e6 then return false end
  end
  return true
end

local function u32(s, at) local a, b, c, d = s:byte(at, at + 3); return a + b * 256 + c * 65536 + d * 16777216 end
local function u16(s, at) local a, b = s:byte(at, at + 1); return a + b * 256 end

-- The file's header: { format, channels, rate, bits, data_at, data_bytes, size }, or nil
local function read_wav(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  if #s < 1024 or s:sub(1, 4) ~= "RIFF" or s:sub(9, 12) ~= "WAVE" then return nil end
  local w = { size = #s, riff = u32(s, 5) }
  local at = 13
  while at + 8 <= #s + 1 do
    local id, n = s:sub(at, at + 3), u32(s, at + 4)
    if id == "bext" then
      w.bext = true
      w.description = s:sub(at + 8, at + 8 + 255):gsub("%z.*", "")
      w.time_reference = u32(s, at + 8 + 338) + u32(s, at + 8 + 342) * 4294967296
    elseif id == "fmt " then
      w.format, w.channels, w.rate, w.bits = u16(s, at + 8), u16(s, at + 10), u32(s, at + 12), u16(s, at + 22)
    elseif id == "data" then
      w.data_at, w.data_bytes = at + 8 - 1, n     -- (from 0)
      w.data = s:sub(at + 8, at + 8 + n - 1)
      break
    end
    at = at + 8 + n
  end
  return w
end

-- The loudest sample of a float file's data
local function float_peak(data)
  local n = math.floor(#data / 4)
  local buf = ffi.new("float[?]", n)
  ffi.copy(buf, data, n * 4)
  local peak = 0
  for i = 0, n - 1 do
    local v = math.abs(buf[i])
    if v > peak then peak = v end
  end
  return peak
end

-- A float file's energy (mean square) from t0 to t1 seconds
local function float_energy(w, t0, t1)
  local n = math.floor(#w.data / 4)
  local buf = ffi.new("float[?]", n)
  ffi.copy(buf, w.data, n * 4)
  local a, b = math.floor(t0 * w.rate) * w.channels, math.min(math.floor(t1 * w.rate) * w.channels, n)
  local e = 0
  for i = a, b - 1 do e = e + buf[i] * buf[i] end
  return e / math.max(b - a, 1)
end

local function exists(path) return lfs.attributes(path) ~= nil end

function M.run(log)
  local h = hash.new()
  local count, failed = 0, 0
  local function check(name, got, want)
    count = count + 1
    if got ~= want then
      failed = failed + 1
      log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
    h:add(name):add(tostring(got))
  end
  local midi = require "midi"
  local info = ffi.new("md_record_info")
  native.md_record_status(info)
  local ch, rate = info.channels, info.rate
  for name in (pcall(lfs.dir, Dir) and lfs.dir(Dir) or function() end) do
    if name:match("%.wav$") then os.remove(Dir .. "/" .. name) end
  end

  -- Once, a second
  record.configure(cfg())
  local st = record.status()
  check("once: mode", st.mode, "once")
  check("once: idle", st.state, "idle")
  check("once: a second", st.max_seconds, 1)
  local ok, why = record.save()
  check("nothing to save", tostring(ok) .. " " .. tostring(why), "nil nothing recorded")
  ok, why = record.stop()
  check("nothing to stop", why, "not recording")

  check("started", record.start(), true)
  check("recording", record.status().state, "recording")
  midi.note_on(1, 69, 100)
  wait_ms(300)
  midi.note_off(1, 69)
  check("stopped", record.stop(), true)
  st = record.status()
  check("held", st.state, "held")
  if not (st.seconds > 0.05 and st.seconds < 1.5) then log("held " .. st.seconds .. " s") end
  check("some 0.3 s held", st.seconds > 0.05 and st.seconds < 1.5, true)
  check("the note recorded", st.peak > 0.00001, true)
  local frames = math.floor(st.seconds * rate + 0.5)

  -- Saved, read back
  local path
  ok, path = record.save()
  check("save begun", ok, true)
  check("save's file", path, Dir .. "/recording-0001.wav")
  check("saving", record.status().state, "saving")
  check("a second save refused", select(2, record.save()), "a save is running")
  check("no start while saving", select(2, record.start()), "a save is running")
  check("save finished", finish_save(), true)
  record.poll()                         -- (as record.PollMs would)
  st = record.status()
  check("saved", st.state, "saved")
  check("the file named", st.file, path)
  local w = read_wav(path)
  check("float: a WAV file", w ~= nil, true)
  if w then
    check("float: format 3 (or extensible)", w.format == 3 or w.format == 0xFFFE, true)
    check("float: channels", w.channels, ch)
    check("float: rate", w.rate, rate)
    check("float: 32 bits", w.bits, 32)
    check("float: data at 1024", w.data_at, 1024)
    check("float: a bext chunk", w.bext, true)
    check("float: its description", w.description ==
          ("MiniDexed recording, mix, %s, %s"):format(require("hardware").name(), require("hardware").session_name), true)
    check("float: the frames held", w.data_bytes == frames * ch * 4, true)
    check("float: RIFF's size", w.riff == w.size - 8, true)
    check("float: the size", w.size == 1024 + frames * ch * 4, true)
    check("float: the note in the file", float_peak(w.data) > 0.00001, true)
  end

  -- 16-bit, the same recording again (the format alone changed: kept)
  record.configure(cfg({ format = "16" }))
  check("16: still held", record.status().state, "saved")
  ok, path = record.save()
  check("16: save begun", path, Dir .. "/recording-0002.wav")
  finish_save()
  w = read_wav(path)
  check("16: a WAV file", w ~= nil, true)
  if w then
    check("16: PCM", w.format == 1 or w.format == 0xFFFE, true)
    check("16: 16 bits", w.bits, 16)
    check("16: half the bytes", w.data_bytes == frames * ch * 2, true)
  end
  check("a name given", select(2, record.save("take one")), Dir .. "/take one.wav")
  finish_save()
  check("the named file", exists(Dir .. "/take one.wav"), true)
  check("a bad name", select(2, record.save("../x")), "not a file name: ../x")

  -- An abort: no file, the recording kept
  record.configure(cfg())
  ok, path = record.save()
  check("abort: begun", path, Dir .. "/recording-0003.wav")
  check("abort: asked", record.abort(), true)
  finish_save()
  check("abort: no file", exists(path), false)
  check("abort: the recording kept", math.floor(record.status().seconds * rate + 0.5) == frames, true)
  check("abort: nothing to abort now", select(2, record.abort()), "no save is running")

  -- A panic aborts a save
  ok, path = record.save()
  native.md_midi_panic(ffi.new("uint8_t[3]", 0xB0, 123, 0), 3)
  finish_save()
  check("panic: no file", exists(path), false)
  record.configure(cfg({ abort_on_panic = false }))
  ok, path = record.save()
  native.md_midi_panic(ffi.new("uint8_t[3]", 0xB0, 123, 0), 3)
  finish_save()
  check("panic: not with abort_on_panic false", exists(path), true)

  -- Once, filling the memory
  record.configure(cfg({ seconds = 0.2 }))
  record.start()
  check("full: in time", wait_until(5000, function() return record.status().state == "full" end), true)
  st = record.status()
  check("full", st.state, "full")
  check("full: 0.2 s", math.floor(st.seconds * 1000 + 0.5), 200)
  check("full: a stop", record.stop(), true)
  check("full: held after the stop", record.status().state, "full")

  -- Loop: always recording, the last 0.3 s kept
  record.configure(cfg({ mode = "loop", seconds = 0.3 }))
  check("loop: recording at once", record.status().state, "recording")
  check("loop: wrapped in time", wait_until(5000, function() return record.status().recorded > 0.7 end), true)
  check("loop: 0.3 s held", math.floor(record.status().seconds * 1000 + 0.5), 300)
  ok, path = record.save()
  check("loop: saved", ok, true)
  finish_save()
  record.poll()
  w = read_wav(path)
  check("loop: the last 0.3 s", w and w.data_bytes, math.floor(0.3 * rate) * ch * 4)
  check("loop: recording again", record.status().state, "recording")
  -- the next save: from empty, so it follows the last with no overlap
  -- (its time reference past the last's end; the gap, the save's time)
  local ref1 = w and w.time_reference
  check("loop: refilled in time", wait_until(5000, function() return record.status().recorded > 0.35 end), true)
  ok, path = record.save()
  finish_save()
  record.poll()
  local w2 = read_wav(path)
  local ref2 = w2 and w2.time_reference
  if ref1 and ref2 and not (ref2 >= ref1 + math.floor(0.3 * rate)) then
    log(("loop: references %d then %d"):format(ref1, ref2))
  end
  check("loop: the next save follows, no overlap", ref1 ~= nil and ref2 ~= nil and ref2 >= ref1 + math.floor(0.3 * rate), true)
  check("loop: not long after", ref1 ~= nil and ref2 ~= nil and ref2 < ref1 + 10 * rate, true)

  -- Dry: before the effects. A short note into a long reverb; here the
  -- file is made and not silent (QEMU's effects make no tail to compare:
  -- tests/hw/record.sh compares the mix's tail with the dry's on a Pi)
  local synth = require "synth"
  local fx = require "fx"
  local before = { send = synth.tg_state(1).reverb_send, size = fx.get("reverb", "size"),
                   level = fx.get("reverb", "level"), enabled = fx.get("reverb", "enabled") }
  synth.param(1, "reverb_send", 99)
  fx.set("reverb", "size", 1)
  fx.set("reverb", "level", 4)
  fx.set("reverb", "enabled", 1)
  for _, source in ipairs({ "mix", "dry" }) do
    record.configure(cfg({ seconds = 1, source = source }))
    wait_ms(1500)                       -- (the last tail gone)
    record.start()
    check(source .. ": what it takes", record.status().source, source)
    midi.note_on(1, 69, 127)
    wait_ms(150)
    midi.note_off(1, 69)
    wait_until(5000, function() return record.status().state == "full" end)
    ok, path = record.save(source)
    finish_save()
    record.poll()
    w = read_wav(path)
    check(source .. ": saved", w ~= nil, true)
    if w then
      local head = float_energy(w, 0, 0.2)
      if head == 0 then log(source .. ": silent at the start") end
      check(source .. ": not silent", head > 0, true)
    end
  end
  synth.param(1, "reverb_send", before.send)
  for _, p in ipairs({ "size", "level", "enabled" }) do fx.set("reverb", p, before[p]) end
  record.configure(cfg())

  -- The names: auto (the Pi's name and the session's words), basic, custom;
  -- the next file shown; a file put there since is not overwritten
  local hardware = require "hardware"
  local session_name = hardware.session_name
  check("session: 16 hex digits", hardware.session and #hardware.session == 16 and
        hardware.session:match("^%x+$") ~= nil, true)
  check("session: two words", session_name and session_name:match("^%a+%-%a+$") ~= nil, true)
  check("session: its words from its bits", session_name ==
        require("words").of(tonumber(hardware.session:sub(-6), 16) % 4194304, 2), true)
  hardware.session_name = "acre-ruby"   -- (a known session, for the names)
  record.configure(cfg({ naming = "auto" }))
  local auto = "SD:/recordings/" .. hardware.name() .. "/acre-ruby"
  local next_auto = record.status().next_file
  if next_auto ~= auto .. "/recording-0001.wav" then log("auto: " .. tostring(next_auto)) end
  check("auto: the next file", next_auto == auto .. "/recording-0001.wav", true)
  record.configure(cfg({ naming = "basic" }))
  check("basic: the next file", record.status().next_file, "SD:/recordings/recording-0001.wav")
  record.configure(cfg({ naming = "custom", path = "../" .. Folder .. "/x y//" }))
  check("custom: a path made safe", record.status().next_file, Dir .. "/x y/recording-0001.wav")
  record.configure(cfg({ naming = "custom", path = Folder .. "/n" }))
  check("custom: the next file", record.status().next_file, Dir .. "/n/recording-0001.wav")
  lfs.mkdirs(Dir .. "/n")
  local f = io.open(Dir .. "/n/recording-0001.wav", "wb") f:write("x") f:close()
  record.start() wait_ms(50) record.stop()
  ok, path = record.save()
  check("custom: one there not overwritten", path, Dir .. "/n/recording-0002.wav")
  finish_save()
  record.poll()
  check("custom: the next after it", record.status().next_file, Dir .. "/n/recording-0003.wav")
  hardware.session_name = session_name
  for _, d in ipairs({ Dir .. "/n" }) do
    for name in lfs.dir(d) do if name ~= "." and name ~= ".." then os.remove(d .. "/" .. name) end end
    lfs.rmdir(d)
  end

  -- Off
  record.configure(cfg({ mode = "off" }))
  check("off", record.status().state, "off")
  check("off: no start", select(2, record.start()), "recording is off (record.mode)")

  -- Put back
  for name in lfs.dir(Dir) do
    if name ~= "." and name ~= ".." then os.remove(Dir .. "/" .. name) end
  end
  lfs.rmdir(Dir)
  check("cleaned up", exists(Dir), false)
  record.configure(config.current or config.resolve({}))

  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
