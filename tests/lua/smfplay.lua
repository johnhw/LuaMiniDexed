-- Test of the MIDI file player (smfplay.lua): run with the console command
-- "test smfplay". Each check logs a line only if it fails; the hash covers
-- every check's name and result.
--
--   reading      format 0 and 1, ticks a beat with tempo changes, SMPTE
--                frames, running status (past meta events too), SysEx, names, ports and their
--                devices; refused: not a file, format 2, too many events,
--                and the file cut short at every length (refused, never an
--                error)
--   playing      the messages in, as from a device (the midi.in hook sees
--                them), in order and on time; a recording's "MIDI in"
--                track only; the device its port names; loop; stop and
--                the end let go of held notes and pedals; a panic stops it;
--                the live tempo
--   patch, record  a recording's performance put in first; recorded while
--                it plays and saved at the end, or stopped with the song
--                (record.audio off: the MIDI
--                file and the patch)
--
-- Plays on channel 16. Leaves the recording settings as they were.

local native = require "native"
local sched = require "sched"
local hooks = require "hooks"
local bit = require "bit"
local hash = require "tests.hash"
local smfplay = require "smfplay"

local M = {}

local function wait_ms(ms)
  local t = native.md_clock_us()
  while native.md_clock_us() - t < ms * 1000 do end
end

-- Runs the scheduler (the main loop's part) until cond() or ms have passed
local function run_until(ms, cond)
  local t = native.md_clock_us()
  while native.md_clock_us() - t < ms * 1000 do
    sched.run()
    if cond() then return true end
  end
  return false
end

-- A Standard MIDI File, for the tests: tracks as lists of { delta, bytes }
local function vlq(v)
  local s = string.char(v % 128)
  v = math.floor(v / 128)
  while v > 0 do
    s = string.char(128 + v % 128) .. s
    v = math.floor(v / 128)
  end
  return s
end
local function u(v, n)
  local s = ""
  for _ = 1, n do s = string.char(v % 256) .. s v = math.floor(v / 256) end
  return s
end
local function smf(format, division, tracks)
  local out = { "MThd", u(6, 4), u(format, 2), u(#tracks, 2), u(division, 2) }
  for _, t in ipairs(tracks) do
    local body = {}
    for _, e in ipairs(t) do body[#body + 1] = vlq(e[1]) .. e[2] end
    body[#body + 1] = "\0\255\47\0"
    local b = table.concat(body)
    out[#out + 1] = "MTrk" .. u(#b, 4) .. b
  end
  return table.concat(out)
end
local function name(s) return "\255\3" .. string.char(#s) .. s end

local function hex(s)
  local t = {}
  for i = 1, #s do t[#t + 1] = ("%02X"):format(s:byte(i)) end
  return table.concat(t, " ")
end

function M.run(log)
  local h = hash.new()
  local count, failed = 0, 0
  local function check(what, got, want)
    count = count + 1
    if got ~= want then
      failed = failed + 1
      log(("FAILED %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
    end
    h:add(what):add(tostring(got))
  end

  -- Reading: 96 ticks a beat, 120 bpm then 60 from beat 2; running status
  local a = smf(1, 96, {
    { { 0, name("tempo") }, { 0, "\255\81\3\7\161\32" },              -- 500000 us
      { 192, "\255\81\3\15\66\64" } },                                  -- 1000000 us at beat 2
    { { 0, name("notes") }, { 0, "\159\60\100" }, { 96, "\60\0" },      -- (running status)
      { 96, "\64\90" }, { 96, "\143\64\0" },
      { 0, "\240\4\125\1\2\247" } },
  })
  local song, why = smfplay.read(a)
  check("read: format 1", song and song.format, 1)
  check("read: beats", song and song.beats, true)
  local ev = song and song.tracks[2].events or {}
  local l = {}
  for _, e in ipairs(ev) do l[#l + 1] = ("%d@%.0f:%s"):format(e[1], e.ms, hex(e[2])) end
  check("read: events, their ms through the tempo map", table.concat(l, " "),
        "0@0:9F 3C 64 96@500:9F 3C 00 192@1000:9F 40 5A 288@2000:8F 40 00 288@2000:F0 7D 01 02 F7")
  check("read: the track's name", song and song.tracks[2].name, "notes")
  check("read: length", song and song.length, 2000)
  -- SMPTE: 25 fps of 40 ticks (a tick a ms), a port and its device
  local b = smf(0, 0xE728, {
    { { 0, name("MIDI in") }, { 0, "\255\1\14port 1: umidi2" }, { 0, "\255\33\1\1" },
      { 250, "\144\60\100" } },
  })
  song = smfplay.read(b)
  check("read: SMPTE", song and (song.beats and "beats" or "frames") .. " " .. song.tracks[1].events[1].ms, "frames 250")
  check("read: the port", song and song.tracks[1].events[1][3] .. " " .. tostring(song.tracks[1].devices[1]), "1 umidi2")
  -- refused
  check("refused: not a file", select(2, smfplay.read("hello")), "not a MIDI file")
  check("refused: format 2", select(2, smfplay.read(smf(2, 96, { {} }))), "format 2 (only 0 and 1 are played)")
  check("refused: data without a status", (select(2, smfplay.read(smf(0, 96, { { { 0, "\60\0" } } })))),
        "not a MIDI file: data without a status")
  check("refused: data without a status, after a meta event",
        (select(2, smfplay.read(smf(0, 96, { { { 0, name("x") }, { 0, "\60\0" } } })))),
        "not a MIDI file: data without a status")
  -- a running status goes on past a meta event and a SysEx
  song = smfplay.read(smf(0, 96, { { { 0, "\159\60\100" }, { 0, "\255\1\1x" }, { 10, "\60\0" },
    { 0, "\240\2\125\247" }, { 0, "\62\90" } } }))
  l = {}
  for _, e in ipairs(song and song.tracks[1].events or {}) do l[#l + 1] = hex(e[2]) end
  check("read: running status past a meta event and a SysEx", table.concat(l, " "),
        "9F 3C 64 9F 3C 00 F0 7D F7 9F 3E 5A")
  local cut_ok, cut_errors = true, 0
  for n = 1, #a - 1 do
    local ok, s, w = pcall(smfplay.read, a:sub(1, n))
    if not ok then cut_errors = cut_errors + 1 end
    if ok and s then cut_ok = false log(("cut at %d: read"):format(n)) end
    if ok and not s and type(w) ~= "string" then cut_ok = false end
  end
  check("refused: cut short at every length", cut_ok and cut_errors, 0)
  local max = smfplay.MaxEvents
  smfplay.MaxEvents = 3
  check("refused: too many events", (select(2, smfplay.read(a))), "not a MIDI file: more than 3 events (M.MaxEvents)")
  smfplay.MaxEvents = max

  -- Playing: what the midi.in hook sees
  local seen = {}
  local t0 = 0
  hooks.on("midi.in", function(device, data, n)
    local s = ""
    for i = 0, n - 1 do s = s .. string.char(data[i]) end
    seen[#seen + 1] = { device = device, bytes = s, ms = (sched.now() - t0) / 1000 }
    return false
  end, { name = "t_smfplay", owner = "t_smfplay" })
  local function play(what, opts)
    seen = {}
    t0 = sched.now()
    return smfplay.play(what, opts)
  end
  local function stopped() return smfplay.status().state == "stopped" end
  local function list(from)
    local r = {}
    for i = from or 1, #seen do r[#r + 1] = seen[i].device .. ":" .. hex(seen[i].bytes) end
    return table.concat(r, " ")
  end

  -- a small song: 60 ms apart, 96 ticks a beat at 250 bpm (a beat 240 ms)
  local quick = smf(0, 96, { { { 0, "\255\81\3\3\169\128" },           -- 240000 us
    { 0, "\159\60\100" }, { 24, "\143\60\0" }, { 24, "\159\62\100" }, { 24, "\143\62\0" } } })
  check("play", play(smfplay.read(quick)), true)
  check("play: playing", smfplay.status().state, "playing")
  check("play: to the end", run_until(1000, stopped), true)
  check("play: what came in", list(), "player:9F 3C 64 player:8F 3C 00 player:9F 3E 64 player:8F 3E 00")
  local on_time = #seen == 4
  for i = 1, #seen do
    if math.abs(seen[i].ms - (i - 1) * 60) > 15 then on_time = false end
  end
  if not on_time then
    local t = {}
    for i = 1, #seen do t[#t + 1] = ("%.1f"):format(seen[i].ms) end
    log("play: at " .. table.concat(t, " ") .. " ms")
  end
  check("play: on time (60 ms apart)", on_time, true)

  -- a recording: its "MIDI in" track only, from the device its port names;
  -- a note and the pedal held at the end, let go
  local rec = smf(1, 0xE728, {
    { { 0, name("MIDI in") }, { 0, "\255\1\14port 0: umidi3" }, { 0, "\255\33\1\0" },
      { 0, "\191\64\127" }, { 20, "\159\67\100" } },
    { { 0, name("TG 1") }, { 0, "\159\67\100" } },
  })
  play(smfplay.read(rec))
  run_until(1000, stopped)
  check("a recording: its input only, as from its device; let go at the end", list(),
        "umidi3:BF 40 7F umidi3:9F 43 64 umidi3:8F 43 00 umidi3:BF 40 00")
  -- device given
  play(smfplay.read(rec), { device = "mine", tracks = "all" })
  run_until(1000, stopped)
  check("every track, as from the device given", #seen > 0 and seen[1].device .. " " .. #seen, "mine 5")

  -- loop: round twice, then stopped: the held note let go
  local held = smf(0, 0xE728, { { { 0, "\159\72\100" }, { 50, "\143\72\0" }, { 0, "\159\74\100" }, { 50, "\255\1\1." } } })
  play(smfplay.read(held), { loop = true })
  run_until(170, function() return false end)
  smfplay.stop()
  local ons = 0
  for _, e in ipairs(seen) do if e.bytes == "\159\72\100" then ons = ons + 1 end end
  check("loop: round more than once", ons >= 2 and ons <= 4, true)
  check("loop: stopped", smfplay.status().state, "stopped")
  check("stop: the held note let go", seen[#seen] and hex(seen[#seen].bytes), "8F 4A 00")

  -- the song's own Reset All Controllers and All Notes Off do not stop it,
  -- and nothing is left held after it (the hooks do not see those two)
  play(smfplay.read(smf(0, 0xE728, { { { 0, "\191\121\0" }, { 10, "\159\60\100" }, { 20, "\191\123\0" },
    { 0, "\159\62\100" }, { 20, "\143\62\0" }, { 0, "\159\64\100" } } })))
  run_until(1000, stopped)
  check("CC 121, 123 in the song: played to its end", list(),
        "player:9F 3C 64 player:9F 3E 64 player:8F 3E 00 player:9F 40 64 player:8F 40 00")
  -- a song that ends as it begins; a loop of no length, once
  check("no events: played", play(smfplay.read(smf(0, 0xE728, { {} }))), true)
  check("no length, looped: played", play(smfplay.read(smf(0, 0xE728, { { { 0, "\159\60\100" } } })),
        { loop = true }), true)
  check("no length, looped: once", list() .. " " .. smfplay.status().state, "player:9F 3C 64 player:8F 3C 00 stopped")
  -- what cannot be played leaves the song that plays
  play(smfplay.read(held), { loop = true })
  check("refused: no patch", smfplay.play(smfplay.read(quick), { patch = "SD:/no-such.lua" }), nil)
  check("refused: no track", (select(2, smfplay.play(smfplay.read(quick), { tracks = { 5 } }))), "no track 5")
  check("refused: loop and record", smfplay.play(smfplay.read(quick), { loop = true, record = true }), nil)
  check("refused: the song goes on", smfplay.status().state, "playing")
  smfplay.stop()

  -- a panic stops it
  play(smfplay.read(held), { loop = true })
  run_until(20, function() return false end)
  require("midi").input("virtual", 0xBF, 123, 0)
  check("panic: stopped", smfplay.status().state, "stopped")
  -- the steps of a System Reset before it, which may come half a second late: it goes on
  play(smfplay.read(quick), { loop = true })
  sched.reset()
  local before = #seen
  run_until(1000, function() return #seen > before + 4 end)
  check("the scheduler reset: it plays on", #seen > before + 4, true)
  smfplay.stop()

  -- the live tempo: 96 ticks a beat, events 24 ticks apart at 240 bpm: 62.5 ms
  local tempo = require "tempo"
  local bpm = tempo.bpm()
  tempo.set_bpm(240)
  check("live: refused for frames", (select(2, smfplay.play(smfplay.read(held), { tempo = "live" }))),
        "timed in SMPTE frames: no beats to follow the live tempo with")
  play(smfplay.read(smf(0, 96, { { { 0, "\159\60\100" }, { 24, "\143\60\0" }, { 24, "\159\60\100" }, { 24, "\143\60\0" } } })),
       { tempo = "live" })
  run_until(1000, stopped)
  check("live: played", #seen, 4)
  check("live: at the live tempo (62.5 ms apart)", #seen == 4 and math.abs(seen[4].ms - 187.5) < 20, true)
  if #seen == 4 and math.abs(seen[4].ms - 187.5) >= 20 then log(("live: the last at %.1f ms"):format(seen[4].ms)) end
  tempo.set_bpm(bpm)

  -- patch and record: a recording's performance put in first, recorded as
  -- it plays, the MIDI file and the patch saved at the end
  local record, config = require "record", require "config"
  local dir = "SD:/test-smfplay"
  require("lfs").mkdir(dir)
  local mid = dir .. "/take.mid"
  local f = io.open(mid, "wb") f:write(quick) f:close()
  -- (a file read in steps, as a big one is: the same; a bad one is a problem)
  local fault = require "fault"
  local step_bytes = smfplay.StepBytes
  smfplay.StepBytes = 8
  check("steps: begun", tostring(play(mid)) .. " " .. smfplay.status().state, "true loading")
  run_until(2000, stopped)
  check("steps: what came in", list(), "player:9F 3C 64 player:8F 3C 00 player:9F 3E 64 player:8F 3E 00")
  local bad, problems = dir .. "/bad.mid", fault.problem_count
  f = io.open(bad, "wb") f:write(quick:sub(1, -5)) f:close()
  play(bad)
  run_until(2000, stopped)
  check("steps: cut short, said", fault.problem_count - problems, 1)
  play(mid)
  smfplay.stop()
  run_until(50, function() return false end)
  check("steps: stopped as it is read", #seen .. " " .. smfplay.status().state, "0 stopped")
  smfplay.StepBytes = step_bytes
  f = io.open(dir .. "/take.lua", "wb") f:write(require("performance").text()) f:close()
  record.configure(config.resolve({ record = { mode = "once", seconds = 4, target = "SD:",
                                naming = "custom", path = "test-smfplay/out", save_on_stop = false,
                                reserve_mb = 64, audio = false, midi = "in", patch = false } }))
  local tail = smfplay.Tail
  smfplay.Tail = 100
  check("patch, record: started", play(mid, { patch = true, record = true }), true)
  check("patch: loading first", smfplay.status().state, "loading")
  run_until(3000, function() require("performance").tick() return stopped() end)
  run_until(1000, function() return record.status().state == "saved" end)
  check("record: saved at the end", record.status().state, "saved")
  local out = record.status().file
  check("record: the MIDI file", out and out:match("[^/]*$"), "0001.mid")
  local played = out and smfplay.load(out)
  local notes = 0
  for _, e in ipairs(played and played.tracks[1].events or {}) do
    if bit.rshift(e[2]:byte(1), 4) == 9 then notes = notes + 1 end
  end
  check("record: what it played in it", notes, 2)
  -- stopped as it records: the recording stops with it, kept (save_on_stop off)
  play(smfplay.read(held), { record = true })
  check("record: before its first note", smfplay.status().position, 0)
  run_until(130, function() return false end)
  smfplay.stop()
  check("record: stopped with the song", record.status().state, "held")
  -- another played within the tail: the recording ends there, not in the
  -- middle of the other
  play(smfplay.read(quick), { record = true })
  run_until(1000, stopped)
  check("record: the tail", record.status().state, "recording")
  play(smfplay.read(held), { loop = true })
  check("record: another played: stopped", record.status().state, "held")
  run_until(200, function() return false end)
  check("record: and left so", record.status().state .. " " .. smfplay.status().state, "held playing")
  smfplay.stop()
  smfplay.Tail = tail
  record.configure(config.current or config.resolve({}))
  for _, d in ipairs({ dir .. "/out", dir }) do
    for n in require("lfs").dir(d) do
      if n ~= "." and n ~= ".." then os.remove(d .. "/" .. n) end
    end
  end
  require("lfs").rmdir(dir .. "/out")
  require("lfs").rmdir(dir)

  hooks.off("midi.in", "t_smfplay", "t_smfplay")
  smfplay.stop()
  log("hash " .. h:hex())
  return failed == 0
end

return M
