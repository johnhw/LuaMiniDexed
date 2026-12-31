-- smfplay.lua: plays a Standard MIDI File (.mid: a recording's, or a DAW's)
-- into MiniDexed, as if it came in: the panic handling, the hooks, the
-- routing and the TGs see it as MIDI from a device.
--
--   smfplay.read(bytes)        a file's bytes read: a song, or nil and why
--                              (below); format 0 or 1, any division
--   smfplay.load(path [, step])   the same, from a file. step: called now and then, from a coroutine of the
--                              caller's, which may yield there (sched.work's: sequence.lua reads so)
--   smfplay.play(what, opts)   plays what (a path or a song); true, or nil
--                              and why. opts (all optional):
--                                loop = true    round and round until stopped
--                                tempo = "live" at the live tempo (tempo.bpm(),
--                                               a MIDI clock's if one drives),
--                                               not the file's (a file timed
--                                               in beats only)
--                                tracks = { 1, 3 } or "all": the tracks played
--                                               (default: a recording's
--                                               "MIDI in" track only, as its
--                                               TG tracks would play it
--                                               twice; else all)
--                                device = NAME  every message from NAME (default:
--                                               the device the file names
--                                               for its port, as a recording
--                                               does, else M.Device)
--                                patch = true or PATH  the performance in
--                                               PATH (true: the file's .lua
--                                               beside it, as a recording
--                                               saves) put in first
--                                record = true  recorded while it plays, and
--                                               saved when it has ended and
--                                               M.Tail ms more (a render:
--                                               with patch, the recording
--                                               played again as it was, or
--                                               with the sound changed).
--                                               Stopped before that, it is
--                                               kept, and saved if
--                                               record.save_on_stop. Not with
--                                               loop: it would never end
--                              While a recording is being saved (the sound
--                              is muted), the song waits for it: "loading".
--                              A file of more than M.StepBytes is read in steps
--                              between the main loop's other work, "loading" too:
--                              what is wrong with it is then a problem (fault.warn)
--   smfplay.stop()             stops: the notes it holds let go
--   smfplay.status()           { state ("stopped", "loading", "playing"),
--                              file, position and length (ms), loop }
--
-- A song: { format, division, tracks = { { name, events } }, length (ms: to
-- the latest track's end, as a recording's is the WAV's: a loop's length),
-- beats (false if timed in SMPTE frames),
-- bpm (its first tempo) }; each event { tick, ms, bytes
-- (a channel message, or SysEx from F0 to F7), port }. Meta events are
-- read for the tempo map (FF 51), the track's name (FF 03), its port (FF
-- 21) and the port's device ("port N: NAME", as recmidi writes); the rest,
-- and F7 escapes, are skipped. A file that is cut short, too big (more than
-- M.MaxEvents), of format 2, or otherwise not a MIDI file is refused, not
-- half read. A running status goes on past a meta event or a SysEx: the file
-- standard ends it there, but there are files that count on it.
--
-- The timing: each event at its time from the start, on the scheduler's
-- clock (sched.at: within a main-loop pass of it), at most M.Burst a pass.
-- A panic stops it (not the CC 120 and 123 of the song itself). A stop, a
-- loop's end and a song's end let go what it holds: notes off, the pedals
-- (64, 66, 69) up, from the device and on the channel they were played on.
-- Console: "play".

local bit = require "bit"
local midi = require "midi"
local sched = require("sched").own
local hooks = require "hooks"
local datafile = require "datafile"
local record = require "record"
local held = require "held"
local fault = require "fault"
local lfs = require "lfs"
local perffile = require "perffile"
local performance = require "performance"
local tempo = require "tempo"
local util = require "util"
local log = util.logger("smfplay")

local band, rshift = bit.band, bit.rshift

local M = {}

M.Device = "player"             -- the device its messages come from, if the file names none
M.MaxEvents = 300000            -- a bigger file is refused (memory); a recording's has up to 262144
M.StepBytes = 32768             -- a bigger file is read in steps (some 8,000 notes)
M.StepUs = 2000                 -- us a step, about
M.Burst = 256                   -- events sent in one main-loop pass at most
M.Tail = 2000                   -- ms recorded after the end (opts.record), for the release
M.LeadIn = 100                  -- ms recorded before the start (opts.record): its first note
                                -- inside the recording's window

---------------------------------------------------------------------------
-- Reading

-- In a big file's reading (read_in_steps, or M.load with a step), its step; else nothing
local steps = setmetatable({}, { __mode = "k" })        -- [its coroutine] = that
local function in_steps()
  local co = coroutine.running()
  return co and steps[co]
end
local function breathe()
  local step = in_steps()
  if step then step() end
end

local function reader(s)
  local pos = 1
  local r = {}
  function r.left() return #s - pos + 1 end
  function r.byte()
    local b = s:byte(pos)
    if not b then error("cut short", 0) end
    pos = pos + 1
    return b
  end
  function r.bytes(n)
    if n > #s - pos + 1 then error("cut short", 0) end
    local t = s:sub(pos, pos + n - 1)
    pos = pos + n
    return t
  end
  function r.num(n)
    local v = 0
    for _ = 1, n do v = v * 256 + r.byte() end
    return v
  end
  function r.var()
    local v = 0
    for _ = 1, 4 do
      local b = r.byte()
      v = v * 128 + band(b, 0x7F)
      if b < 0x80 then return v end
    end
    error("a length of more than 4 bytes", 0)
  end
  function r.pos() return pos end
  function r.seek(p) pos = p end
  return r
end

-- One track's events: { tick, bytes, port } (absolute ticks), its name,
-- the tempo changes { tick, us a beat }, the ports' devices, its last tick, and the first time signature { tick, beats a bar }
local function read_track(r, stop, total)
  local events, tempos, devices, signature = {}, {}, {}, nil
  local tick, running, port, name = 0, nil, 0, nil
  while r.pos() < stop do
    tick = tick + r.var()
    local status = r.byte()
    if status == 0xFF then
      local kind, len = r.byte(), nil
      len = r.var()
      local data = r.bytes(len)
      if kind == 0x51 and len == 3 then
        local us = data:byte(1) * 65536 + data:byte(2) * 256 + data:byte(3)
        if us > 0 then tempos[#tempos + 1] = { tick, us } end
      elseif kind == 0x58 and len == 4 and data:byte(1) > 0 and data:byte(2) <= 6 and not signature then
        signature = { tick, data:byte(1) * 4 / 2 ^ data:byte(2) }
      elseif kind == 0x03 and not name then
        name = data
      elseif kind == 0x21 and len == 1 then
        port = data:byte(1)
      elseif kind == 0x01 then
        local n, dev = data:match("^port (%d+): (.+)$")
        if n then devices[tonumber(n)] = dev end
      elseif kind == 0x2F then
        break
      end
    elseif status == 0xF0 then
      local data = r.bytes(r.var())
      if data:sub(-1) == "\247" then
        events[#events + 1] = { tick, "\240" .. data, port }
      end                                       -- (a SysEx in packets: skipped)
    elseif status == 0xF7 then
      r.bytes(r.var())                          -- (an escape: skipped)
    else
      local first
      if status >= 0x80 then
        if status > 0xEF then error(("status %02X"):format(status), 0) end
        running = status
      else
        if not running then error("data without a status", 0) end
        first = status
      end
      local n = midi.length(running) - 1
      local d1 = first or r.byte()
      local d2 = n == 2 and r.byte() or 0
      if d1 > 127 or d2 > 127 then error("a data byte above 127", 0) end
      events[#events + 1] = { tick, n == 2 and string.char(running, d1, d2)
                                           or string.char(running, d1), port }
    end
    if #events % 64 == 0 then breathe() end
    if #events + total > M.MaxEvents then
      error(("more than %d events (M.MaxEvents)"):format(M.MaxEvents), 0)
    end
  end
  r.seek(stop)
  return events, name, tempos, devices, tick, signature
end

local function read(s)
  if type(s) ~= "string" or s:sub(1, 4) ~= "MThd" then return nil, "not a MIDI file" end
  local r = reader(s)
  r.seek(5)
  local hl = r.num(4)
  if hl < 6 then error("a header of " .. hl .. " bytes", 0) end
  local format, ntracks, division = r.num(2), r.num(2), r.num(2)
  r.seek(9 + hl)
  if format > 1 then return nil, ("format %d (only 0 and 1 are played)"):format(format) end
  local beats = division < 0x8000
  local ms_tick                                 -- (SMPTE: a fixed time a tick)
  if beats then
    if division == 0 then error("0 ticks a beat", 0) end
  else
    local fps = 256 - rshift(division, 8)       -- (-24, -25, -29, -30)
    local tpf = band(division, 0xFF)
    if tpf == 0 then error("0 ticks a frame", 0) end
    ms_tick = 1000 / ((fps == 29 and 29.97 or fps) * tpf)
  end
  local song = { format = format, division = division, beats = beats, tracks = {} }
  local tempos, total, first = {}, 0, nil
  for t = 1, ntracks do
    if r.left() < 8 then error("track " .. t .. " missing", 0) end
    local id, len = r.bytes(4), r.num(4)
    if id ~= "MTrk" then error("track " .. t .. " has no MTrk", 0) end
    local stop = r.pos() + len
    if stop > #s + 1 then error("track " .. t .. " cut short", 0) end
    local events, name, tt, devices, ends, signature = read_track(r, stop, total)
    if signature and (not first or signature[1] < first[1]) then first = signature end
    total = total + #events
    for _, x in ipairs(tt) do tempos[#tempos + 1] = x end
    song.tracks[t] = { name = name, events = events, devices = devices, ends = ends }
  end
  -- every event's time in ms, through the tempo map: { tick, us a beat, ms }
  table.sort(tempos, function(a, b) return a[1] < b[1] end)
  local map = { { 0, 500000, 0 } }              -- (120 bpm until the first)
  for _, x in ipairs(tempos) do
    local last = map[#map]
    x[3] = last[3] + (x[1] - last[1]) * last[2] / division / 1000
    map[#map + 1] = x
  end
  song.bar = first and first[2]                 -- (nil: it does not say)
  song.bpm = 120
  for _, x in ipairs(map) do if x[1] == 0 then song.bpm = 60e6 / x[2] end end
  local length = 0
  for _, track in ipairs(song.tracks) do
    local i = 1
    local function ms_at(tick)                  -- (a track's ticks, in order)
      if not beats then return tick * ms_tick end
      while map[i + 1] and map[i + 1][1] <= tick do i = i + 1 end
      return map[i][3] + (tick - map[i][1]) * map[i][2] / division / 1000
    end
    for k, e in ipairs(track.events) do
      e.ms = ms_at(e[1])
      if k % 64 == 0 then breathe() end
    end
    length = math.max(length, ms_at(track.ends))
  end
  song.length = length
  return song
end

function M.read(bytes)
  local ok, song, why = pcall(read, bytes)
  if not ok then return nil, "not a MIDI file: " .. tostring(song) end
  return song, why
end

-- A file's bytes, for a big one a part a step
local function read_bytes(path)
  if not in_steps() then return datafile.read(path) end
  local f, why = io.open(path, "rb")
  if not f then return nil, why end
  local parts = {}
  while true do
    local part, err = f:read(M.StepBytes)
    if not part then why = err break end
    parts[#parts + 1] = part
    breathe()
  end
  f:close()
  if why then return nil, ("%s: cannot be read: %s"):format(path, tostring(why)) end
  return table.concat(parts)
end

function M.load(path, step)
  if step then steps[assert(coroutine.running(), "smfplay.load: step: not in a coroutine")] = step end
  local text, err = read_bytes(path)
  if not text then return nil, err end
  local song, why = M.read(text)
  if song then song.file = path end
  return song, why
end

---------------------------------------------------------------------------
-- Playing

local st = {
  state = "stopped", song = nil, list = nil, i = 1,
  task = nil,                   -- what is to come: the next event, the wait to begin, or
                                -- the end of a recording's tail
  start_us = 0, loop = false, live = false, ppq = 1, tick = 0, tick_us = 0,
  recording = false,            -- it started the recorder (opts.record)
}

local down = held.new()         -- what the song holds down, by the device's place in
local devices = {}              -- the names of the song's devices

local sending = false           -- (its own CC 120 and 123 are the song's, not a panic)
local function input(device, ...)
  sending = true
  local ok, err = pcall(midi.input, device, ...)
  sending = false
  if not ok then error(err, 0) end
end

local bent = {}                 -- [place * 16 + channel] = true: its bend is not in the middle
local function let_go()
  for k in pairs(bent) do
    input(devices[math.floor(k / 16) + 1], 0xE0 + k % 16, 0, 64)
    bent[k] = nil
  end
  down:let_go(function(place, status, d1) input(devices[place + 1], status, d1, 0) end)
end

local function send(e)
  local bytes = e[2]
  local status, d1, d2 = bytes:byte(1, 3)
  -- (an All Notes Off that the synthesizer ignores ends no notes)
  if not (d1 == 123 and band(status, 0xF0) == 0xB0 and midi.settings.ignore_all_notes_off) then
    down:message(e.place, status, d1, d2)
  end
  if band(status, 0xF0) == 0xE0 then bent[e.place * 16 + band(status, 15)] = (d1 ~= 0 or d2 ~= 64) or nil end
  if #bytes > 3 then
    input(e.device, bytes)
  else
    input(e.device, status, d1, d2)
  end
end

-- Where the song is now: ms from its start (live tempo: through its ticks)
local function position()
  local now = sched.now()
  if not st.live then return (now - st.start_us) / 1000 end
  st.tick = st.tick + (now - st.tick_us) / 60e6 * tempo.bpm() * st.ppq
  st.tick_us = now
  return st.tick
end

-- What is to come. (Kept over a System Reset's reset of the scheduler, which may come half a second after
-- it: midi.ResetGapMs. The panic itself has stopped what played then)
local function wait_for(task)
  st.task = task
end

local finish

local function step()
  st.task = nil
  local list, sent = st.list, 0
  local at = position()
  while list[st.i] and (st.live and list[st.i][1] or list[st.i].ms) <= at do
    st.i = st.i + 1
    send(list[st.i - 1])
    if st.state ~= "playing" or st.list ~= list then return end -- (a script stopped it, or
                                                                -- played another)
    sent = sent + 1
    if sent >= M.Burst then
      wait_for(sched.after(0, step))
      return
    end
  end
  if not list[st.i] then
    -- (one shorter than the clock's step is played once: it would go round for ever here)
    local ms = st.live and st.ticks / (tempo.bpm() * st.ppq) * 60000 or st.song.length
    if not st.loop or #list == 0 or ms < 1 then return finish() end
    let_go()
    st.i = 1
    if st.live then
      st.tick = st.tick - st.ticks
    else
      st.start_us = st.start_us + st.song.length * 1000
    end
    return step()
  end
  local e = list[st.i]
  if st.live then
    local ms = (e[1] - at) / (tempo.bpm() * st.ppq) * 60000
    wait_for(sched.after(math.max(ms, 0), step))
  else
    wait_for(sched.at(st.start_us + e.ms * 1000, step))
  end
end

local function halt()
  if st.task then st.task:cancel() end
  st.task = nil
  st.state = "stopped"
  let_go()
  hooks.off("midi.panic", "smfplay", false)
  if st.recording then                  -- (stopped early, the tail too: as the user's stop)
    st.recording = false
    record.stop()
  end
end

-- The end (not looping): the recording, if any, saved after the tail
finish = function()
  log("%s: played", tostring(st.song.file or "the song"))
  if not st.recording then return halt() end
  st.state = "stopped"
  let_go()
  wait_for(sched.after(M.Tail, function()
    st.recording = false
    halt()
    local ok, why = record.stop(true)
    if not ok then log.warn("not saved: %s", tostring(why)) end
  end))
end

local function begin()
  st.task = nil
  if st.opts.record then
    local ok, why = record.start()
    if not ok then
      halt()
      return nil, "not recorded: " .. tostring(why)
    end
    st.recording = true
  end
  st.state = "playing"
  st.i = 1
  st.start_us = sched.now() + (st.recording and M.LeadIn * 1000 or 0)
  st.tick_us, st.tick = st.start_us, 0
  log("%s: playing (%.1f s%s)", tostring(st.song.file or "a song"), st.song.length / 1000,
      st.loop and ", round and round" or "")
  if st.recording then wait_for(sched.at(st.start_us, step)) else step() end
  return true
end

-- Begins once no recording is being saved (the sound is muted then): true, or
-- nil and why not. (The song's tasks are nobody's: those of a script that
-- played it would go with the script, its notes left held)
local function begin_song()
  if record.status().state ~= "saving" then return begin() end
  wait_for(sched.every(10, function()
    if record.status().state == "saving" then return end
    local ok, why = begin()
    if not ok then fault.warn("play", why) end
    return false
  end))
  return true
end
local function begin_after_save()
  local ran, ok, why = hooks.as(false, begin_song)
  if not ran then error(ok, 0) end
  return ok, why
end

-- The events played, merged in time (a stable order: track, then file order), and the names
-- of their devices by place (from 1), or nil and why
local function merge(song, tracks, device)
  local chosen = {}
  if tracks == "all" then
    for t = 1, #song.tracks do chosen[#chosen + 1] = t end
  elseif type(tracks) == "table" then
    for _, t in ipairs(tracks) do
      if not song.tracks[t] then return nil, "no track " .. tostring(t) end
    end
    chosen = tracks
  elseif song.tracks[1] and song.tracks[1].name == "MIDI in" and #song.tracks > 1 then
    chosen = { 1 }                              -- (a recording: its input, not the TGs' too)
  else
    for t = 1, #song.tracks do chosen[#chosen + 1] = t end
  end
  local list, names, places = {}, {}, {}
  -- (each track is in order: the next of them all, over and over. A sort of a long recording took a second)
  local tracks_left, at = {}, {}
  for i, t in ipairs(chosen) do tracks_left[i], at[i] = song.tracks[t], 1 end
  while true do
    local first, track
    for i, x in ipairs(tracks_left) do
      local e = x.events[at[i]]
      if e and (not first or e[1] < track.events[at[first]][1]) then first, track = i, x end
    end
    if not first then break end
    local e = track.events[at[first]]
    at[first] = at[first] + 1
    local name = device or track.devices[e[3]] or M.Device
    if not places[name] then
      places[name] = #names
      names[#names + 1] = name
    end
    e.device, e.place = name, places[name]
    list[#list + 1] = e
    if #list % 64 == 0 then breathe() end
  end
  return list, names
end

-- A performance file's table, or nil and why
local function read_patch(path)
  local text, err = datafile.read(path)
  if not text then return nil, err end
  return perffile.run(text, path)
end

local function listen()
  st.state = "loading"
  hooks.on("midi.panic", function() if not sending then halt() end end,
           { name = "smfplay", owner = false })
end

local function play(what, opts)
  local song, why = what, nil
  if type(what) == "string" then
    song, why = M.load(what)
    if not song then return nil, why end
  end
  if opts.tempo == "live" and not song.beats then
    return nil, "timed in SMPTE frames: no beats to follow the live tempo with"
  end
  local patch = opts.patch
  if patch == true then
    if type(what) ~= "string" then return nil, "patch = true needs a path" end
    patch = what:gsub("%.[Mm][Ii][Dd]$", "") .. ".lua"
  end
  if patch then
    patch, why = read_patch(patch)
    if not patch then return nil, why end
  end
  local list, names = merge(song, opts.tracks, opts.device)
  if not list then return nil, names end
  halt()                                        -- (nothing is wrong: what plays now ends)
  devices = names
  st.song, st.list, st.opts = song, list, opts
  st.loop = opts.loop and true or false
  st.live = opts.tempo == "live"
  st.ppq = song.beats and song.division or 1
  st.ticks = 0                                  -- (the loop's length in ticks: the latest end)
  for _, t in ipairs(song.tracks) do st.ticks = math.max(st.ticks, t.ends) end
  listen()
  if not patch then return begin_after_save() end
  -- (nobody's, as what plays is: the script that asked may go before it is loaded)
  return hooks.as(false, performance.apply_table, patch, nil, function(ok, err)
    if st.state ~= "loading" or st.list ~= list then return end         -- (stopped meanwhile)
    if ok then ok, err = begin_after_save() end
    if not ok then
      halt()
      fault.warn("play", tostring(err))
    end
  end)
end

-- A big file: read and begun by a task, a step a pass
local function read_in_steps(path, opts)
  halt()
  listen()
  st.song, st.list, st.loop = { file = path }, nil, false
  st.task = sched.work(function(step)
    steps[coroutine.running()] = step
    return play(path, opts)
  end, function(ran, ok, why)
    if ran and ok then return end
    halt()
    fault.warn("play", ("%s: %s"):format(path, tostring(ran and why or ok)))
  end, M.StepUs)
  return true
end

function M.play(what, opts)
  opts = opts or {}
  if type(what) ~= "string" and (type(what) ~= "table" or not what.tracks) then return nil, "not a song or a path" end
  if opts.loop and opts.record then return nil, "loop and record: the recording would never end" end
  if type(what) == "string" and (lfs.attributes(what, "size") or 0) > M.StepBytes then
    return select(2, hooks.as(false, read_in_steps, what, opts))       -- (nobody's, as begin_song's)
  end
  return play(what, opts)
end

function M.stop()
  local was = st.state
  halt()
  if was ~= "stopped" then log("stopped") end
end

function M.status()
  local position = 0
  if st.state == "playing" then
    position = st.live and (st.list[st.i - 1] and st.list[st.i - 1].ms or 0)
               or math.max(sched.now() - st.start_us, 0) / 1000       -- (M.LeadIn: not begun)
  end
  return {
    state = st.state, file = st.song and st.song.file, loop = st.loop,
    position = position, length = st.song and st.song.length or 0,
  }
end

return M
