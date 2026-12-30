-- Test of recordings written while they are played (record.save = "background": lua/rectake.lua, core/takewriter.h).
-- Run with the console command "test rectake". The main loop waits for the test, so the test does the writer's
-- steps itself (pump). The writer alone, and the power cut at every moment, are tested on the host (tests/host/takes).
-- Each check logs a line only if it fails. Leaves the record settings as they were and removes its files.

local ffi = require "ffi"
local native = require "native"
local config = require "config"
local fault = require "fault"
local hooks = require "hooks"
local jobs = require "jobs"
local lfs = require "lfs"
local record = require "record"
local synth = require "synth"
local rectake = require "rectake"
local util = require "util"

local M = {}

local Folder = "taketest"
local Dir = "SD:/" .. Folder
local Note = "SD:/" .. rectake.Unfinished

local Defaults = config.resolve({}).record
local function cfg(t)
  local r = util.copy(Defaults)
  for k, v in pairs({ save = "background", mode = "once", seconds = 1, target = "SD:", naming = "custom",
                      path = Folder, reserve_mb = 64 }) do r[k] = v end
  for k, v in pairs(t or {}) do r[k] = v end
  return { record = r }
end

local function now() return tonumber(native.md_clock_us()) end

-- What the writer's task and the main loop do meanwhile, for ms or until fn() is true
local function pump(ms, fn)
  local t0 = now()
  repeat
    native.test.md_test_record_slice()
    record.poll()
    jobs.tick()
    if fn and fn() then return true end
  until now() - t0 > ms * 1000
  return false
end
local info = ffi.new("md_record_info")
local function total() native.md_record_status(info) return info.total end
-- (by the recorder's clock: the host kernel's sound is slower than its time). Played: with the writer at work, or without
local function played(seconds, still)
  local to = total() + seconds * info.rate
  if still then
    local t0 = now()
    while total() < to and now() - t0 < 60e6 do end
  else
    pump(60000, function() return total() >= to end)
  end
end
local function settled() return not rectake.busy() and not jobs.busy() end

local function u32(s, at) local a, b, c, d = s:byte(at, at + 3); return a + b * 256 + c * 65536 + d * 16777216 end

-- { size, frames (as its header says), at (its time reference), peak }
local function wav(path)
  local f = io.open(path, "rb")
  if not f then return {} end
  local s = f:read("*a")
  f:close()
  if #s < 1024 or s:sub(1, 4) ~= "RIFF" or s:sub(1017, 1020) ~= "data" then return {} end
  local bytes = u32(s, 1021)
  local w = { size = #s, frames = bytes / (s:byte(23) * s:byte(35) / 8), peak = 0 }
  local bext = s:find("bext", 1, true)
  w.at = bext and u32(s, bext + 8 + 338) or -1
  if s:byte(35) == 32 then
    local buf = ffi.new("float[?]", bytes / 4)
    ffi.copy(buf, s:sub(1025, 1024 + bytes), math.min(bytes, #s - 1024))
    for i = 0, bytes / 4 - 1 do w.peak = math.max(w.peak, math.abs(buf[i])) end
  end
  return w
end

local function size(path) return lfs.attributes(path, "size") or -1 end

local function clean()
  pcall(function()
    for name in lfs.dir(Dir) do if name ~= "." and name ~= ".." then os.remove(Dir .. "/" .. name) end end
  end)
end

function M.run(log)
  local check = require("tests.check").new(log)
  local midi = require "midi"
  local buffer = record.BackgroundMB
  total()
  local frame = info.channels * 4
  lfs.mkdirs(Dir)
  clean()

  -- Once: written as it is recorded
  record.configure(cfg())
  check("once: idle", record.status().state, "idle")
  check("once: nothing to stop", select(2, record.stop()), "not recording")
  check("once: nothing to save", select(2, record.save()), "nothing recorded")
  check("once: started", record.start(), true)
  check("once: recording", record.status().state, "recording")
  check("once: its file", record.status().writing, Dir .. "/0001.wav")
  check("once: the next one's", record.status().next_file, Dir .. "/0002.wav")
  midi.note_on(1, 69, 100)
  native.md_audio_peak(1, 1)
  check("once: on the card while it goes on", pump(30000, function() return record.status().seconds > 1.5 end)
        and size(Dir .. "/0001.wav") > 1024 + 48000, true)
  check("once: heard meanwhile", native.md_audio_peak(1, 1) > 0, true)
  midi.note_off(1, 69)
  check("once: over record.seconds", record.status().state, "recording")
  check("once: a save", select(2, record.save()), "it is saved as it is recorded: a stop ends it")
  check("once: an abort", select(2, record.abort()), "it is written as it plays: record.stop ends it")
  native.md_midi_panic(ffi.new("uint8_t[3]", 0xB0, 123, 0), 3)
  pump(50)
  check("once: a panic", record.status().state, "recording")
  -- (a change of the setting: from the next)
  record.configure(cfg({ save = "stop" }))
  check("once: another way of saving waits", record.status().state, "recording")
  record.configure(cfg())
  local seconds = record.status().seconds
  check("once: stopped", record.stop(), true)
  check("once: being finished", record.status().state, "saving")
  check("once: finished", pump(20000, settled), true)
  check("once: saved", record.status().state, "saved")
  check("once: the file named", record.status().file, Dir .. "/0001.wav")
  local w = wav(Dir .. "/0001.wav")
  check("once: whole", w.frames and math.abs(w.frames / info.rate - seconds) < 0.3, true)
  check("once: its size", w.size == 1024 + (w.frames or 0) * frame, true)
  check("once: the note is in it", (w.peak or 0) > 0.00001, true)
  check("once: the MIDI file", size(Dir .. "/0001.mid") > 100, true)
  check("once: the patch", size(Dir .. "/0001.lua") > 100, true)
  check("once: nothing changed: one patch", size(Dir .. "/0001-end.lua"), -1)
  check("once: no note left", size(Note), -1)

  -- Another start while one is recorded, and one while one is written: no gap, and each whole
  record.start()
  played(0.3)
  check("again: started", record.start(), true)
  played(0.2)
  record.stop()
  check("again: a third at once", record.start(), true)
  played(0.2, true)                     -- (nothing is written meanwhile: the loop holds it)
  record.stop()
  check("again: finished", pump(20000, settled), true)
  local a, b, c = wav(Dir .. "/0002.wav"), wav(Dir .. "/0003.wav"), wav(Dir .. "/0004.wav")
  check("again: the second follows, no gap", a.at and b.at and b.at == a.at + a.frames, true)
  check("again: the third is whole", c.frames and c.frames / info.rate > 0.15 and c.size == 1024 + c.frames * frame, true)
  check("again: each has its MIDI file", size(Dir .. "/0002.mid") > 0 and size(Dir .. "/0003.mid") > 0
        and size(Dir .. "/0004.mid") > 0, true)
  record.start()
  record.stop()                         -- (at once)
  check("again: a stop at once", pump(20000, settled) and record.status().state ~= "recording", true)

  -- One that ended by itself (no room): the menu says so until the next start
  do
    local hooks, free = require "hooks", nil
    local mode = config.current.record.mode
    config.current.record.mode = "once"
    local menus, rec = require "menu", nil
    local item = menus.command_item
    menus.command_item = function(spec) if spec.name == "Rec/Stop" then rec = spec end return item(spec) end
    hooks.run("menu.build", setmetatable({}, { __index = function(t, k) t[k] = {} return t[k] end }))
    menus.command_item = item
    record.start()
    local t = rectake.recording()
    played(0.2)
    record.stop()
    pump(20000, settled)
    check("cut short: before", rec and rec.format(), "Select: record")
    t.ended(t, 389 * info.rate, true, rectake.Full)
    check("cut short: in the menu", rec and rec.format(), "Full at 6:29")
    check("cut short: for scripts", record.status().cut, "no room")
    local display = require "display"
    local message = display.message
    display.message = function(_, _, b) free = b end
    record.start()
    display.message = message
    check("cut short: till the next start", record.status().cut, nil)
    check("room: said if it is short", free ~= nil, record.status().room < record.SayRoom)
    record.stop()
    pump(20000, settled)
    config.current.record.mode = mode
  end

  -- The performance changed meanwhile: as it began, and as it ended
  local function pan_of(path)
    local f = io.open(path, "rb")
    local text = f and f:read("*a")
    if f then f:close() end
    local root = text and require("perffile").run(text, "patch")
    return root and root.tg and root.tg[1] and root.tg[1].pan
  end
  local pan = synth.get(1, "pan")
  synth.set(1, "pan", 20)
  record.start()
  played(0.2)
  synth.set(1, "pan", 100)
  record.stop()
  synth.set(1, "pan", 64)
  -- ("Saved" once all of it is on the card, and no sooner)
  local say, said, there = rectake.say, nil, nil
  rectake.say = function(_, what, name)
    said = what
    local base = Dir .. "/" .. name:gsub("%.wav$", "")
    there = size(base .. ".mid") > 0 and size(base .. ".lua") > 0 and size(base .. "-end.lua") > 0
  end
  pump(20000, settled)
  rectake.say = say
  check("both patches: said once they are there", tostring(said) .. " " .. tostring(there), "Saved true")
  local both = record.status().file:gsub("%.wav$", "")
  check("both patches", tostring(pan_of(both .. ".lua")) .. " " .. tostring(pan_of(both .. "-end.lua")), "20 100")
  synth.set(1, "pan", pan)

  -- Another mode in the middle: from the next
  record.start()
  played(0.1)
  record.configure(cfg({ mode = "loop", seconds = 2 }))
  check("mode: it goes on", record.status().mode .. " " .. record.status().state, "once recording")
  check("mode: a stop ends it", record.stop(), true)
  pump(20000, function() return settled() and record.status().mode == "loop" end)
  check("mode: then the new one", record.status().mode .. " " .. record.status().state, "loop recording")
  local mid = record.status().file:gsub("wav$", "mid")
  check("mode: its MIDI file is whole", size(mid) > 100, true)
  record.save()
  pump(20000, settled)

  -- Nowhere to write: told at the start
  record.configure(cfg({ target = "USB:" }))
  check("no drive", select(2, record.start()), "no USB drive")
  check("no drive: idle", record.status().state ~= "recording", true)

  -- 16 bits; a reboot asked for in the middle ends it (card.lua)
  clean()
  record.configure(cfg({ format = "16", midi = "off", patch = false, path = Folder }))
  record.start()
  played(0.3)
  record.finish()
  check("16: finished", pump(20000, settled), true)
  local file = record.status().file
  w = wav(file)
  check("16: half the bytes", w.frames and w.size == 1024 + w.frames * frame / 2, true)
  check("16: neither MIDI file nor patch", size(file:gsub("wav$", "mid")) + size(file:gsub("wav$", "lua")), -2)

  -- No sound: the MIDI file and the patch
  record.configure(cfg({ audio = false }))
  record.start()
  midi.note_on(1, 60, 100)
  played(0.2)
  midi.note_off(1, 60)
  record.stop()
  check("no audio: finished", pump(20000, settled), true)
  file = record.status().file
  check("no audio: the MIDI file", file:match("%.mid$") ~= nil and size(file) > 100, true)
  check("no audio: no WAV", size(file:gsub("mid$", "wav")), -1)

  -- A loop goes on as it is saved; the next save begins where the last ended
  clean()
  record.configure(cfg({ mode = "loop", seconds = 1 }))
  check("loop: recording", record.status().state, "recording")
  played(1.5)
  check("loop: a second held", math.floor(record.status().seconds * 100 + 0.5), 100)
  local saved_at = total()
  local ok, path = record.save()
  check("loop: saving", ok and path and record.status().state, "saving")
  check("loop: one at a time", select(2, record.save()), "a save is running")
  check("loop: saved", pump(20000, settled), true)
  check("loop: recording still", record.status().state, "recording")
  w = wav(path)
  check("loop: the last second", w.frames == math.floor(info.rate), true)
  played(0.2)
  local was = synth.get(1, "pan")
  synth.set(1, "pan", 20)
  local since = total() - saved_at
  ok, path = record.save("a name")
  synth.set(1, "pan", was)
  check("loop: by name", path, Dir .. "/a name.wav")
  pump(20000, settled)
  check("loop: as it was at the save", pan_of(Dir .. "/a name-end.lua"), 20)
  local x = wav(path)
  -- (a save that took longer than the loop is, on a busy computer: what came first since is gone, and all of the loop is new)
  if since < info.rate * 0.95 then check("loop: the next follows, no gap", x.at and w.at and x.at == w.at + w.frames, true)
  elseif since > info.rate * 1.05 then check("loop: the next is a whole one", x.frames, math.floor(info.rate)) end
  played(0.1)
  check("loop: the name again", select(2, record.save("a name")), Dir .. "/a name is there already")
  -- (given up: its file goes, and what it had can be saved again)
  played(0.3)
  local held = record.status().seconds
  ok, path = record.save()
  check("loop: an abort", record.abort(), true)
  pump(20000, settled)
  check("loop: aborted, no file", size(path), -1)
  check("loop: aborted, held still", record.status().seconds >= math.min(held, 0.3), true)
  -- (its file not removed: said)
  record.save()
  record.abort()
  local problems = fault.problem_count
  local status = native.md_record_status
  native.md_record_status = function(i)
    status(i)
    if i.save == 4 then i.save_error = -1 end
  end
  pump(20000, settled)
  native.md_record_status = status
  check("loop: aborted, its file kept: said", fault.problem_count == problems + 1
    and fault.problems[#fault.problems].text:match("aborted, but not removed") ~= nil, true)
  -- (stopped, then saved)
  check("loop: stopped and saved", record.stop(true), true)
  check("loop: then it goes on", pump(20000, function() return settled() and record.status().state == "recording" end), true)
  check("loop: from empty", record.status().seconds < 1, true)
  -- (another way of saving: once this one's is saved)
  played(0.2)
  record.configure(cfg({ mode = "loop", seconds = 1, save = "stop" }))
  check("loop: the other way waits", select(2, record.abort()), "no save is running")
  record.save()
  pump(20000, settled)
  played(0.2)
  record.save()
  check("loop: then it holds", native.md_record_save_file() ~= nil and record.status().saving ~= nil, true)
  while native.test.md_test_record_slice() == 1 do end
  record.poll()
  check("loop: saved the other way", record.status().state, "recording")

  -- The way of saving waits for what a loop holds; a new mode then does not (the menu has asked): both are there at once
  played(0.2)
  record.configure(cfg({ mode = "loop", seconds = 1 }))
  check("both: the way alone waits", record.unsaved() ~= nil, true)
  record.configure(cfg())
  check("both: the old loop does not run on", record.status().state ~= "recording", true)
  check("both: a start", record.start(), true)
  check("both: is a recording in the background", record.status().writing ~= nil, true)
  played(0.2)
  record.stop()
  pump(20000, settled)
  -- (a mode that waits for a save: one given up keeps what is held, also from the next change of something else)
  record.configure(cfg({ mode = "loop", seconds = 1, save = "stop" }))
  played(0.2)
  record.save()
  record.configure(cfg({ save = "stop" }))
  record.abort()
  while native.test.md_test_record_slice() == 1 do end
  record.poll()
  record.configure(cfg({ save = "stop", format = "16" }))
  check("both: given up, it is held still", record.unsaved() ~= nil, true)
  record.configure(cfg({ mode = "off" }))

  -- A card slower than the sound: the file ends where the loop came round, and another goes on
  clean()
  record.BackgroundMB = 1
  record.configure(cfg({ midi = "off", patch = false }))
  if record.status().mode == "once" then record.save() pump(20000, settled) end   -- (the loop's, to let it go)
  record.start()
  check("slow: begun", pump(30000, function() return record.status().seconds > 0.5 end), true)
  local first = record.status().writing
  played(1.2 * 1048576 / frame / info.rate, true)
  check("slow: another file", pump(30000, function()
    local s = record.status().writing
    return s and s ~= first
  end), true)
  played(0.1)
  record.stop()
  pump(20000, settled)
  w, x = wav(first), wav(record.status().file)
  check("slow: the first is whole", w.frames and w.size == 1024 + w.frames * frame and w.frames / info.rate > 0.3, true)
  check("slow: the gap can be seen", x.at and x.at > w.at + w.frames, true)
  local said = fault.problems[#fault.problems]
  check("slow: Problems says so", #fault.problems > problems and tostring(said and said.text or said):find("too slow", 1, true) ~= nil, true)
  record.BackgroundMB = buffer

  -- What a power cut leaves: a file longer than its header says, and the note
  local f = io.open(Dir .. "/cut.wav", "wb")
  local g = io.open(first, "rb")
  local s = g:read(1024 + w.frames * frame)
  -- (from an instrument at another rate)
  f:write(s:sub(1, 24), "\34\86\0\0", s:sub(29), ("\255"):rep(70000))
  f:close()
  g:close()
  f = io.open(Note, "wb") f:write(Dir .. "/cut.wav\r\n(...)") f:close()
  hooks.run("storage.changed", "SD:", true)
  pump(30000, function() return size(Note) == -1 end)
  played(0.2)
  check("cut: as long as its sound", size(Dir .. "/cut.wav"), size(first))
  check("cut: no note left", size(Note), -1)
  local rate = info.rate
  pump(50)
  total()
  check("cut: the file's rate is the take's, the recorder's its own", info.take == 2 and info.take_rate == 22050 and info.rate == rate, true)

  -- A note that no mend takes away: nothing is recorded over it, and it is said; then it goes
  lfs.mkdir(Note)
  local before, refused = #fault.problems, record.status().next_file
  record.start()
  pump(20000, function() return settled() and record.status().state ~= "recording" end)
  said = fault.problems[#fault.problems]
  check("unmended: refused", #fault.problems > before and tostring(said and said.text or said):find("not put right", 1, true) ~= nil, true)
  check("unmended: no file", size(refused), -1)
  lfs.rmdir(Note)
  record.start()
  played(0.2)
  record.stop()
  check("unmended: then it records", pump(20000, settled) and wav(record.status().file).frames ~= nil, true)

  -- One of another rate: that is the file's, and the recorder keeps its own (a loop's length is reckoned with it)
  native.md_record_status(info)
  local own, other = info.rate, info.rate == 48000 and 96000 or 48000
  local function bytes(n) return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, 0) end
  f, g = io.open(Dir .. "/other.wav", "wb"), io.open(first, "rb")
  local head = g:read(1024)
  f:write(head:sub(1, 24), bytes(other), head:sub(29), g:read(w.frames * frame), ("\255"):rep(70000))
  f:close()
  g:close()
  f = io.open(Note, "wb") f:write(Dir .. "/other.wav\r\n(...)") f:close()
  hooks.run("storage.changed", "SD:", true)
  pump(30000, function() return size(Note) == -1 end)
  pump(20000, settled)
  native.md_record_status(info)
  check("another rate: the recorder's", info.rate, own)
  check("another rate: the file's", info.take_rate, other)
  local text = tostring(fault.problems[#fault.problems] and (fault.problems[#fault.problems].text or fault.problems[#fault.problems]))
  local s = math.floor(w.frames / other)
  check("another rate: how long it is", text:find(("it has 0:%02d"):format(s), 1, true) ~= nil, true)
  record.configure(cfg({ mode = "loop", seconds = 1, midi = "off", patch = false }))
  played(1.5)
  ok, path = record.save()
  pump(20000, settled)
  check("another rate: a second is a second", wav(path).frames, own)

  -- One that cannot be put right (its note is held open here): nothing is recorded over its note, and it is said
  record.configure(cfg({ midi = "off", patch = false }))
  record.save()
  pump(20000, function() return settled() and record.status().mode == "once" end)
  f = io.open(Note, "wb") f:write(Dir .. "/other.wav\r\n(...)") f:close()
  local before = size(Note)
  f = io.open(Note, "rb")
  local count = #fault.problems
  record.start()
  pump(20000, settled)
  local all = {}
  for i = count + 1, #fault.problems do all[#all + 1] = tostring(fault.problems[i].text or fault.problems[i]) end
  all = table.concat(all, " / ")
  check("not put right: said", all:find("a recording that the power cut off is not put right", 1, true) ~= nil
        and all:find("not recorded", 1, true) ~= nil or all, true)
  check("not put right: its note is as it was", size(Note), before)
  f:close()
  record.start()
  played(0.2)
  check("then it is: another is recorded", record.stop() and pump(20000, settled) and (wav(record.status().file).frames or 0) > 0, true)
  check("then it is: no note left", size(Note), -1)

  -- The setting where it cannot be
  local function resolved(platform, file)
    local r, warnings = config.resolve(file, platform)
    return r.record.save, table.concat(warnings, " ")
  end
  check("one core", (resolved({ MultiCore = false }, { record = { save = "background" } })), "stop")
  check("one core: said", select(2, resolved({ MultiCore = false }, { record = { save = "background" } })):find("one core", 1, true) ~= nil, true)
  check("more cores", (resolved({ MultiCore = true }, { record = { save = "background" } })), "background")

  record.configure(config.current)
  if record.status().state ~= "off" then record.save() pump(20000, settled) end
  clean()
  lfs.rmdir(Dir)
  return check.done()
end

return M
