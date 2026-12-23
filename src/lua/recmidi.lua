-- recmidi.lua: the MIDI that made a recording, saved beside its WAV as a
-- Standard MIDI File (recording-0001.mid), timed to fit the WAV.
--
--   recmidi.start(loop, keep_in, keep_out)
--                              from empty: (keep_in) every MIDI message that comes in
--                              (the merged input of every device, as it came,
--                              before the hooks and the routing, and what
--                              midi.input brings in: the player, a script's
--                              bridge) is kept,
--                              stamped with its frame on the session's clock;
--                              loop: the last M.Capacity kept, else the first;
--                              (keep_out) what each TG is given (C++ keeps it:
--                              the last M.Capacity). nil: both.
--   recmidi.pause()            no more kept (what is kept stays)
--   recmidi.stop()             no more kept, and forgotten
--   recmidi.count()            the messages kept
--   recmidi.smf(from, to, rate)  the Standard MIDI File, as a string, of what
--                              was kept between frames from and to (what the
--                              WAV holds), its time 0 the WAV's first sample:
--                              the input's track if it was kept, then the
--                              TGs' if they were
--   recmidi.parse(bytes)       a Standard MIDI File read back (tests):
--                              { format, division, tracks = { { {ms, bytes
--                              (a string, the status first; meta events
--                              FF type ...)}, ... }, ... } }
--
-- The file: format 1, SMPTE time, 25 frames a second of 40 ticks (a tick a
-- millisecond: absolute time with no tempo map, as a DAW lines it up with
-- the WAV). Track 1, "MIDI in": every message as it came, on its own
-- channel; each device a port (a MIDI Port meta event where the device
-- changes, and a text event at the start naming each port's device). The
-- clock, active sensing and the other system messages are not kept (a
-- Standard MIDI File has no place for them); SysEx is.
--
-- Tracks 2 to N+1, "TG 1" to "TG N": what each TG was given, after Lua (the
-- hooks, the routing, the scripts, midi.play's delayed notes: the engine's
-- KeyDown, KeyUp, SetTGControl and SetTGParam), on the TG's channel (its
-- number if it is omni or off): its notes; the pedals (CC 64, 66, 69), the
-- mod wheel (1), breath (2), foot (4), aftertouch (channel pressure),
-- notes off (123), the panic (120); pitch bend, volume (7), expression (11)
-- and pan (10). Other parameter changes are not in it (§5c).
--
-- Each track ends with what was still held let go, at the WAV's end: a note
-- off for each note still on, and the pedals (64, 66, 69) up, so that a DAW
-- or the player (smfplay.lua) is not left with a note sounding.
--
-- The time: a message's arrival (md_event's time, stamped as it came in)
-- on the recorder's clock (native.md_record_clock_at: the last chunk's
-- end at its time, plus the time since, less half a chunk). Its sound
-- starts with the next chunk: in the WAV, a note sounds within half a
-- chunk (1.3 ms at 128 frames) of its event, if Lua saw it at once.

local ffi = require "ffi"
local native = require "native"
local bit = require "bit"
local band, rshift = bit.band, bit.rshift
local floor = math.floor

local M = {}

M.Capacity = 131072             -- messages kept (16 bytes each: 2 MB)

ffi.cdef [[
typedef struct md_recmidi_event
{
  double frame;                 /* on the session's clock */
  uint8_t device;               /* its name's place in M's device_names */
  uint8_t n;                    /* bytes: 1-3; 0, SysEx (M's sysex[slot]) */
  uint8_t d[3];
  uint8_t pad[3];
} md_recmidi_event;
]]

local buf = nil                 -- md_recmidi_event[Capacity], made at the first start
local sysex = {}                -- slot = the SysEx kept there (a string)
local count = 0                 -- kept since the start (loop: more than are held)
local loop = false
local active = false
local keeping_in, keeping_out = true, true
local clock_at = native.md_record_clock_at
local last_frame = -math.huge   -- (the input in the order it came: never before the last)
local device_names, device_index = {}, {}   -- (the devices' names, kept since the start)

-- A message from device (its name) that came in at time (the clock's
-- microseconds, 32 bits: md_event's time). Kept: channel messages and
-- SysEx. Not: F1-F7 but F0, and F8-FF.
local function capture(device, time, data, n)
  if n < 1 then return end
  local status = data[0]
  if status >= 0xF1 then return end
  local slot = count % M.Capacity
  if count >= M.Capacity and not loop then return end      -- (once: full)
  local e = buf[slot]
  -- (each at most a chunk past the last stamp: one that came just before a
  -- stamp can map later than one just after it; the order it came wins)
  local frame = clock_at(time)
  if frame < last_frame then frame = last_frame end
  last_frame = frame
  e.frame = frame
  local index = device_index[device]
  if not index then
    if #device_names >= 255 then return end
    device_names[#device_names + 1] = device
    index = #device_names
    device_index[device] = index
  end
  e.device = index
  if status == 0xF0 then
    e.n = 0
    sysex[slot] = ffi.string(data, n)
  else
    if n > 3 then n = 3 end
    e.n = n
    e.d[0], e.d[1], e.d[2] = status, n > 1 and data[1] or 0, n > 2 and data[2] or 0
    sysex[slot] = nil
  end
  count = count + 1
end

local Kind = { key_up = 0, key_down = 1, control = 2, param = 3 }

local function attach(on)
  local midi = package.loaded.midi or require "midi"
  midi.capture = on and capture or nil
end

function M.start(is_loop, keep_in, keep_out)
  keeping_in, keeping_out = keep_in ~= false, keep_out ~= false
  if keeping_in and not buf then buf = ffi.new("md_recmidi_event[?]", M.Capacity) end
  loop = is_loop and true or false
  count = 0
  sysex = {}
  last_frame = -math.huge
  device_names, device_index = {}, {}
  active = true
  attach(keeping_in)
  native.md_record_tg_log(keeping_out and 1 or 0, M.Capacity)
end

function M.pause()
  active = false
  attach(false)
  native.md_record_tg_log(0, 0)
end

function M.stop()
  M.pause()
  count = 0
  sysex = {}
end

function M.count()
  return math.min(count, M.Capacity)
end

function M.active() return active end

-- A variable-length quantity
local function vlq(v)
  v = floor(v)
  local bytes = { string.char(band(v, 0x7F)) }
  v = rshift(v, 7)
  while v > 0 do
    table.insert(bytes, 1, string.char(0x80 + band(v, 0x7F)))
    v = rshift(v, 7)
  end
  return table.concat(bytes)
end

local function u32(v)
  return string.char(band(rshift(v, 24), 255), band(rshift(v, 16), 255),
                     band(rshift(v, 8), 255), band(v, 255))
end

local function meta(kind, text)
  return "\255" .. string.char(kind) .. vlq(#text) .. text
end

-- A track: its events, { tick, bytes } in order
local function track(list)
  local out, last = {}, 0
  for i = 1, #list do
    local t = list[i][1]
    out[#out + 1] = vlq(t - last)
    out[#out + 1] = list[i][2]
    last = t
  end
  out[#out + 1] = "\0\255\47\0"         -- end of track
  local body = table.concat(out)
  return "MTrk" .. u32(#body) .. body
end

-- The events that let go what LIST (a track's { tick, bytes }, in order)
-- leaves held, at TICK: note offs, then the pedals up, each on its port
-- and channel, in a fixed order
local Pedals = { [64] = true, [66] = true, [69] = true }
local function closing(list, tick)
  local held, port, ports = {}, 0, {}
  for _, e in ipairs(list) do
    local b = e[2]
    local status = b:byte(1)
    if status == 0xFF and b:byte(2) == 0x21 then
      port = b:byte(4)
    elseif status >= 0x80 and status < 0xF0 then
      local kind, place = band(status, 0xF0), port * 16 + band(status, 15)
      ports[place] = true
      if kind == 0x90 or kind == 0x80 then
        held[place * 256 + b:byte(2)] = kind == 0x90 and b:byte(3) > 0 or nil
      elseif kind == 0xB0 then
        local cc, v = b:byte(2), b:byte(3)
        if Pedals[cc] then
          held[place * 256 + 128 + cc] = v >= 64 or nil
        elseif cc == 120 or cc == 123 then          -- (all sound off, all notes off)
          for k = 0, 127 do held[place * 256 + k] = nil end
        end
      end
    end
  end
  local keys = {}
  for k in pairs(held) do keys[#keys + 1] = k end
  table.sort(keys)
  local out, at = {}, port
  for _, k in ipairs(keys) do
    local place, n = floor(k / 256), k % 256
    if floor(place / 16) ~= at then
      at = floor(place / 16)
      out[#out + 1] = { tick, meta(0x21, string.char(at)) }
    end
    local ch = place % 16
    out[#out + 1] = { tick, n < 128 and string.char(0x80 + ch, n, 64)
                                    or string.char(0xB0 + ch, n - 128, 0) }
  end
  for _, e in ipairs(out) do list[#list + 1] = e end
end

-- What the TGs were given, in [from, to): a list for each TG (1..count) of
-- { frame, k (the order given), bytes }
local function tg_lists(from, to, count)
  local targets = require "targets"
  local synth = require "synth"
  local cc_of, by_id = {
    sustain = 64, sostenuto = 66, hold = 69, mod_wheel = 1, breath_control = 2,
    foot_control = 4, notes_off = 123, panic = 120,
  }, {}
  for name, id in pairs(targets.Control) do by_id[id] = name end
  local params = {}
  for name, cc in pairs({ volume = 7, expression = 11, pan = 10 }) do
    if synth.params[name] then params[synth.params[name].id] = cc end
  end
  local bend = synth.params.pitch_bend and synth.params.pitch_bend.id
  local lists, chans = {}, {}
  for tg = 1, count do
    lists[tg] = {}
    local ch = synth.tg_state(tg).channel
    chans[tg] = (type(ch) == "number" and ch >= 1 and ch <= 16) and ch - 1 or (tg - 1) % 16
  end
  local n = native.md_record_tg_log_count()
  if n == 0 then return lists end
  local log = ffi.new("md_tg_logged[?]", n)
  n = native.md_record_tg_log_read(log, n)
  local char = string.char
  for i = 0, n - 1 do
    local e = log[i]
    local tg = e.tg + 1
    local list = lists[tg]
    if list and e.frame >= from and e.frame < to then
      local ch, bytes = chans[tg], nil
      if e.kind == Kind.key_down then
        bytes = char(0x90 + ch, e.a, math.min(math.max(e.b, 1), 127))
      elseif e.kind == Kind.key_up then
        bytes = char(0x80 + ch, e.a, 64)
      elseif e.kind == Kind.control then
        local name = by_id[e.a]
        local v = math.min(math.max(e.b, 0), 127)
        if name == "aftertouch" then
          bytes = char(0xD0 + ch, v)
        elseif cc_of[name] then
          if name == "sustain" or name == "sostenuto" or name == "hold" then
            v = e.b > 0 and 127 or 0
          elseif name == "notes_off" or name == "panic" then
            v = 0
          end
          bytes = char(0xB0 + ch, cc_of[name], v)
        end
      elseif e.kind == Kind.param then
        if e.a == bend then
          local v = math.min(math.max(e.b + 8192, 0), 16383)
          bytes = char(0xE0 + ch, band(v, 0x7F), rshift(v, 7))
        elseif params[e.a] then
          bytes = char(0xB0 + ch, params[e.a], math.min(math.max(e.b, 0), 127))
        end
      end
      if bytes then list[#list + 1] = { frame = e.frame, k = i, bytes = bytes } end
    end
  end
  return lists
end

local function by_time(a, b)
  if a.frame ~= b.frame then return a.frame < b.frame end
  return a.k < b.k
end

function M.smf(from, to, rate, tg_count)
  local held = math.min(count, M.Capacity)
  local first = count - held            -- (the oldest kept)
  -- what falls in [from, to), in order of time (arrival order if equal)
  local picked = {}
  for k = first, count - 1 do
    local slot = k % M.Capacity
    local e = buf and buf[slot]
    if e and e.frame >= from and e.frame < to then
      picked[#picked + 1] = { frame = e.frame, k = k, slot = slot }
    end
  end
  table.sort(picked, by_time)
  local list = { { 0, meta(3, "MIDI in") } }
  local ports, names = {}, {}
  local port = nil
  local body = {}
  for _, p in ipairs(picked) do
    local e = buf[p.slot]
    local tick = floor((p.frame - from) * 1000 / rate + 0.5)
    if not ports[e.device] then
      names[#names + 1] = e.device
      ports[e.device] = #names - 1
    end
    if ports[e.device] ~= port then
      port = ports[e.device]
      body[#body + 1] = { tick, meta(0x21, string.char(port)) }
    end
    local bytes
    if e.n == 0 then
      local s = sysex[p.slot] or "\240\247"
      bytes = "\240" .. vlq(#s - 1) .. s:sub(2)
    else
      bytes = string.char(e.d[0], e.d[1], e.d[2]):sub(1, e.n)
    end
    body[#body + 1] = { tick, bytes }
  end
  for i, id in ipairs(names) do
    list[#list + 1] = { 0, meta(1, ("port %d: %s"):format(i - 1, device_names[id] or "?")) }
  end
  for _, b in ipairs(body) do list[#list + 1] = b end
  local last = math.max(floor((to - from) * 1000 / rate + 0.5), 0)
  closing(list, last)
  local tracks = { keeping_in and track(list) or nil }
  tg_count = keeping_out and (tg_count or native.md_tg_count()) or 0
  local lists = tg_count > 0 and tg_lists(from, to, tg_count) or {}
  for tg = 1, tg_count do
    local l = lists[tg]
    table.sort(l, by_time)
    local t = { { 0, meta(3, "TG " .. tg) } }
    for _, e in ipairs(l) do
      t[#t + 1] = { math.max(floor((e.frame - from) * 1000 / rate + 0.5), 0), e.bytes }
    end
    closing(t, last)
    tracks[#tracks + 1] = track(t)
  end
  -- the header: format 1, the tracks, SMPTE -25 fps x 40 ticks
  return "MThd" .. u32(6) .. "\0\1" .. string.char(rshift(#tracks, 8), band(#tracks, 255))
         .. "\231\40" .. table.concat(tracks)
end

-- Read back (tests)
function M.parse(s)
  local pos = 1
  local function byte() local b = s:byte(pos) pos = pos + 1 return b end
  local function num(n)
    local v = 0
    for _ = 1, n do v = v * 256 + byte() end
    return v
  end
  local function var()
    local v = 0
    repeat local b = byte() v = v * 128 + band(b, 0x7F) until b < 0x80
    return v
  end
  if s:sub(1, 4) ~= "MThd" then return nil, "not a MIDI file" end
  pos = 5
  local hl = num(4)
  local format, ntracks, d1, d2 = num(2), num(2), byte(), byte()
  pos = 9 + hl
  local smf = { format = format, division = { d1, d2 }, tracks = {} }
  for _ = 1, ntracks do
    if s:sub(pos, pos + 3) ~= "MTrk" then return nil, "no track" end
    pos = pos + 4
    local stop = pos + 4 + num(4)
    local t, run, list = 0, nil, {}
    while pos < stop do
      t = t + var()
      local status = s:byte(pos)
      local start = pos
      if status == 0xFF then
        pos = pos + 2
        local len = var()
        pos = pos + len
      elseif status == 0xF0 or status == 0xF7 then
        pos = pos + 1
        local len = var()
        pos = pos + len
      else
        if status >= 0x80 then run = status pos = pos + 1 end
        local k = rshift(run, 4)
        pos = pos + ((k == 0xC or k == 0xD) and 1 or 2)
      end
      list[#list + 1] = { t, s:sub(start, pos - 1) }
    end
    smf.tracks[#smf.tracks + 1] = list
    pos = stop
  end
  return smf
end

return M
