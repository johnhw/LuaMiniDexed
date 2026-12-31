-- sequence.lua: notes and other events at beats, from a MIDI file or a script's own, played in time with
-- the transport and changed while they play.
--
--   local sequence = require "sequence"
--   local seq = sequence.load("SD:/songs/drop.mid")
--   seq:play { at = "bar", loop = true }
--
--   sequence.load(path [, opts] [, fn])   a MIDI file's events (format 0 or 1), at their beats: a sequence, or nil
--                      and why. A file of over smfplay.StepBytes is read in the background: the sequence is there at once
--                      and is "loading"; what play asks is done once it is read; fn(seq), if given, is called then (for a
--                      small file before load returns). If the reading fails: fault.warn, and seq.error says why.
--                      opts: tracks = { 1, 3 } or "all" (default: a recording's "MIDI in" track alone, else all);
--                      timing = "file": the file's own tempo changes kept, as beats at its first tempo
--                      (default: a beat of the file is a beat of the transport, whatever tempo the file says; one
--                      timed in frames has no beats, and needs "file"); bar
--   sequence.new([opts])   an empty one. opts: bar (beats, default tempo.bar()), length (beats)
--
--   seq:play([opts])   true, or nil and why. opts (all optional):
--                        at = "bar", "beat"   from the next one (which may be this instant)
--                             "now"           at once (the default)
--                             a number        its beat 0 is at that beat of the transport (tempo.beat())
--                        loop = true          round and round, each seq.length beats
--                        from = 16            from its beat 16 on
--                        replace = other      other, playing, goes on until this one starts, and ends there
--                        to = nil             the TGs, by midi.play: exact, and heard by no hooks (below)
--                             "hooks"         as if it came in: transpose, chords and the recorder have it
--                             "ttyS1", ...    out to that device
--                      One that plays already begins afresh.
--   seq:stop()         stops, and lets go what it holds
--   seq:state()        "stopped", "loading", "waiting" (for its start) or "playing"
--   seq:beat()         where it is, in its own beats (below 0: not begun); nil when stopped
--   seq:twin()         another that plays the same events by itself (one phrase over itself, or again on the next bar in place of
--                      this one: replace): what is changed in the events is changed for both. nil and why: not read yet
--   seq:mute(part [, on])       a part's notes are left out (those that sound are let go), on false: back; no part: every note
--   seq:transpose(semitones [, part])   from the next note struck; a part's own takes the place of the whole's (nil: none)
--   seq:parts()        { { part =, name =, channel = (its first note's), notes = (how many) }, ... }
--                      A part is a track of the file. In a file of one track, and for what a script adds, it is the channel
--
--   seq:between(from, to [, part])   for e in seq:between(16, 32) do ... end: the events at from and up to, not
--                      at, to, in order, as they were when it was asked. Their fields may be changed, but for beat (seq:move)
--   seq:add(beat, "note", channel, note [, velocity (100) [, length (1)]])      returns the event, or nil and why
--   seq:add(beat, "cc", channel, cc, value), (beat, "program", channel, program), (beat, "bend", channel, value),
--      (beat, "aftertouch", channel, value), (beat, "poly_aftertouch", channel, note, value), (beat, "sysex", bytes)
--   seq:add(beat, fn)  fn(beat, seq) is called there, as the script's
--   seq:remove(e), seq:move(e, beat)     true, or nil and why
--   seq:clear([from, to])                every event, or those between
--
-- An event is a table: beat, kind (as above; "call" for a function), part, channel (1-16), and by its kind note, velocity,
-- length (beats), cc, value (a bend's -8192 to 8191), program (0-127), bytes, fn.
-- seq.length: the loop's, in beats; one that does not loop lasts so long at least (math.huge: until stopped).
-- nil: to the end of the bar of its last event. (A file's: the bars that it fills; what is no note and just on its last
-- line comes M.BeforeEnd earlier, so that a loop has it.) seq.bar: beats in a bar (nil: a file's own time signature, else
-- tempo.bar()). seq.name; seq.bpm: a file's first tempo.
--
-- The timing. Notes for the TGs are handed to the engine M.LookAhead ms before they are due, each with
-- its delay, so the main loop may be busy for so long and none is late. So a change to what is to come is heard
-- but for those M.LookAhead ms, and a note added there is not played. Handed over with them: program changes and
-- M.Ahead's controllers, which prepare a note. These act at once, so they are up to M.LookAhead early, and never after
-- their note. All else is sent when it is due, a main-loop pass late at most: the pedals, bends and other controllers,
-- functions, and every event that goes to "hooks" or a device. A note over M.Late ms late is left out.
--
-- The transport. A sequence keeps to tempo.beat(): the tempo may change, and while the beat stands (a MIDI Stop,
-- a clock that is lost with tempo.source "midi") it is silent and goes on from there. (After a Stop it does till a Start or a Continue, though the sequencer's clock goes with it
-- and the internal tempo takes over; one that is begun meanwhile plays.) Start begins it again from its top; one
-- played at a number waits for that beat. Song Position moves it along; what is jumped over is not made up. (The internal
-- tempo's beat stands for no Stop: use the hook tempo.stop.)
--
-- A note's end goes to the key that was struck, whatever is muted, transposed, changed or removed meanwhile. At a stop, a
-- loop's end, a jump, or as the beat stands, its notes end, its pedals are let go, and a bend goes back.
-- A TG takes 128 notes in the time of the look-ahead; of more, those due last are left out.
-- A key is one: a sequence and a player who hold the same one on the same channel end it for one another.
-- A sequence is its script's (hooks.owner_now) and stops as that is unloaded. A panic stops them all;
-- All Notes Off ends a channel's notes, and the sequence goes on.

local ffi = require "ffi"
local bit = require "bit"
local fault = require "fault"
local held = require "held"
local hooks = require "hooks"
local lfs = require "lfs"
local midi = require "midi"
local sched = require "sched"
local smfplay = require "smfplay"
local tempo = require "tempo"

local M = {}

M.MostBeats = 1e6             -- the last place of an event (over five days at 120 bpm): the lists are walked from 0
M.LookAhead = 30                -- ms that notes are handed over early
M.Late = 100                    -- ms: a note later than this is not struck
M.BeforeEnd = 1 / 960           -- beats: how long before its end a loop has what a file has just on it
M.Device = "sequence"           -- the device that "hooks" see (and SysEx comes from)
M.Tempo = tempo.default         -- (whose beat is followed: another for tests)
-- The controllers that prepare notes: sent with them, ahead. (Bank, data entry, volume, pan, sends, (N)RPN)
M.Ahead = { [0] = true, [6] = true, [7] = true, [10] = true, [32] = true, [38] = true, [91] = true,
            [93] = true, [98] = true, [99] = true, [100] = true, [101] = true }

local floor, ceil, max, min, huge = math.floor, math.ceil, math.max, math.min, math.huge
local Span = 4                  -- beats: the events are kept in lists of so many (add and between are quick)
local Near = 1e-9

local Seq = {}
Seq.__index = Seq

local active = {}               -- the sequences that play or wait (made anew at each change: a run may be going through it)

local function number(v) return type(v) == "number" and v == v and v > -huge and v < huge end

---------------------------------------------------------------------------
-- The store (twins share one): store[floor (beat / Span)] = a list, in order of beat; store.last: the last one's number

-- The place of the first event of a list at beat, or after it (past: only after it)
local function find(list, beat, past)
  local lo, hi = 1, #list + 1
  while lo < hi do
    local mid = floor((lo + hi) / 2)
    local b = list[mid].beat
    if b < beat or past and b == beat then lo = mid + 1 else hi = mid end
  end
  return lo
end

local function insert(seq, e)
  local n, store = floor(e.beat / Span), seq.store
  local list = store[n]
  if not list then
    list = {}
    store[n] = list
    if n > store.last then store.last = n end
  end
  table.insert(list, find(list, e.beat, true), e)
  return e
end

local function take_out(seq, e)
  local n, store = floor(e.beat / Span), seq.store
  local list = store[n]
  if not list then return false end
  local i = find(list, e.beat)
  while list[i] and list[i] ~= e do i = i + 1 end
  if not list[i] then return false end
  table.remove(list, i)
  if #list == 0 then
    store[n] = nil
    while store.last >= 0 and not store[store.last] do store.last = store.last - 1 end
  end
  return true
end

-- The last event's beat, or -1
local function last_beat(seq)
  local list = seq.store[seq.store.last]
  return list and list[#list].beat or -1
end

-- The beats in a bar: as it was told, else its file's, else the time signature's. (Where it starts, at = "bar", is the music's
-- bar line and not its file's)
local function bar_of(seq) return seq.bar or seq.file_bar or tempo.bar() end

local function length_of(seq)
  if number(seq.length) and seq.length > 0 then return max(seq.length, 1 / 64) end
  local bar = bar_of(seq)
  return (floor(max(last_beat(seq), 0) / bar + Near) + 1) * bar
end

-- The events from beat from, up to and not at beat to, into a list: how many
local function gather(seq, into, from, to, wanted)
  local n, store = 0, seq.store
  if from < 0 then from = 0 end
  for k = floor(from / Span), min(floor(to / Span), store.last) do
    local list = store[k]
    if list then
      local i = find(list, from)
      while true do
        local e = list[i]
        if not e or e.beat >= to then break end
        if wanted == nil or wanted == (e.kind == "note" or e.kind == "program" or e.kind == "cc" and M.Ahead[e.cc] or false) then
          n = n + 1
          into[n] = e
        end
        i = i + 1
      end
    end
  end
  return n
end

---------------------------------------------------------------------------
-- What sounds. A note: its key ((channel - 1) * 128 + note), the transport's beat at which it ends, its part

local out = ffi.new("uint8_t[3]")
local function send(seq, status, d1, d2, delay)
  if seq.to == nil then return midi.play(status, d1, d2, delay) end
  if seq.to == "hooks" then return midi.input(M.Device, status, d1, d2) end
  out[0], out[1], out[2] = status, d1, d2 or 0
  midi.send(seq.to, out, midi.length(status))
end

local position, beat_ms = 0, 500        -- this pass's: the transport's beat, and a beat's length
local function look()
  position, beat_ms = M.Tempo:beat(), M.Tempo:ms(1)
end
local function delay_to(beat) return max((beat - position) * beat_ms, 0) end

-- The i-th that sounds ends, at a beat
local function end_note(seq, i, beat)
  local key, n = seq.keys[i], seq.n
  if seq.ends[i] > seq.tail then seq.tail = min(seq.ends[i], beat) end
  send(seq, 0x80 + floor(key / 128), key % 128, 0, delay_to(min(seq.ends[i], beat)))
  seq.keys[i], seq.ends[i], seq.owners[i] = seq.keys[n], seq.ends[n], seq.owners[n]
  seq.n = n - 1
end

-- Every note ends (of a part, if given), at a beat or now; with no part the pedals and bends too. (One handed over and not begun
-- yet: the engine puts its end right after its start)
local function let_go(seq, part, beat)
  for i = seq.n, 1, -1 do
    if part == nil or seq.owners[i] == part then end_note(seq, i, beat or position) end
  end
  if part ~= nil or beat then return end
  for key in pairs(seq.moved) do
    local channel, what = floor(key / 256), key % 256
    if what == 255 then send(seq, 0xE0 + channel, 0, 64) else send(seq, 0xB0 + channel, what, 0) end
    seq.moved[key] = nil
  end
end

local function byte(v)
  v = floor((tonumber(v) or 0) + 0.5)
  return v < 0 and 0 or v > 127 and 127 or v
end
local function channel_of(e)
  local c = tonumber(e.channel) or 1
  return c >= 1 and c <= 16 and floor(c) - 1 or 0
end

local function strike(seq, e, start)
  local at = start + e.beat
  if (position - at) * beat_ms > M.Late then return end
  if seq.muted[e.part] or seq.silent then return end
  local velocity = byte(e.velocity)
  if velocity == 0 then return end
  local note = floor((tonumber(e.note) or 0) + (seq.moves[e.part] or seq.move_all) + 0.5)
  if not (note >= 0 and note <= 127) then return end
  local channel = channel_of(e)
  local key = channel * 128 + note
  -- (the same key again: the first ends before, at its own end or here)
  for i = seq.n, 1, -1 do if seq.keys[i] == key then end_note(seq, i, at) end end
  send(seq, 0x90 + channel, note, velocity, delay_to(at))
  local n = seq.n + 1
  seq.n, seq.keys[n], seq.ends[n], seq.owners[n] = n, key, at + max(tonumber(e.length) or 0, 0), e.part
end

local function where(e) return ("sequence %s: at beat %g"):format(tostring(e.owner or ""), e.beat) end

-- An event that is no note, now
local Do = {
  cc = function(seq, e, channel)
    local cc, value = byte(e.cc), byte(e.value)
    if held.Pedals[cc] then seq.moved[channel * 256 + cc] = value >= 64 or nil end
    send(seq, 0xB0 + channel, cc, value)
  end,
  program = function(seq, e, channel) send(seq, 0xC0 + channel, byte(e.program)) end,
  bend = function(seq, e, channel)
    local v = floor(max(-8192, min(8191, tonumber(e.value) or 0)) + 8192.5)
    seq.moved[channel * 256 + 255] = v ~= 8192 or nil
    send(seq, 0xE0 + channel, v % 128, floor(v / 128))
  end,
  aftertouch = function(seq, e, channel) send(seq, 0xD0 + channel, byte(e.value)) end,
  poly_aftertouch = function(seq, e, channel) send(seq, 0xA0 + channel, byte(e.note), byte(e.value)) end,
  sysex = function(seq, e)
    if seq.to == nil or seq.to == "hooks" then return midi.input(M.Device, e.bytes) end
    midi.send(seq.to, ffi.cast("const uint8_t *", e.bytes), #e.bytes)
  end,
  call = function(seq, e)
    e.owner = seq.owner
    if not hooks.call(e, where, e.fn, e.beat, seq) then take_out(seq, e) end    -- (it failed, and was reported)
  end,
}

---------------------------------------------------------------------------
-- Playing. Two readers go through the events: ahead (what is handed over early) and now (the rest). A
-- reader is { start (the transport's beat of the sequence's beat 0, in this round), next (the beat it goes on from) }

local function halt(seq)
  if not seq.active then return end
  seq.active = false
  local rest = {}
  for _, s in ipairs(active) do if s ~= seq then rest[#rest + 1] = s end end
  active = rest
  if seq.replace then seq.replace.heir = nil end
  if seq.heir then seq.heir.replace = nil end
  seq.replace, seq.heir = nil, nil
  if not active[1] then hooks.off("tick", "sequence", false) end
end

-- One stretch of a round, from and to in the sequence's beats
local found = {}                -- (used again and again: no garbage)
local function stretch(seq, reader, to, wanted)
  local n = gather(seq, found, reader.next, to, wanted)
  local start, run = reader.start, seq.run
  if to > reader.next then reader.next = to end
  for i = 1, n do
    local e = found[i]
    if e.kind == "note" then strike(seq, e, start)
    elseif e.kind == "call" then
      Do.call(seq, e)
      if seq.run ~= run or not seq.active then return false end         -- (stopped, or played afresh)
    else Do[e.kind](seq, e, channel_of(e)) end
  end
  return true
end

-- A reader up to a beat of the transport, round after round. notes: it has the notes
local function read(seq, reader, to, wanted, notes)
  while true do
    -- (the round that the other reader has ended is as long for this one: the length may have changed between)
    local last = seq.loop and (seq.turned == reader.start and seq.turn or length_of(seq)) or huge
    local here = to - reader.start
    if here < last then return stretch(seq, reader, here, wanted) end
    if not stretch(seq, reader, last, wanted) then return false end
    if seq.turned ~= reader.start then seq.turned, seq.turn = reader.start, last end
    reader.start, reader.next = reader.start + last, 0
    if notes then
      for i = seq.n, 1, -1 do if seq.ends[i] > reader.start then seq.ends[i] = reader.start end end
    end
  end
end

-- The readers to a beat of the transport
local function place(seq, beat)
  local start = seq.start
  if seq.loop and seq.begun then start = start + floor((beat - start) / length_of(seq)) * length_of(seq) end
  seq.start, seq.turned = start, nil
  seq.now.start, seq.now.next = start, max(beat - start, seq.from)
  seq.ahead.start, seq.ahead.next = start, seq.now.next
end

local function next_start(seq, beat)
  local at, every = seq.at, seq.at == "bar" and (seq.bar or tempo.bar()) or 1
  if number(at) then return at end
  if at == "now" then return beat - seq.from end
  return ceil(beat / every - 1e-6) * every - seq.from
end

-- The transport has jumped (Start, Song Position): on from there. (From the beat it jumped to: this pass may be a little after it)
local function follow_jump(seq)
  if seq.loading or seq.jumps == M.Tempo.jumps then return end
  seq.jumps = M.Tempo.jumps
  let_go(seq)
  local beat = M.Tempo.jumped
  seq.stopped = seq.stopped and M.Tempo.goes == seq.goes and beat or nil        -- (a Song Position alone: it is held still)
  if number(seq.at) then
    seq.start = seq.at
    seq.begun = beat >= seq.at + seq.from
  elseif not seq.begun then seq.start = next_start(seq, beat)
  elseif beat == 0 then seq.start = -seq.from end       -- (from its top)
  seq.tail = -huge
  place(seq, beat)
end

local function one(seq)
  follow_jump(seq)
  if seq.heir then follow_jump(seq.heir) end
  if seq.replace and seq.replace.active then one(seq.replace) end       -- (its ends are handed over before our notes)
  local T = M.Tempo
  -- (a Stop holds what it met until a Start or a Continue, though the sequencer's clock goes with it and the internal
  -- tempo's beat moves on. That beat is not the sequencer's: at a Continue we go on from where we stood)
  if seq.stopped and T.goes ~= seq.goes then
    local by = position - seq.stopped
    seq.start, seq.now.start, seq.ahead.start, seq.stopped = seq.start + by, seq.now.start + by, seq.ahead.start + by, nil
  end
  if T.stops ~= seq.stops then          -- (each Stop once: halted stays till the clock is back)
    seq.stops = T.stops
    if T.halted then seq.stopped, seq.goes = seq.stopped or position, T.goes end
  end
  if seq.stopped or not T:moving() then
    if not seq.stands then
      let_go(seq)
      seq.ahead.start, seq.ahead.next = seq.now.start, seq.now.next     -- (what was handed over and had not begun plays then)
      seq.stands = true
    end
    return
  end
  seq.stands = false
  if position >= seq.start + seq.from then seq.begun = true end

  local early = seq.to == nil                   -- (whether the notes are handed over)
  local limit = seq.heir and not seq.heir.loading and seq.heir.start + seq.heir.from or huge
  local to = position + Near + (early and M.LookAhead / beat_ms or 0)
  if early and not read(seq, seq.ahead, min(to, limit), true, true) then return end
  if to >= limit then
    for i = 1, seq.n do seq.ends[i] = min(seq.ends[i], limit) end
  end
  for i = seq.n, 1, -1 do if seq.ends[i] <= to then end_note(seq, i, seq.ends[i]) end end
  local now
  if early then now = false end                 -- (nil: every event)
  if not read(seq, seq.now, min(position + Near, limit), now, not early) then return end

  if position >= limit or not seq.loop and seq.n == 0 and seq.begun and position + Near >= seq.tail
     and seq.now.next > last_beat(seq) and seq.now.next >= (seq.length or 0) then
    let_go(seq)
    halt(seq)
  end
end

-- Every pass (the tick hook, while one plays)
local function run()
  look()
  local list = active
  for i = 1, #list do
    local seq = list[i]
    if seq.active and not seq.loading and not fault.call("sequence", one, seq) then seq:stop() end
  end
end
M.run = run

local function begin(seq)
  look()
  seq.start, seq.begun, seq.stands, seq.tail = next_start(seq, position), false, false, -huge
  seq.jumps, seq.stops, seq.stopped = M.Tempo.jumps, M.Tempo.stops, nil
  seq.turned = nil
  if number(seq.at) and seq.loop and position > seq.start then seq.begun = true end     -- (joined under way)
  place(seq, position)
end

function Seq:play(opts)
  opts = opts or {}
  local at = opts.at == nil and "now" or opts.at
  if not number(at) and at ~= "now" and at ~= "beat" and at ~= "bar" then
    return nil, ('sequence: at = %s: not "now", "beat", "bar" or a beat'):format(tostring(at))
  end
  local from = opts.from or 0
  if not number(from) or from < 0 then return nil, ("sequence: from = %s: not a beat"):format(tostring(from)) end
  if opts.to ~= nil and type(opts.to) ~= "string" then return nil, 'sequence: to: not "hooks" or a device\'s name' end
  if self.error then return nil, self.error end
  local other = opts.replace
  if other == self or other and getmetatable(other) ~= Seq then return nil, "sequence: replace: not another sequence" end
  self:stop()
  self.at, self.from, self.loop, self.to = at, from, opts.loop and true or false, opts.to
  self.run = self.run + 1
  if other and other.active then
    if other.heir then other.heir.replace = nil end
    self.replace, other.heir = other, self
  end
  self.active = true
  local list = { unpack(active) }
  list[#list + 1] = self
  active = list
  begin(self)
  hooks.on("tick", run, { name = "sequence", owner = false, order = -100 })
  return true
end

function Seq:stop()
  if not self.active then return true end
  look()
  let_go(self)
  halt(self)
  return true
end

function Seq:state()
  if self.loading then return "loading" end
  if not self.active then return "stopped" end
  return self.begun and "playing" or "waiting"
end

function Seq:beat()
  if not self.active or self.loading then return nil end
  local beat = M.Tempo:beat() - self.now.start
  return self.loop and self.begun and beat % length_of(self) or beat
end

function Seq:mute(part, on)
  on = on ~= false
  if part == nil then self.silent = on else self.muted[part] = on or nil end
  if on and self.active then
    look()
    -- (its pedals go on as they are written: the part may be back)
    for i = self.n, 1, -1 do if part == nil or self.owners[i] == part then end_note(self, i, position) end end
  end
  return true
end

function Seq:transpose(semitones, part)
  if semitones ~= nil and not number(semitones) then return nil, "sequence: transpose: not a number of semitones" end
  if part == nil then self.move_all = semitones or 0 else self.moves[part] = semitones end
  return true
end

---------------------------------------------------------------------------
-- The events

local function within(v, lo, hi) return number(v) and v >= lo and v <= hi end
-- What add takes after the kind: { field, lowest, highest [, default] }
local Fields = {
  note = { { "note", 0, 127 }, { "velocity", 0, 127, 100 }, { "length", 0, 1e9, 1 } },
  cc = { { "cc", 0, 127 }, { "value", 0, 127 } },
  program = { { "program", 0, 127 } },
  bend = { { "value", -8192, 8191 } },
  aftertouch = { { "value", 0, 127 } },
  poly_aftertouch = { { "note", 0, 127 }, { "value", 0, 127 } },
}

function Seq:add(beat, kind, ...)
  if not within(beat, 0, M.MostBeats) then return nil, ("sequence: beat %s: not one from 0"):format(tostring(beat)) end
  if type(kind) == "function" then return insert(self, { beat = beat, kind = "call", fn = kind }) end
  local first = ...
  if kind == "sysex" then
    if type(first) ~= "string" or first:byte(1) ~= 0xF0 or first:byte(-1) ~= 0xF7 then
      return nil, "sequence: sysex: not a string from F0 to F7"
    end
    return insert(self, { beat = beat, kind = kind, bytes = first })
  end
  local fields = Fields[kind]
  if not fields then return nil, ("sequence: %s: no such kind of event"):format(tostring(kind)) end
  if not within(first, 1, 16) or first % 1 ~= 0 then return nil, ("sequence: channel %s: not 1-16"):format(tostring(first)) end
  local e = { beat = beat, kind = kind, channel = first, part = first }
  for i, f in ipairs(fields) do
    local v = select(i + 1, ...)
    if v == nil then v = f[4] end
    if not within(v, f[2], f[3]) then
      return nil, ("sequence: %s: %s %s: not %d to %d"):format(kind, f[1], tostring(v), f[2], f[3])
    end
    e[f[1]] = v
  end
  return insert(self, e)
end

function Seq:between(from, to, part)
  assert(type(from) == "number" and type(to) == "number", "seq:between: two beats")
  local list, i = {}, 0
  gather(self, list, from, to)
  return function()
    repeat i = i + 1 until not list[i] or part == nil or list[i].part == part
    return list[i]
  end
end

function Seq:remove(e)
  if type(e) ~= "table" or not number(e.beat) or not take_out(self, e) then return nil, "sequence: not an event of this one" end
  return true
end

function Seq:move(e, beat)
  if not within(beat, 0, M.MostBeats) then return nil, ("sequence: beat %s: not one from 0"):format(tostring(beat)) end
  local ok, why = self:remove(e)
  if not ok then return nil, why end
  e.beat = beat
  insert(self, e)
  return true
end

function Seq:clear(from, to)
  if from == nil then
    for n = 0, self.store.last do self.store[n] = nil end
    self.store.last = -1
    return true
  end
  for e in self:between(from, to or huge) do take_out(self, e) end
  return true
end

function Seq:parts()
  local list, by = {}, {}
  for n = 0, self.store.last do
    for _, e in ipairs(self.store[n] or {}) do
      local p = by[e.part]
      if e.part and not p then
        p = { part = e.part, name = self.names[e.part], channel = e.channel, notes = 0 }
        by[e.part], list[#list + 1] = p, p
      end
      if e.kind == "note" then p.notes = p.notes + 1 end
    end
  end
  table.sort(list, function(a, b) return a.part < b.part end)
  return list
end

---------------------------------------------------------------------------
-- Making one

function M.new(opts)
  opts = opts or {}
  assert(opts.bar == nil or number(opts.bar) and opts.bar > 0, "sequence.new: bar: not a number of beats")
  return setmetatable({
    owner = hooks.owner_now(), bar = opts.bar, length = opts.length,
    store = { last = -1 },
    names = {}, muted = {}, moves = {}, move_all = 0, silent = false,
    active = false, loop = false, from = 0, at = "now", run = 0, begun = false, stands = false, start = 0,
    ahead = { start = 0, next = 0 }, now = { start = 0, next = 0 },
    tail = -huge,                                               -- (the last end handed over)
    n = 0, keys = {}, ends = {}, owners = {}, moved = {},       -- (what sounds; owners: the parts)
  }, Seq)
end

function Seq:twin()
  if self.loading or self.error then return nil, self.error or "sequence: not read yet" end
  local seq = M.new { bar = self.bar, length = self.length }
  seq.store, seq.names, seq.name, seq.bpm, seq.file_bar = self.store, self.names, self.name, self.bpm, self.file_bar
  return seq
end

local Kinds = { [0xA0] = "poly_aftertouch", [0xB0] = "cc", [0xC0] = "program", [0xD0] = "aftertouch", [0xE0] = "bend" }

-- A song of smfplay's into seq's events. step: called now and then
local function fill(seq, song, opts, step)
  local file_time = opts.timing == "file"
  if not song.beats and not file_time then return nil, 'timed in frames, not in beats (timing = "file" plays it as it is)' end
  local chosen, all = opts.tracks, opts.tracks == "all"
  if all or not chosen then
    chosen = {}
    if not all and song.tracks[1] and song.tracks[1].name == "MIDI in" and #song.tracks > 1 then chosen[1] = 1
    else for t = 1, #song.tracks do chosen[t] = t end end
  end
  local bpm, count, last = song.bpm or 120, 0, 0
  seq.file_bar = song.bar
  seq.bpm = bpm
  for _, t in ipairs(chosen) do
    local track = song.tracks[t]
    if not track then return nil, "no track " .. tostring(t) end
    if #song.tracks > 1 then seq.names[t] = track.name end
    local open, beat = {}, 0                    -- [status's channel * 128 + note] = the note that sounds
    for _, x in ipairs(track.events) do
      beat = file_time and x.ms / 60000 * bpm or x[1] / song.division
      if beat > M.MostBeats then return nil, ("an event at beat %.0f: over %d"):format(beat, M.MostBeats) end
      local status, d1, d2 = x[2]:byte(1, 3)
      local kind, channel = bit.band(status, 0xF0), bit.band(status, 15) + 1
      local e = { beat = beat, part = #song.tracks > 1 and t or channel, channel = channel }
      if status == 0xF0 then
        e.kind, e.bytes, e.channel, e.part = "sysex", x[2], nil, #song.tracks > 1 and t or nil
      elseif kind == 0x80 or kind == 0x90 then
        local key = channel * 128 + d1
        local before = open[key]
        if before then before.length, open[key] = beat - before.beat, nil end
        if kind == 0x90 and d2 > 0 then
          e.kind, e.note, e.velocity, e.length = "note", d1, d2, 0
          open[key] = e
        end
      else
        e.kind = Kinds[kind]
        if kind == 0xA0 then e.note, e.value = d1, d2
        elseif kind == 0xB0 then e.cc, e.value = d1, d2
        elseif kind == 0xC0 then e.program = d1
        elseif kind == 0xD0 then e.value = d1
        else e.value = d1 + d2 * 128 - 8192 end
      end
      if e.kind then insert(seq, e) end
      count = count + 1
      if step and count % 64 == 0 then step() end
    end
    if song.beats and not file_time then beat = max(beat, track.ends / song.division) end
    for _, e in pairs(open) do e.length = beat - e.beat end     -- (a note with no end: the track's)
    last = max(last, beat)
  end
  if file_time then last = max(last, song.length / 60000 * bpm) end
  local bar = bar_of(seq)
  local length = max(ceil(last / bar - 1e-6), 1) * bar
  -- What is just on that line would never play in a loop: a note takes the next bar in; a pedal let go, a controller,
  -- a bend are the end of what was before, so they come just before the line
  local on_it = {}
  for at in seq:between(length - 1e-6 * bar, huge) do on_it[#on_it + 1] = at end
  for _, at in ipairs(on_it) do if at.kind == "note" then seq.length = length + bar return true end end
  for _, at in ipairs(on_it) do seq:move(at, length - M.BeforeEnd) end
  seq.length = length
  return true
end

function M.load(path, opts, fn)
  if type(opts) == "function" then opts, fn = nil, opts end
  opts = opts or {}
  if type(path) ~= "string" then return nil, "sequence.load: not a path" end
  local size, why = lfs.attributes(path, "size")
  if not size then return nil, ("%s: %s"):format(path, tostring(why or "not there")) end
  local seq = M.new(opts)
  seq.name = path:match("([^/:]*)$"):gsub("%.[mM][iI][dD][iI]?$", "")
  local function read_all(step)
    local song, err = smfplay.load(path, step)
    if not song then return nil, err end
    return fill(seq, song, opts, step)
  end
  if size <= smfplay.StepBytes then
    local ok, err = read_all()
    if not ok then return nil, ("%s: %s"):format(path, tostring(err)) end
    if fn then fn(seq) end
    return seq
  end
  seq.loading = true
  sched.work(read_all, function(ran, ok, err)
    seq.loading = nil
    if not (ran and ok) then
      seq.error = ("%s: %s"):format(path, tostring(ran and err or ok))
      halt(seq)
      fault.warn("sequence", seq.error)
      return
    end
    if seq.active then begin(seq) end
    if fn then fn(seq) end
  end, smfplay.StepUs)
  return seq
end

---------------------------------------------------------------------------
-- A panic, a script that goes (nobody's hooks: they stay as the script that required this first goes)

hooks.on("midi.panic", function(channel)
  look()
  for _, seq in ipairs(active) do
    if channel == nil then seq:stop()
    elseif seq.to == nil then
      for i = seq.n, 1, -1 do
        if floor(seq.keys[i] / 128) == channel - 1 then end_note(seq, i, position) end
      end
    end
  end
end, { name = "sequence", owner = false })

local function stop_all(owner, any)
  for _, seq in ipairs(active) do if any or seq.owner == owner then seq:stop() end end
end
hooks.on_release("sequence", function(owner) stop_all(owner, false) end, function() stop_all(nil, true) end)

return M
