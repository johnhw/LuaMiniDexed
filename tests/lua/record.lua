-- Test of recording (lua/record.lua, core/recording.h): the modes, a save
-- to the card read back (the header, the length, the samples there), 16-bit,
-- an abort (no file left), a panic's abort, the once mode filling, the loop
-- mode keeping its last seconds, the MIDI file beside the WAV (recmidi.lua),
-- and the errors. Run with the console
-- command "test record". The recorder and the WAV writer are tested on the
-- host too (tests/host/recorder). Each check logs a line only if it fails;
-- the hash covers every check's name and result (never the sound's own
-- values, which depend on timing). Leaves the record settings as they were
-- and removes its files.

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local record = require "record"
local rectake = require "rectake"
local config = require "config"
local fault = require "fault"
local util = require "util"
local smfile = require "tests.smf"
local lfs = require "lfs"

local M = {}

local Folder = "rectest"
local Dir = "SD:/" .. Folder

-- (the defaults, these and t's: not resolved, as the test's are shorter than the shortest)
local Defaults = config.resolve({}).record
local function cfg(t)
  local r = util.copy(Defaults)
  for k, v in pairs({ mode = "once", seconds = 1, target = "SD:", naming = "custom",
                      path = Folder, save_on_stop = false, reserve_mb = 64 }) do r[k] = v end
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

local wait_ms = require("tests.pump").wait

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

local function util_hex(s)
  local t = {}
  for i = 1, #s do t[#t + 1] = ("%02X"):format(s:byte(i)) end
  return table.concat(t, " ")
end

local function exists(path) return lfs.attributes(path) ~= nil end

function M.run(log)
  local check = require("tests.check").new(log)
  local midi = require "midi"
  local info = ffi.new("md_record_info")
  native.md_record_status(info)
  local ch, rate = info.channels, info.rate
  -- of the memory for large blocks, a third stays for the synths' sounds (record.reserve_mb = -1)
  do
    local all = native.md_record_alloc(1e6, 0)
    local some = native.md_record_alloc(1e6, -1)
    check("a third left for others", some < 0.7 * all and some > 0.3 * all, true)
    native.md_record_alloc(0, 0)
  end
  -- (from empty: anything left in the folders, by an earlier run that
  -- stopped or by tests/hw/record.sh, would move the numbers on)
  for _, d in ipairs({ Dir .. "/m", Dir .. "/n", Dir }) do
    for name in (pcall(lfs.dir, d) and lfs.dir(d) or function() end) do
      if name ~= "." and name ~= ".." then os.remove(d .. "/" .. name) end
    end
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
  check("save's file", path, Dir .. "/0001.wav")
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
  check("16: save begun", path, Dir .. "/0002.wav")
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
  check("the name again: refused", select(2, record.save("take one")), Dir .. "/take one is there already")
  check("a bad name", select(2, record.save("../x")), "not a file name: ../x")

  -- An abort: no file, the recording kept
  record.configure(cfg())
  ok, path = record.save()
  check("abort: begun", path, Dir .. "/0003.wav")
  check("abort: asked", record.abort(), true)
  finish_save()
  check("abort: no file", exists(path), false)
  check("abort: the recording kept", math.floor(record.status().seconds * rate + 0.5) == frames, true)
  check("abort: nothing to abort now", select(2, record.abort()), "no save is running")

  -- An abort whose file is not removed: said
  record.save()
  record.abort()
  local problems, status = fault.problem_count, native.md_record_status
  native.md_record_status = function(i)
    status(i)
    if i.save == 4 then i.save_error = -1 end
  end
  finish_save()
  record.poll()
  native.md_record_status = status
  check("abort: its file kept: said", fault.problem_count == problems + 1
    and fault.problems[#fault.problems].text:match("aborted, but not removed") ~= nil, true)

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

  -- A new length while a save runs: once what is held is saved, not if the
  -- save is aborted
  record.configure(cfg())
  record.start()
  wait_ms(100)
  record.stop()
  record.save()
  record.configure(cfg({ seconds = 2 }))
  record.abort()
  finish_save()
  record.poll()
  check("length: waits, the save aborted", record.status().max_seconds .. " " .. record.status().state, "1 held")
  check("length: saved again", record.save(), true)
  finish_save()
  record.poll()
  check("length: then taken", record.status().max_seconds, 2)

  -- Saved while a performance loads: the performance as it ended is beside it all the same
  do
    local performance, sched, synth = require "performance", require "sched", require "synth"
    local pump, S = require("tests.pump"), { pan = synth.get(1, "pan") }
    local cp, from = performance.capture(), performance.where()
    record.configure(cfg({ patch = true }))
    record.start()
    sched.run()
    wait_ms(100)
    record.stop()
    performance.apply_table((function() local t = performance.capture() t.tg[1].pan = S.pan == 20 and 30 or 20 return t end)())
    performance.tick()
    ok, path = record.save()
    check("while one loads: a save begun", tostring(ok) .. tostring(performance.loading()), "truetrue")
    pump.settle(sched.run)
    wait_ms(50)
    sched.run()
    finish_save()
    record.poll()
    check("while one loads: as it ended", exists((tostring(path):gsub("%.wav$", "-end.lua"))), true)
    performance.apply_table(cp, from)
    pump.settle(sched.run)
  end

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

  -- a save aborted: the loop waits, holding it, until it is saved
  wait_until(5000, function() return record.status().recorded > 0.35 end)
  ok, path = record.save()
  record.abort()
  finish_save()
  record.poll()
  check("loop: aborted, no file", exists(path), false)
  wait_ms(50)
  st = record.status()
  check("loop: aborted, still held", st.state .. " " .. math.floor(st.seconds * 1000 + 0.5), "held 300")
  ok, path = record.save()
  finish_save()
  record.poll()
  w = read_wav(path)
  check("loop: saved the second time", w and w.data_bytes, math.floor(0.3 * rate) * ch * 4)
  check("loop: then recording again", record.status().state, "recording")
  -- stop(true): saved, whatever the mode
  wait_until(5000, function() return record.status().recorded > 0.1 end)
  check("stop and save", record.stop(true), true)
  check("stop and save: saving", record.status().state, "saving")
  finish_save()
  record.poll()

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
  if next_auto ~= auto .. "/0001.wav" then log("auto: " .. tostring(next_auto)) end
  check("auto: the next file", next_auto == auto .. "/0001.wav", true)
  -- (it counts on from every session's: looked at beside the main loop, and not waited for)
  do
    local recnumber, jobs, sched, hooks = require "recnumber", require "jobs", require "sched", require "hooks"
    local all = "SD:/recordings/" .. hardware.name()
    local others = { all .. "/old-one/0041.wav", all .. "/old-two/0007.mid", all .. "/old-two/0052-end.lua",
                     all .. "/old-two/notes.txt", all .. "/old-two/12345678901.wav" }
    for _, path in ipairs(others) do
      lfs.mkdirs(path:match("^(.*)/"))
      local f = io.open(path, "wb") f:write("x") f:close()
    end
    hooks.run("storage.changed", "SD:", true)
    check("auto: nobody waits for the look", record.status().next_file, auto .. "/0001.wav")
    check("auto: it goes on", recnumber.looking(), true)
    wait_until(20000, function() sched.run() jobs.tick() return not recnumber.looking() and not jobs.busy() end)
    check("auto: after the highest of any session", record.status().next_file, auto .. "/0042.wav")
    hardware.session_name = "bay-opal"
    check("auto: another session's too", record.status().next_file, all .. "/bay-opal/0042.wav")
    hardware.session_name = "acre-ruby"
    for _, path in ipairs(others) do os.remove(path) lfs.rmdir(path:match("^(.*)/")) end
    hooks.run("storage.changed", "SD:", true)
    wait_until(20000, function() sched.run() jobs.tick() return not recnumber.looking() and not jobs.busy() end)
    check("auto: and asked anew", record.status().next_file, auto .. "/0001.wav")
  end
  record.configure(cfg({ naming = "basic" }))
  check("basic: the next file", record.status().next_file, "SD:/recordings/0001.wav")
  record.configure(cfg({ naming = "custom", path = "../" .. Folder .. "/x y//" }))
  check("custom: a path made safe", record.status().next_file, Dir .. "/x y/0001.wav")
  record.configure(cfg({ naming = "custom", path = Folder .. "/n" }))
  check("custom: the next file", record.status().next_file, Dir .. "/n/0001.wav")
  lfs.mkdirs(Dir .. "/n")
  local f = io.open(Dir .. "/n/0001.wav", "wb") f:write("x") f:close()
  record.start() wait_ms(50) record.stop()
  ok, path = record.save()
  check("custom: one there not overwritten", path, Dir .. "/n/0002.wav")
  finish_save()
  record.poll()
  check("custom: the next after it", record.status().next_file, Dir .. "/n/0003.wav")
  hardware.session_name = session_name
  for _, d in ipairs({ Dir .. "/n" }) do
    for name in lfs.dir(d) do if name ~= "." and name ~= ".." then os.remove(d .. "/" .. name) end end
    lfs.rmdir(d)
  end

  -- MIDI: what came in kept with the sound and saved beside it
  -- (NNNN.mid): notes from a kernel timer (as a USB device brings
  -- them) and a SysEx message, each in the file at its time in the WAV
  do
    local events = require "events"
    local function run_gen(period, n)
      native.test.md_test_midi_gen("umidi1", period, n)
      wait_until(period * n + 500, function()
        events.drain()
        return native.test.md_test_midi_gen("umidi1", period, 0) == 1 and
               record.status().midi >= n
      end)
      events.drain()
    end
    local function read_mid(path)
      local f = io.open(path, "rb")
      if not f then return nil end
      local s = f:read("*a")
      f:close()
      return smfile.parse(s)
    end
    -- (TG1 E.PIANO 1 for it, a sharp onset; its voice put back after)
    local synth = require "synth"
    local voice_before = synth.voice_bytes(1)
    local ext_before, has_ext = synth.voice_ext(1)
    local epiano = ffi.new("uint8_t[156]")
    local k = 0
    for b in require("voices_rom")[11]:gmatch("%x%x") do epiano[k] = tonumber(b, 16); k = k + 1 end
    epiano[155] = 63
    synth.voice_load(1, epiano)
    wait_ms(300)
    record.configure(cfg({ seconds = 2, path = Folder .. "/m" }))
    check("midi: started", record.start(), true)
    wait_ms(100)
    run_gen(150, 6)                     -- on, off, on, off, on, off: 150 ms apart
    local sx = ffi.new("uint8_t[6]", 0xF0, 0x7D, 0x01, 0x02, 0x03, 0xF7)
    native.md_midi_inject("umidi1", sx, 6, 0)
    events.drain()
    wait_ms(100)
    check("midi: kept", record.status().midi, 7)
    record.stop()
    ok, path = record.save()
    check("midi: saved", path, Dir .. "/m/0001.wav")
    finish_save()
    record.poll()
    local smf = read_mid(Dir .. "/m/0001.mid")
    check("midi: the file", smf ~= nil, true)
    if smf then
      check("midi: format 1, a track and one a TG", smf.format .. " " .. #smf.tracks,
            "1 " .. (1 + native.md_tg_count()))
      check("midi: SMPTE 25 fps, 40 ticks", smf.division[1] .. " " .. smf.division[2], "231 40")
      local t = smf.tracks[1]
      check("midi: the track's name", t[1][2], "\255\3\7MIDI in")
      local notes, ons, text, ports, sysex = {}, {}, nil, 0, nil
      for _, e in ipairs(t) do
        local b = e[2]:byte(1)
        if b == 0xFF and e[2]:byte(2) == 1 then text = e[2]:sub(4)
        elseif b == 0xFF and e[2]:byte(2) == 0x21 then ports = ports + 1
        elseif b == 0xF0 then sysex = e
        elseif b < 0xF0 then
          notes[#notes + 1] = e
          if bit.rshift(b, 4) == 9 then ons[#ons + 1] = e[1] end
        end
      end
      check("midi: the port's device", text, "port 0: umidi1")
      check("midi: one port change", ports, 1)
      check("midi: the notes", #notes, 6)
      check("midi: as they came", notes[1] and notes[1][2], "\144\48\100")
      check("midi: the SysEx", sysex and sysex[2], "\240\5\125\1\2\3\247")
      local after = sysex ~= nil and notes[6] ~= nil and sysex[1] >= notes[6][1]
      if not after then
        log(("midi: the SysEx at %s ms, the last note at %s"):format(sysex and sysex[1], notes[6] and notes[6][1]))
      end
      check("midi: the SysEx after the notes", after, true)
      -- evenly apart (150 ms on a Pi; QEMU's sound runs slower than real
      -- time, and the file is in the WAV's time: less there)
      local even = #notes == 6
      local mean = even and (notes[6][1] - notes[1][1]) / 5 or 0
      for i = 2, #notes do
        local gap = notes[i][1] - notes[i - 1][1]
        if math.abs(gap - mean) > 8 then
          even = false
          log(("midi: gap %d ms, the mean %.1f"):format(gap, mean))
        end
      end
      check("midi: evenly apart", even, true)
      -- the first note's onset in the WAV: its event, give or take a chunk
      -- or two (QEMU's timing is looser than a Pi's)
      local w = read_wav(Dir .. "/m/0001.wav")
      if w and ons[1] then
        local n = math.floor(#w.data / 4)
        local buf = ffi.new("float[?]", n)
        ffi.copy(buf, w.data, n * 4)
        -- (the onset: the first sample well over what came before the note,
        -- 20 ms before its event: a quiet voice over another's tail is
        -- found as a loud one over silence)
        local pre_end = math.max(math.floor((ons[1] - 20) * w.rate / 1000), 1) * w.channels
        local pre = 0
        for i = 0, math.min(pre_end, n) - 1 do pre = math.max(pre, math.abs(buf[i])) end
        local onset = nil
        for i = pre_end, n - 1 do
          if math.abs(buf[i]) > 1.5 * pre + 1e-6 then onset = math.floor(i / w.channels) break end
        end
        local ms = onset and onset * 1000 / w.rate or -1
        local near = onset ~= nil and math.abs(ms - ons[1]) <= 8
        if not near then
          log(("midi: the note at %d ms, its onset at %.1f ms"):format(ons[1], ms))
          local line = {}
          for t0 = 200, 420, 10 do
            local p = 0
            for k = math.floor(t0 * w.rate / 1000) * w.channels, math.min(math.floor((t0 + 10) * w.rate / 1000) * w.channels, n) - 1 do
              p = math.max(p, math.abs(buf[k]))
            end
            line[#line + 1] = ("%d:%.0e"):format(t0, p)
          end
          log("midi: levels " .. table.concat(line, " "))
          for tg = 1, native.md_tg_count() do
            local st = synth.tg_state(tg)
            log(("midi: TG%d ch %s vol %s %s"):format(tg, tostring(st.channel), tostring(st.volume), tostring(synth.voice_name(tg))))
          end
        end
        check("midi: the first note sounds as it is in the file", near, true)
        check("midi: within the WAV", t[#t][1] <= #w.data / 4 / w.channels * 1000 / w.rate, true)
      end
    end

    -- TG 1's track: the same notes (no hooks: as they came), each at its
    -- input's time or a little after (when Lua gave it to the TG: a few ms
    -- in QEMU, as the main loop runs)
    local function notes_of(track)
      local l = {}
      for _, e in ipairs(track or {}) do
        local b = e[2]:byte(1)
        if b < 0xF0 and (bit.rshift(b, 4) == 8 or bit.rshift(b, 4) == 9) then l[#l + 1] = e end
      end
      return l
    end
    if smf then
      local ins, tg1 = notes_of(smf.tracks[1]), notes_of(smf.tracks[2])
      check("midi: TG 1's track", smf.tracks[2] and smf.tracks[2][1][2], "\255\3\4TG 1")
      check("midi: TG 1's notes", #tg1, 6)
      local same = #tg1 == #ins
      for i = 1, math.min(#tg1, #ins) do
        if tg1[i][2]:byte(2) ~= ins[i][2]:byte(2) or math.abs(tg1[i][1] - ins[i][1]) > 8 then
          same = false
          log(("midi: in %d ms %s, TG 1 %d ms %s"):format(ins[i][1], util_hex(ins[i][2]), tg1[i][1], util_hex(tg1[i][2])))
        end
      end
      check("midi: TG 1's notes as they came, when they came", same, true)
    end
    -- the patch: the performance at the start, a performance file
    do
      local f = io.open(Dir .. "/m/0001.lua", "rb")
      local text = f and f:read("*a")
      if f then f:close() end
      check("patch: the file", text ~= nil, true)
      local root = text and require("perffile").run(text, "patch")
      local hex = root and root.tg and root.tg[1] and root.tg[1].voice_data
      local name = ""
      if type(hex) == "string" then
        local bytes = {}
        for b in hex:gmatch("%x%x") do bytes[#bytes + 1] = tonumber(b, 16) end
        for k = 146, 155 do name = name .. string.char(bytes[k] or 32) end
      end
      check("patch: TG 1's voice as it was", name, "E.PIANO 1 ")
    end

    -- After Lua: a hook moves the notes up an octave, and midi.play delays
    -- one 50 ms: TG 1's track has what TG 1 was given
    local hooks = require "hooks"
    hooks.on("midi.in", function(device, data, n)
      if n >= 3 and bit.band(data[0], 0xE0) == 0x80 then data[1] = data[1] + 12 end
    end, "rectest")
    record.start()
    wait_ms(100)
    run_gen(150, 2)                     -- 48 on, off: 60 to TG 1
    midi.play(0x90, 72, 90, 50)         -- 72, 50 ms later
    wait_ms(150)
    midi.play(0x80, 72, 0)
    wait_ms(100)
    hooks.off("midi.in", "rectest")
    record.stop()
    local pan = synth.get(1, "pan")
    synth.set(1, "pan", 20)
    ok, path = record.save()
    synth.set(1, "pan", pan)
    check("after Lua: saved", path, Dir .. "/m/0002.wav")
    check("a save: its note", exists("SD:/" .. rectake.Unfinished), true)
    finish_save()
    check("a save: the note has gone", exists("SD:/" .. rectake.Unfinished), false)
    record.poll()
    smf = read_mid(Dir .. "/m/0002.mid")
    if smf then
      local ins, tg1 = notes_of(smf.tracks[1]), notes_of(smf.tracks[2])
      local keys = {}
      for _, e in ipairs(tg1) do keys[#keys + 1] = e[2]:byte(2) end
      check("after Lua: in, as it came", #ins == 2 and ins[1][2]:byte(2) == 48, true)
      check("after Lua: TG 1, as Lua gave it", table.concat(keys, " "), "60 60 72 72")
      local gap = #tg1 == 4 and tg1[3][1] - tg1[2][1] or -1
      if gap < 45 or gap > 75 then log(("after Lua: the delayed note %d ms after"):format(gap)) end
      check("after Lua: the delayed note 50 ms later", gap >= 45 and gap <= 75, true)
    else
      check("after Lua: the file", false, true)
    end

    synth.voice_load(1, voice_before, has_ext and ext_before or nil)

    -- record.midi off: no MIDI file
    record.configure(cfg({ seconds = 2, path = Folder .. "/m", midi = "off" }))
    record.start()
    run_gen(50, 2)
    record.stop()
    check("midi off: none kept", record.status().midi, 0)
    ok, path = record.save()
    finish_save()
    record.poll()
    check("midi off: no file", exists(Dir .. "/m/0003.mid"), false)

    -- Loop: what the WAV keeps (the last 0.5 s of 1.4 s of notes); the
    -- next save follows with no message twice
    record.configure(cfg({ mode = "loop", seconds = 0.5, path = Folder .. "/m" }))
    run_gen(100, 14)
    ok, path = record.save()
    finish_save()
    record.poll()
    smf = read_mid(Dir .. "/m/0004.mid")
    local w = read_wav(Dir .. "/m/0004.wav")
    local kept, inside = 0, true
    if smf and w then
      local len = #w.data / 4 / w.channels * 1000 / w.rate
      for _, e in ipairs(smf.tracks[1]) do
        if e[2]:byte(1) < 0xF0 then
          kept = kept + 1
          if e[1] < 0 or e[1] > len then inside = false end
        end
      end
    end
    -- (0.5 s of the WAV: 5 of them on a Pi, more in QEMU's slow time)
    if kept < 3 or kept > 11 then log(("midi: loop: %d kept"):format(kept)) end
    check("midi: loop: the last 0.5 s kept", kept >= 3 and kept <= 11, true)
    check("midi: loop: within the WAV", inside, true)
    check("midi: loop: kept again from empty", record.status().midi, 0)
    -- record.midi "in" or "out" only
    local function take(t)
      record.configure(cfg(t))
      record.start()
      wait_ms(50)
      run_gen(50, 2)
      wait_ms(100)                      -- (the last event inside the window)
      record.stop()
      local ok2, p2 = record.save()
      finish_save()
      record.poll()
      return ok2, p2
    end
    take({ seconds = 2, path = Folder .. "/m", midi = "in" })
    -- (after a loop: the recorder itself once and 2 s, not left looping)
    local ri = ffi.new("md_record_info")
    native.md_record_status(ri)
    check("once after a loop: the recorder's mode and length", ri.loop .. " " .. ri.limit, "0 " .. 2 * rate)
    smf = read_mid(Dir .. "/m/0005.mid")
    check("midi in: the input's track only", smf and (#smf.tracks .. " " .. smf.tracks[1][1][2]),
          "1 \255\3\7MIDI in")
    take({ seconds = 2, path = Folder .. "/m", midi = "out" })
    smf = read_mid(Dir .. "/m/0006.mid")
    check("midi out: the TGs' tracks only", smf and (#smf.tracks .. " " .. smf.tracks[1][1][2]),
          native.md_tg_count() .. " \255\3\4TG 1")
    local outn = smf and #notes_of(smf.tracks[1])
    if outn ~= 2 and smf then
      for t = 1, math.min(#smf.tracks, 4) do
        local l = {}
        for _, e in ipairs(smf.tracks[t]) do l[#l + 1] = e[1] .. ":" .. util_hex(e[2]):sub(1, 8) end
        log(("midi out: track %d: %s"):format(t, table.concat(l, " ")))
      end
      local h = ffi.new("md_record_info")
      native.md_record_status(h)
      log(("midi out: held %d +%d, the log %d"):format(h.held_start, h.frames, native.md_record_tg_log_count()))
      local nlog = native.md_record_tg_log_count()
      local lg = ffi.new("md_tg_logged[?]", math.max(nlog, 1))
      nlog = native.md_record_tg_log_read(lg, nlog)
      local l = {}
      for k = 0, nlog - 1 do l[#l + 1] = ("%d/%d/%d@%.0f"):format(lg[k].kind, lg[k].tg, lg[k].a, lg[k].frame) end
      log("midi out: logged " .. table.concat(l, " ") .. " clock " .. tostring(h.clock))
      local st2 = record.status()
      log(("midi out: mode %s max %.2f s, loop %d limit %d, state %s"):format(st2.mode, st2.max_seconds, h.loop, h.limit, st2.state))
    end
    check("midi out: TG 1's notes", outn, 2)

    -- record.audio off: no WAV; the MIDI file and the patch at once,
    -- numbered as the rest
    record.configure(cfg({ seconds = 2, path = Folder .. "/m", audio = false }))
    check("no audio: the next file", record.status().next_file, Dir .. "/m/0007.mid")
    record.start()
    wait_ms(50)
    run_gen(50, 2)
    wait_ms(100)
    record.stop()
    synth.set(1, "pan", 20)
    ok, path = record.save()
    synth.set(1, "pan", pan)
    check("no audio: saved at once", tostring(ok) .. " " .. tostring(path) .. " " .. record.status().state,
          "true " .. Dir .. "/m/0007.mid saved")
    check("no audio: no WAV", exists(Dir .. "/m/0007.wav"), false)
    check("no audio: the patch", exists(Dir .. "/m/0007.lua"), true)
    check("no audio: and as it is at the save", exists(Dir .. "/m/0007-end.lua"), true)
    check("after Lua: both patches", tostring(exists(Dir .. "/m/0002.lua")) .. tostring(exists(Dir .. "/m/0002-end.lua")), "truetrue")
    smf = read_mid(Dir .. "/m/0007.mid")
    check("no audio: the notes", smf and #notes_of(smf.tracks[1]), 2)
    check("no audio: numbered on", record.status().next_file, Dir .. "/m/0008.mid")
    -- loop: saved at once, recording again
    record.configure(cfg({ mode = "loop", seconds = 0.5, path = Folder .. "/m", audio = false }))
    wait_until(3000, function() return record.status().recorded > 0.3 end)
    ok, path = record.save()
    check("no audio: loop: saved, recording again", tostring(ok) .. " " .. tostring(path) .. " " ..
          record.status().state, "true " .. Dir .. "/m/0008.mid recording")
    -- a note and the sustain pedal still held at the end: let go there, in
    -- the input's track and TG 1's
    record.configure(cfg({ seconds = 2, path = Folder .. "/m", audio = false }))
    record.start()
    wait_ms(50)
    native.md_midi_inject("umidi1", ffi.new("uint8_t[3]", 0xB0, 64, 127), 3, 0)
    run_gen(50, 1)                      -- (a note on, 48)
    wait_ms(100)
    record.stop()
    record.save()
    native.md_midi_inject("umidi1", ffi.new("uint8_t[3]", 0x80, 48, 0), 3, 0)
    native.md_midi_inject("umidi1", ffi.new("uint8_t[3]", 0xB0, 64, 0), 3, 0)
    events.drain()
    smf = read_mid(Dir .. "/m/0009.mid")
    local function ending(track)                -- (the last two messages: no meta events)
      local msgs = {}
      for _, e in ipairs(track) do if e[2]:byte(1) < 0xF0 then msgs[#msgs + 1] = e end end
      local l = {}
      for i = math.max(#msgs - 1, 1), #msgs do l[#l + 1] = util_hex(msgs[i][2]) end
      local on = notes_of(track)[1]
      return table.concat(l, " ") .. ((on and msgs[#msgs][1] > on[1]) and " after" or " before")
    end
    check("held at the end: the input let go", smf and ending(smf.tracks[1]), "80 30 40 B0 40 00 after")
    check("held at the end: TG 1 let go", smf and smf.tracks[2] and ending(smf.tracks[2]):gsub("^8%x", "8x"):gsub(" B%x", " Bx"),
          "8x 30 40 Bx 40 00 after")
    -- nothing at all to save
    record.configure(cfg({ seconds = 2, path = Folder .. "/m", audio = false, midi = "off", patch = false }))
    record.start()
    wait_ms(50)
    record.stop()
    check("no audio, MIDI or patch: nothing to save", select(2, record.save()),
          "nothing to save (record.audio, record.midi and record.patch are off)")

    for name in lfs.dir(Dir .. "/m") do
      if name ~= "." and name ~= ".." then os.remove(Dir .. "/m/" .. name) end
    end
    lfs.rmdir(Dir .. "/m")
  end

  -- The same button again and again loses nothing: it stops, saves, starts (P6 lost a take of 2:37 so)
  do
    record.configure(cfg({ mode = "off" }))     -- (nothing held)
    record.configure(cfg({ mode = "once", seconds = 2, midi = "off", patch = false }))
    check("button: starts", record.toggle() and record.status().state, "recording")
    wait_ms(50)
    check("button: stops", record.toggle() and record.status().state, "held")
    local held = record.status().seconds
    check("button: unsaved", held > 0 and record.unsaved() == held, true)
    check("button: saves what is held", record.toggle() and record.status().state, "saving")
    finish_save()
    record.poll()
    check("button: saved", record.status().state, "saved")
    check("button: nothing unsaved", record.unsaved(), nil)
    check("button: starts again", record.toggle() and record.status().state, "recording")
    record.stop()
    record.configure(cfg({ mode = "off" }))
  end

  -- The room there is: by the volume's free space, or by the memory
  do
    local kb = native.md_fs_free_kb("SD:")
    check("room: the card knows", kb > 1000, true)
    check("room: no such volume", native.md_fs_free_kb("NOPE:") + native.md_fs_free_kb("USB3:") + native.md_fs_free_kb(nil), -3)
    local f = io.open(Dir .. "/fill", "wb") f:write(("x"):rep(1048576)) f:close()
    check("room: it goes down with a file", kb - native.md_fs_free_kb("SD:") >= 1024, true)
    os.remove(Dir .. "/fill")
    record.configure(cfg())
    check("room: as the memory is", record.status().room, 1)
    local real, free, said = native.md_fs_free_kb, nil, nil
    local menus = require "display"
    local message = menus.message
    native.md_fs_free_kb = function() return free end
    menus.message = function(_, a, b) said = tostring(a) .. " / " .. tostring(b) end
    free = record.KeepFreeKB + 100
    local i = ffi.new("md_record_info")
    native.md_record_status(i)
    check("room: as the card is", math.abs(record.status().room - 100 * 1024 / (i.rate * i.channels * 4)) < 1e-6, true)
    record.start()
    check("room: said at the start", said, "Recording / Room: 0 s")
    record.stop() record.abort()
    finish_save() record.poll()
    record.configure(cfg({ mode = "loop" }))
    check("room: a loop has none", record.status().room, nil)
    native.md_fs_free_kb, menus.message = real, message
  end

  -- Every setting is taken as it is set
  for _, s in ipairs({ { "record.source", "dry" }, { "record.midi", "off" }, { "record.patch", false },
                       { "record.audio", false } }) do
    check("set " .. s[1], config.set(s[1], s[2]), "live")
    config.set(s[1], nil)
  end
  config.set("record.audio", false)
  check("set: taken", record.status().next_file and record.status().next_file:match("%.%a+$"), ".mid")
  config.set("record.audio", nil)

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

  return check.done()
end

return M
