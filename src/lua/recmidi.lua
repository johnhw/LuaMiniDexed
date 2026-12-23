-- recmidi.lua: the MIDI that made a recording, saved beside its WAV as a
-- Standard MIDI File (recording-0001.mid), timed to fit the WAV.
--
--   recmidi.start(loop)        from empty: every MIDI message that comes in
--                              (the merged input of every device, as it came,
--                              before the hooks and the routing) is kept,
--                              stamped with its frame on the session's clock;
--                              loop: the last M.Capacity kept, else the first
--   recmidi.pause()            no more kept (what is kept stays)
--   recmidi.stop()             no more kept, and forgotten
--   recmidi.count()            the messages kept
--   recmidi.smf(from, to, rate)  the Standard MIDI File, as a string, of what
--                              was kept between frames from and to (what the
--                              WAV holds), its time 0 the WAV's first sample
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
-- The time: a message's arrival (md_event's time, stamped as it came in)
-- on the recorder's clock (native.md_record_clock_at: the last chunk's
-- end at its time, plus the time since, less half a chunk). Its sound
-- starts with the next chunk: in the WAV, a note sounds within half a
-- chunk (1.3 ms at 128 frames) of its event, if Lua saw it at once.

local ffi = require "ffi"
local native = require "native"
local events = require "events"
local bit = require "bit"
local band, rshift = bit.band, bit.rshift
local floor = math.floor

local M = {}

M.Capacity = 131072             -- messages kept (16 bytes each: 2 MB)

ffi.cdef [[
typedef struct md_recmidi_event
{
  double frame;                 /* on the session's clock */
  uint8_t device;               /* md_event's */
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
local clock_at = native.md_record_clock_at

-- (Kept: channel messages and SysEx. Not: F1-F7 but F0, and F8-FF.)
local function capture(event, data, n)
  if n < 1 then return end
  local status = data[0]
  if status >= 0xF1 then return end
  local slot = count % M.Capacity
  if count >= M.Capacity and not loop then return end      -- (once: full)
  local e = buf[slot]
  e.frame = clock_at(event.time)
  e.device = event.device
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

local function attach(on)
  local midi = package.loaded.midi or require "midi"
  midi.capture = on and capture or nil
end

function M.start(is_loop)
  if not buf then buf = ffi.new("md_recmidi_event[?]", M.Capacity) end
  loop = is_loop and true or false
  count = 0
  sysex = {}
  active = true
  attach(true)
end

function M.pause()
  active = false
  attach(false)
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

function M.smf(from, to, rate)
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
  table.sort(picked, function(a, b)
    if a.frame ~= b.frame then return a.frame < b.frame end
    return a.k < b.k
  end)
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
    list[#list + 1] = { 0, meta(1, ("port %d: %s"):format(i - 1, events.device_name(id))) }
  end
  for _, b in ipairs(body) do list[#list + 1] = b end
  -- the header: format 1, one track, SMPTE -25 fps x 40 ticks
  return "MThd" .. u32(6) .. "\0\1\0\1\231\40" .. track(list)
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
