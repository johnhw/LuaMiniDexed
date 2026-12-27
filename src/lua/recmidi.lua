-- recmidi.lua: the MIDI that made a recording, saved beside its WAV as a
-- Standard MIDI File (0001.mid), timed to fit the WAV.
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
--   recmidi.smf(from, to, rate [, tgs [, step [, tracks]]])  the Standard MIDI File, as a string, of what
--                              was kept between frames from and to (what the
--                              WAV holds), its time 0 the WAV's first sample:
--                              the input's track if it was kept, then the
--                              TGs' if they were (tgs: how many). step, if
--                              given, is called every M.StepEvents events
--                              (to yield: a full log's takes a second). tracks: "in", "out"
--                              or "both", of what was kept. It may go on being kept meanwhile.
--                              Then true if the oldest of it were no longer kept
--
-- The file: format 1, SMPTE time, 25 frames a second of 40 ticks (a tick a
-- millisecond: absolute time with no tempo map, as a DAW lines it up with
-- the WAV). Track 1, "MIDI in": every message as it came, on its own
-- channel; each device a port (a MIDI Port meta event where the device
-- changes, and a text event at the start naming each port's device). The
-- clock, active sensing and the other system messages are not kept (a
-- Standard MIDI File has no place for them); SysEx is, the last
-- M.SysExBytes of it.
--
-- Tracks 2 to N+1, "TG 1" to "TG N": what each TG was given, after Lua (the
-- hooks, the routing, the scripts, midi.play's delayed notes: the engine's
-- KeyDown, KeyUp, SetTGControl and SetTGParam), on the TG's channel (its
-- number if it is omni or off): its notes; the pedals (CC 64, 66, 69), the
-- mod wheel (1), breath (2), foot (4), aftertouch (channel pressure),
-- notes off (123), the panic (120); pitch bend, volume (7), expression (11)
-- and pan (10). Other parameter changes are not in it (notes/open.md).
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
local held = require "held"
local band, rshift = bit.band, bit.rshift
local floor = math.floor

local M = {}

M.Capacity = 131072             -- messages kept (16 bytes each: 2 MB)
M.StepEvents = 1024             -- events between two calls of smf's step
M.SysExBytes = 2 * 1024 * 1024  -- of SysEx kept: past it the oldest goes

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
local sysex_bytes = 0           -- their sizes' sum
local sysex_from = 0            -- (counted as count: none is kept from before it)
local count = 0                 -- kept since the start (loop: more than are held)
local loop = false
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
  local was = sysex[slot]
  if was then sysex_bytes = sysex_bytes - #was end
  if status == 0xF0 then
    e.n = 0
    sysex[slot] = ffi.string(data, n)
    sysex_bytes = sysex_bytes + n
    -- (a loop past its capacity: the slots before these are later messages' now)
    if sysex_from <= count - M.Capacity then sysex_from = count - M.Capacity + 1 end
    while sysex_bytes > M.SysExBytes and sysex_from < count do
      local s = sysex[sysex_from % M.Capacity]
      if s then
        sysex_bytes = sysex_bytes - #s
        sysex[sysex_from % M.Capacity] = nil
      end
      sysex_from = sysex_from + 1
    end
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
  sysex, sysex_bytes, sysex_from = {}, 0, 0
  last_frame = -math.huge
  device_names, device_index = {}, {}
  attach(keeping_in)
  native.md_record_tg_log(keeping_out and 1 or 0, M.Capacity)
end

function M.pause()
  attach(false)
  native.md_record_tg_log(0, 0)
end

function M.stop()
  M.pause()
  count = 0
  sysex, sysex_bytes, sysex_from = {}, 0, 0
end

-- Whether something is being kept
function M.keeping()
  local midi = package.loaded.midi
  return midi ~= nil and midi.capture == capture
end

function M.count()
  return math.min(count, M.Capacity)
end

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

-- smf's step, called now and then: once every M.StepEvents calls
local step_fn, step_left = nil, 0
local function tick_step()
  if not step_fn then return end
  step_left = step_left - 1
  if step_left <= 0 then
    step_left = M.StepEvents
    step_fn()
  end
end

-- A track: its events, { tick, bytes } in order
local function track(list)
  local out, last = {}, 0
  for i = 1, #list do
    tick_step()
    local t = list[i][1]
    out[#out + 1] = vlq(t - last)
    out[#out + 1] = list[i][2]
    last = t
  end
  out[#out + 1] = "\0\255\47\0"         -- end of track
  local body = table.concat(out)
  return "MTrk" .. u32(#body) .. body
end

-- Adds to LIST (a track's { tick, bytes }, in order) what lets go what it
-- leaves held, at TICK, each on its port and channel
local function closing(list, tick)
  local h, port = held.new(), 0
  for _, e in ipairs(list) do
    tick_step()
    local status, d1, d2, d3 = e[2]:byte(1, 4)
    if status == 0xFF and d1 == 0x21 then
      port = d3
    elseif status < 0xF0 then
      h:message(port, status, d1, d2)
    end
  end
  h:let_go(function(place, status, d1)
    if place ~= port then
      port = place
      list[#list + 1] = { tick, meta(0x21, string.char(port)) }
    end
    list[#list + 1] = { tick, string.char(status, d1, status < 0x90 and 64 or 0) }
  end)
end

local function by_time(a, b)
  if a.frame ~= b.frame then return a.frame < b.frame end
  return a.k < b.k
end

-- What the TGs were given, in [from, to): a list for each TG (1..count) of
-- { frame, k (the order given), bytes }, in order of time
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
  lists.short = n >= M.Capacity and log[0].frame > from
  local char = string.char
  for i = 0, n - 1 do
    tick_step()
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
      if bytes then
        local last = list[#list]
        -- (in the order given, but for the notes midi.play delays)
        if last and e.frame < last.frame then list.sort = true end
        list[#list + 1] = { frame = e.frame, k = i, bytes = bytes }
      end
    end
  end
  for _, list in ipairs(lists) do
    if list.sort then table.sort(list, by_time) end
  end
  return lists
end

function M.smf(from, to, rate, tg_count, step, tracks_of)
  step_fn, step_left = step, M.StepEvents
  local with_in = keeping_in and tracks_of ~= "out"
  local short = with_in and count > M.Capacity and buf[count % M.Capacity].frame > from
  local list = { { 0, meta(3, "MIDI in") } }
  local ports, names = {}, {}
  local port = nil
  local body = {}
  -- what falls in [from, to), from the oldest kept (in order of time: capture)
  for k = count - M.count(), with_in and count - 1 or -1 do
    tick_step()
    local slot = k % M.Capacity
    local e = buf[slot]
    if e.frame >= from and e.frame < to and (e.n > 0 or sysex[slot]) then
      local tick = floor((e.frame - from) * 1000 / rate + 0.5)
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
        local s = sysex[slot]
        bytes = "\240" .. vlq(#s - 1) .. s:sub(2)
      else
        bytes = string.char(e.d[0], e.d[1], e.d[2]):sub(1, e.n)
      end
      body[#body + 1] = { tick, bytes }
    end
  end
  for i, id in ipairs(names) do
    list[#list + 1] = { 0, meta(1, ("port %d: %s"):format(i - 1, device_names[id] or "?")) }
  end
  for _, b in ipairs(body) do list[#list + 1] = b end
  local last = math.max(floor((to - from) * 1000 / rate + 0.5), 0)
  closing(list, last)
  local tracks = { with_in and track(list) or nil }
  tg_count = keeping_out and tracks_of ~= "in" and (tg_count or native.md_tg_count()) or 0
  local lists = tg_count > 0 and tg_lists(from, to, tg_count) or {}
  for tg = 1, tg_count do
    local t = { { 0, meta(3, "TG " .. tg) } }
    for _, e in ipairs(lists[tg]) do
      tick_step()
      t[#t + 1] = { math.max(floor((e.frame - from) * 1000 / rate + 0.5), 0), e.bytes }
    end
    closing(t, last)
    tracks[#tracks + 1] = track(t)
  end
  -- the header: format 1, the tracks, SMPTE -25 fps x 40 ticks
  return "MThd" .. u32(6) .. "\0\1" .. string.char(rshift(#tracks, 8), band(#tracks, 255))
         .. "\231\40" .. table.concat(tracks), short or lists.short or false
end

return M
