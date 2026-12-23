-- smfplay.lua: plays a Standard MIDI File (.mid: a recording's, or a DAW's)
-- into MiniDexed, as if it came in: the panic handling, the hooks, the
-- routing and the TGs see it as MIDI from a device.
--
--   smfplay.read(bytes)        a file's bytes read: a song, or nil and why
--                              (below); format 0 or 1, any division
--   smfplay.load(path)         the same, from a file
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
--                                               with the sound changed)
--   smfplay.stop()             stops: the notes it holds let go
--   smfplay.status()           { state ("stopped", "loading", "playing"),
--                              file, position and length (ms), loop }
--
-- A song: { format, division, tracks = { { name, events } }, length (ms: to
-- the latest track's end, as a recording's is the WAV's: a loop's length),
-- beats (false if timed in SMPTE frames) }; each event { tick, ms, bytes
-- (a channel message, or SysEx from F0 to F7), port }. Meta events are
-- read for the tempo map (FF 51), the track's name (FF 03), its port (FF
-- 21) and the port's device ("port N: NAME", as recmidi writes); the rest,
-- and F7 escapes, are skipped. A file that is cut short, too big (more than
-- M.MaxEvents), of format 2, or otherwise not a MIDI file is refused, not
-- half read.
--
-- The timing: each event at its time from the start, on the scheduler's
-- clock (sched.at: within a main-loop pass of it), at most M.Burst a pass.
-- A panic stops it. A stop, a loop's end and a song's end let go what it
-- holds: notes off, the pedals (64, 66, 69) up, from the device and on the
-- channel they were played on. Console: "play".

local bit = require "bit"
local midi = require "midi"
local sched = require "sched"
local hooks = require "hooks"
local datafile = require "datafile"
local util = require "util"
local log = util.logger("smfplay")

local band, rshift = bit.band, bit.rshift

local M = {}

M.Device = "player"             -- the device its messages come from, if the file names none
M.MaxEvents = 200000            -- a bigger file is refused (memory)
M.Burst = 256                   -- events sent in one main-loop pass at most
M.Tail = 2000                   -- ms recorded after the end (opts.record), for the release
M.LeadIn = 100                  -- ms recorded before the start (opts.record): its first note
                                -- inside the recording's window

---------------------------------------------------------------------------
-- Reading

-- The bytes of each channel message by its status's high nibble
local DataBytes = { [0x8] = 2, [0x9] = 2, [0xA] = 2, [0xB] = 2, [0xC] = 1, [0xD] = 1, [0xE] = 2 }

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
-- the tempo changes { tick, us a beat }, and the ports' devices
local function read_track(r, stop, total)
  local events, tempos, devices = {}, {}, {}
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
      running = nil
    elseif status == 0xF0 then
      local data = r.bytes(r.var())
      if data:sub(-1) == "\247" then
        events[#events + 1] = { tick, "\240" .. data, port }
      end                                       -- (a SysEx in packets: skipped)
      running = nil
    elseif status == 0xF7 then
      r.bytes(r.var())                          -- (an escape: skipped)
      running = nil
    else
      local first
      if status >= 0x80 then
        if status > 0xEF then error(("status %02X"):format(status), 0) end
        running = status
      else
        if not running then error("data without a status", 0) end
        first = status
      end
      local n = DataBytes[rshift(running, 4)]
      local d1 = first or r.byte()
      local d2 = n == 2 and r.byte() or 0
      if d1 > 127 or d2 > 127 then error("a data byte above 127", 0) end
      events[#events + 1] = { tick, n == 2 and string.char(running, d1, d2)
                                           or string.char(running, d1), port }
    end
    if #events + total > M.MaxEvents then
      error(("more than %d events (M.MaxEvents)"):format(M.MaxEvents), 0)
    end
  end
  r.seek(stop)
  return events, name, tempos, devices, tick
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
  local tempos, total = {}, 0
  for t = 1, ntracks do
    if r.left() < 8 then error("track " .. t .. " missing", 0) end
    local id, len = r.bytes(4), r.num(4)
    if id ~= "MTrk" then error("track " .. t .. " has no MTrk", 0) end
    local stop = r.pos() + len
    if stop > #s + 1 then error("track " .. t .. " cut short", 0) end
    local events, name, tt, devices, ends = read_track(r, stop, total)
    total = total + #events
    for _, x in ipairs(tt) do tempos[#tempos + 1] = x end
    song.tracks[t] = { name = name, events = events, devices = devices, ends = ends }
  end
  -- every event's time in ms, through the tempo map (beats), or the frame rate
  table.sort(tempos, function(a, b) return a[1] < b[1] end)
  local function ms_at(tick)
    if not beats then return tick * ms_tick end
    local at_tick, at_ms, us = 0, 0, 500000
    for _, x in ipairs(tempos) do
      if x[1] > tick then break end
      at_ms = at_ms + (x[1] - at_tick) * us / division / 1000
      at_tick, us = x[1], x[2]
    end
    return at_ms + (tick - at_tick) * us / division / 1000
  end
  local length = 0
  for _, track in ipairs(song.tracks) do
    local i, at_tick, at_ms, us = 1, 0, 0, 500000
    for _, e in ipairs(track.events) do
      local ms
      if beats then
        while tempos[i] and tempos[i][1] <= e[1] do
          at_ms = at_ms + (tempos[i][1] - at_tick) * us / division / 1000
          at_tick, us = tempos[i][1], tempos[i][2]
          i = i + 1
        end
        ms = at_ms + (e[1] - at_tick) * us / division / 1000
      else
        ms = e[1] * ms_tick
      end
      e.ms = ms
      if ms > length then length = ms end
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

function M.load(path)
  local text, err = datafile.read(path)
  if not text then return nil, err end
  local song, why = M.read(text)
  if song then song.file = path end
  return song, why
end

---------------------------------------------------------------------------
-- Playing

local st = {
  state = "stopped", song = nil, list = nil, i = 1, task = nil,
  start_us = 0, loop = false, live = false, ppq = 1, tick = 0, tick_us = 0,
  held = {}, opts = nil,
}

-- What a message leaves held (notes, pedals), by device, channel and key
local function note_held(device, bytes)
  local status = bytes:byte(1)
  if status >= 0xF0 then return end
  local kind, ch = band(status, 0xF0), band(status, 15)
  local key
  if kind == 0x90 or kind == 0x80 then
    key = bytes:byte(2)
    local on = kind == 0x90 and bytes:byte(3) > 0
    local d = st.held[device] or {}
    st.held[device] = d
    d[ch * 256 + key] = on or nil
  elseif kind == 0xB0 then
    local cc, v = bytes:byte(2), bytes:byte(3)
    if cc == 64 or cc == 66 or cc == 69 then
      local d = st.held[device] or {}
      st.held[device] = d
      d[ch * 256 + 128 + cc] = v >= 64 or nil
    elseif cc == 120 or cc == 123 then
      local d = st.held[device]
      if d then for k = 0, 127 do d[ch * 256 + k] = nil end end
    end
  end
end

-- (in a fixed order: by device, the notes before the pedals, by channel)
local function let_go()
  local held = st.held
  st.held = {}
  local devices = {}
  for device in pairs(held) do devices[#devices + 1] = device end
  table.sort(devices)
  for _, device in ipairs(devices) do
    local keys = {}
    for k in pairs(held[device]) do keys[#keys + 1] = (k % 256 >= 128 and 65536 or 0) + k end
    table.sort(keys)
    for _, k in ipairs(keys) do
      k = k % 65536
      local ch, n = math.floor(k / 256), k % 256
      if n < 128 then
        midi.input(device, 0x80 + ch, n, 0)
      else
        midi.input(device, 0xB0 + ch, n - 128, 0)
      end
    end
  end
end

local function send(e)
  local device = e.device
  local bytes = e[2]
  note_held(device, bytes)
  if #bytes > 3 then
    midi.input(device, bytes)
  else
    midi.input(device, bytes:byte(1), bytes:byte(2), bytes:byte(3))
  end
end

-- Where the song is now: ms from its start (live tempo: through its ticks)
local function position()
  local now = sched.now()
  if not st.live then return (now - st.start_us) / 1000 end
  local tempo = require "tempo"
  st.tick = st.tick + (now - st.tick_us) / 60e6 * tempo.bpm() * st.ppq
  st.tick_us = now
  return st.tick
end

local finish

local function step()
  st.task = nil
  if st.state ~= "playing" then return end
  local list, sent = st.list, 0
  local at = position()
  while list[st.i] and (st.live and list[st.i][1] or list[st.i].ms) <= at do
    send(list[st.i])
    st.i = st.i + 1
    sent = sent + 1
    if sent >= M.Burst then
      st.task = sched.after(0, step)
      return
    end
  end
  if not list[st.i] then
    if not st.loop then return finish() end
    let_go()
    if (st.live and st.ticks or st.song.length) <= 0 then return finish() end   -- (no length: once)
    st.i = 1
    if st.live then
      st.tick = st.tick - st.ticks
    else
      st.start_us = st.start_us + st.song.length * 1000
    end
    if #list == 0 then return finish() end
    return step()
  end
  local e = list[st.i]
  if st.live then
    local tempo = require "tempo"
    local ms = (e[1] - at) / (tempo.bpm() * st.ppq) * 60000
    st.task = sched.after(math.max(ms, 0), step)
  else
    st.task = sched.at(st.start_us + e.ms * 1000, step)
  end
end

local function stop_hooks()
  hooks.off("midi.panic", "smfplay", false)
end

local function halt()
  if st.task then st.task:cancel() end
  st.task = nil
  let_go()
  stop_hooks()
  st.state = "stopped"
end

-- The end (not looping): the recording, if any, saved after the tail
finish = function()
  halt()
  log("%s: played", tostring(st.song and st.song.file or "the song"))
  local opts = st.opts or {}
  if opts.record then
    local record = require "record"
    sched.after(M.Tail, function()
      record.stop()
      local state = record.status().state
      if state == "held" or state == "full" then
        local ok, why = record.save()
        if not ok then log("not saved: %s", tostring(why)) end
      end
    end)
  end
end

local function begin()
  local opts = st.opts
  if opts.record then
    local record = require "record"
    local ok, why = record.start()
    if not ok then
      st.state = "stopped"
      log("not recorded: %s", tostring(why))
      return
    end
  end
  st.state = "playing"
  st.i, st.held = 1, {}
  st.start_us = sched.now() + (opts.record and M.LeadIn * 1000 or 0)
  st.tick_us, st.tick = st.start_us, 0
  hooks.on("midi.panic", function() halt() end, { name = "smfplay", owner = false })
  log("%s: playing (%.1f s%s)", tostring(st.song.file or "a song"), st.song.length / 1000,
      st.loop and ", round and round" or "")
  if opts.record then st.task = sched.at(st.start_us, step) else step() end
end

-- The events played, merged in time (a stable order: track, then file order)
local function merge(song, tracks, device)
  local chosen = {}
  if tracks == "all" then
    for t = 1, #song.tracks do chosen[#chosen + 1] = t end
  elseif type(tracks) == "table" then
    chosen = tracks
  elseif song.tracks[1] and song.tracks[1].name == "MIDI in" and #song.tracks > 1 then
    chosen = { 1 }                              -- (a recording: its input, not the TGs' too)
  else
    for t = 1, #song.tracks do chosen[#chosen + 1] = t end
  end
  local list = {}
  for order, t in ipairs(chosen) do
    local track = song.tracks[t]
    if not track then return nil, "no track " .. tostring(t) end
    for k, e in ipairs(track.events) do
      e.device = device or track.devices[e[3]] or M.Device
      e.key = order * 1e7 + k
      list[#list + 1] = e
    end
  end
  table.sort(list, function(a, b)
    if a[1] ~= b[1] then return a[1] < b[1] end
    return a.key < b.key
  end)
  return list
end

function M.play(what, opts)
  opts = opts or {}
  local song, why = what, nil
  if type(what) == "string" then
    song, why = M.load(what)
    if not song then return nil, why end
  elseif type(what) ~= "table" or not what.tracks then
    return nil, "not a song or a path"
  end
  if opts.tempo == "live" and not song.beats then
    return nil, "timed in SMPTE frames: no beats to follow the live tempo with"
  end
  local list
  list, why = merge(song, opts.tracks, opts.device)
  if not list then return nil, why end
  halt()
  st.song, st.list, st.opts = song, list, opts
  st.loop = opts.loop and true or false
  st.live = opts.tempo == "live"
  st.ppq = song.beats and song.division or 1
  st.ticks = 0                                  -- (the loop's length in ticks: the latest end)
  for _, t in ipairs(song.tracks) do st.ticks = math.max(st.ticks, t.ends) end
  local patch = opts.patch
  if patch then
    if patch == true then
      if type(what) ~= "string" then return nil, "patch = true needs a path" end
      patch = what:gsub("%.[Mm][Ii][Dd]$", "") .. ".lua"
    end
    local perf, performance = require "perffile", require "performance"
    local text, err = datafile.read(patch)
    if not text then return nil, err end
    local root
    root, err = perf.run(text, patch)
    if not root then return nil, err end
    local ok
    ok, err = performance.apply_table(root)
    if not ok then return nil, err end
    st.state = "loading"
    -- (the performance is applied over the next passes: then it plays)
    st.task = sched.every(10, function()
      if st.state ~= "loading" then return false end
      if performance.busy() then return end
      st.task = nil
      begin()
      return false
    end)
    return true
  end
  begin()
  if st.state ~= "playing" then return nil, "not recorded (the log says why)" end
  return true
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
               or (sched.now() - st.start_us) / 1000
  end
  return {
    state = st.state, file = st.song and st.song.file, loop = st.loop,
    position = position, length = st.song and st.song.length or 0,
  }
end

return M
