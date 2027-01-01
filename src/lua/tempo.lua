-- tempo.lua: musical time: a tempo, the position in beats, MIDI clock in
-- and out, and tasks timed in beats (arpeggios, step sequencers, LFOs in
-- time with the music).
--
--   tempo.bpm()                  the tempo now, in beats a minute (the MIDI
--                                clock's while it drives)
--   tempo.set_bpm(bpm)           the internal tempo (held to tempo.bpm's range)
--   tempo.tap()                  a tap in time: from the second on the internal tempo is that of the last
--                                tempo.Taps between them, a whole bpm. The tempo, and how many
--                                taps it is from (1: the first, or one after tempo.TapPause: nothing is changed);
--                                nil and why while a MIDI clock drives
--   tempo.source()               what drives the beat now: "internal" or "midi"
--   tempo.beat()                 the position in beats (quarter notes) since
--                                the last Start; it has a fraction
--   tempo.running()              true from Start (or Continue) to Stop
--   tempo.moving()               whether the beat moves on by itself: always with the internal clock
--                                (tempo.stop() stops no beat), with MIDI's while its clocks come
--                                and no Stop holds it (it may have started before we did)
--   tempo.follows()              the device whose MIDI clock is followed (nil: none came yet, or
--                                tempo.source is "internal"), whether its clocks still
--                                arrive, and the ms since the last one. running() says what
--                                the transport said last: a cable pulled out sends no Stop
--   tempo.bar()                  the beats in a bar (a beat is a quarter note: 4/4 has 4, 6/8 has 3, 7/8 has 3.5)
--   tempo.time_signature()       its text, "4/4"; tempo.set_time_signature(text): true, or nil and why
--   tempo.next([beats])          the next line of a grid of so many beats from beat 0, or this very beat (none given: a bar's)
--   tempo.start(), tempo.stop(), tempo.continue()
--                                the transport, as MIDI's Start, Stop and
--                                Continue; start goes back to beat 0. Only
--                                while the internal clock drives (else nil
--                                and why)
--   tempo.every(beats, fn, ...)  fn(beat, ...) every beats (1/4: sixteenths),
--                                on the grid (at whole multiples of beats);
--                                fn returning false stops it
--   tempo.at(beat, fn, ...)      fn(beat, ...) once, at that position
--   tempo.after(beats, fn, ...)  fn(beat, ...) once, beats from now
--   task:early(ms)               one of these called so long before its time, with how long that still is, in
--                                ms: fn(beat, delay, ...), for midi.note_on's delay: exact, whatever the
--                                main loop does. Returns the task
--   tempo.cancel(task)           or task:cancel(); true if it was pending
--   tempo.ms(beats)              how long beats last at the tempo now, in ms
--   tempo.steady()               the tempo for what must not waver with a MIDI clock's jitter
--                                (the delay's time: each move bends the echoes)
--   tempo.release(name), tempo.cancel_all(), tempo.list()
--
-- The settings (minidexed.lua, section tempo; a performance may set its own
-- tempo and time_signature): bpm, time_signature, source, swing, clock_out.
--
-- Where the beat comes from (tempo.source): "internal", the tempo set;
-- "midi", the MIDI clock that comes in (24 clocks a beat; Start goes to
-- beat 0, Song Position moves it, Stop holds it until
-- Continue or Start); "auto", the MIDI clock while one comes in and the
-- internal tempo when it has stopped for tempo.ClockTimeout ("auto" takes
-- no clock from the clock_out device: its echo). Of several devices that send
-- a clock the first is followed, and its Start and Stop, until it has been silent
-- for tempo.ClockTimeout (a DAW sends its clock to every port). In "auto" only a clock takes the beat: a Start
-- with none, from a keyboard's Play button, acts on the internal tempo (it is not sent to clock_out). The MIDI clock's
-- tempo is measured over the last tempo.ClockAverage clocks, from the times
-- the messages came in (not when Lua saw them), and the beat moves on
-- smoothly between clocks.
--
-- The steady tempo is the internal one's, or the MIDI clock's as it settled: it stays where it is while
-- the clock is within half a percent of it (tempo.Drift, over 4 s), and goes at once with a real change (over 2%,
-- tempo.Change, in the last 0.75 s). A clock that stops leaves it, so that the echoes still
-- sounding do not bend; tempo.set_bpm, or a performance, sets it again.
--
-- Swing (tempo.swing, 50-75%): in a task every 1/2, 1/4 or 1/8 beat, each
-- second step comes later, so the first of each pair takes swing% of the
-- pair's time: 50 is straight, 67 a triplet feel.
--
-- The tasks run from the main loop (main.tick, after sched), so a task runs
-- up to one main-loop pass late. A periodic task that fell behind (the
-- beat jumped) goes on from the next step on its grid; the steps it missed
-- are dropped. A task made by tempo.after keeps its distance when the beat
-- jumps (Start, Song Position): a gate a script ends with it still ends
-- when a DAW loops back (not while its Stop holds the beat: a note off is safer in
-- sched.after(tempo.ms(beats), ...)); one made by tempo.at waits for its position.
-- A task belongs to the script that was loading, or whose hook
-- or task was running, when it was made: unloading the script cancels it.
-- A task that raises an error is logged and cancelled. System Reset
-- cancels every task (as sched's).
--
-- Clock out (tempo.clock_out, a device name): while the internal tempo
-- drives, 24 clocks a beat go out of it, and Start, Stop and Continue.
--
-- Hooks: tempo.start, tempo.stop, tempo.continue (no arguments), from MIDI
-- or from the functions above; tempo.clock (state, device, before): state "coming" as a device's clock is
-- followed (its first, one back after a silence, or another device that has taken over: before is
-- the one until then), "lost" when none has come for tempo.ClockTimeout. The log says the same
-- (at most tempo.ClockLines a minute).
--
-- For tests, tempo.new(clock, send [, news]) makes a tempo of its own: clock returns
-- microseconds, send(status) sends a clock message, news is given what the hook tempo.clock is.

local hooks = require "hooks"
local sched = require "sched"
local util = require "util"
local ffi = require "ffi"
local native = require "native"
local config = require "config"
local kinds = require "kinds"
local perffile = require "perffile"
local signature = require "signature"
local log = util.logger("tempo")
-- Menu and midi are required where used: they require this module.

local M = {}

M.PPQ = 24                      -- MIDI clocks a beat
M.ClockTimeout = 500            -- ms without a MIDI clock before "auto" goes internal
M.StartWait = 200               -- ms from a Start to its first clock, at most: that clock is then beat 0
M.ClockAverage = 24             -- MIDI clock intervals the tempo is measured over
M.Change, M.Drift = 0.02, 0.005 -- (the steady tempo's: parts of it)
M.ClockLines = 6                -- log lines a minute, at most, about the clock coming and going
M.LostMs = 4000                 -- ms the display says that it was lost
M.Taps, M.TapPause = 4, 2000    -- (tempo.tap: so many times between taps, and the ms after which one is a first again)
M.Pause = 3                     -- (a clock this many times late is one that had stopped)

-- The tempo's range and the sources are the settings' (tempo.bpm,
-- tempo.source); a performance's tempo has the same range
local BPM = config.row("tempo.bpm")
assert(perffile.by_path.tempo.max == BPM.max, "perffile.lua: tempo: its max is not tempo.bpm's")

local Signature = config.row("tempo.time_signature")

local Clock, Start, Continue, Stop, SongPosition = 0xF8, 0xFA, 0xFB, 0xFC, 0xF2
local floor, ceil = math.floor, math.ceil

local run_task = sched.run_task         -- (as sched's tasks run)
local function describe(t) return ("tempo task %s#%d"):format(t.owner or "", t.seq) end

local Tempo = {}
Tempo.__index = Tempo

local Task = {}
Task.__index = Task

function Task:cancel()
  return self.tempo:cancel(self)
end

function Task:early(ms)
  self.ahead = ms
  return self
end

local function clamp_bpm(bpm)
  return util.clamp(bpm, BPM.min, BPM.max)
end

function M.new(clock, send, news)
  local now = clock()
  return setmetatable({
    clock = clock, send = send, news = news or function() end,
    set = config.default("tempo.bpm"), source_set = config.default("tempo.source"),
    swing = config.default("tempo.swing"), out = false,
    driving = "internal",
    taps = {},                  -- when the last taps came (tempo.tap)
    lost = nil,                 -- internal: the tempo of the MIDI clock that fell silent, till another is set or comes
    t0 = now, b0 = 0,           -- internal: at time t0, beat b0
    base = 0, count = -1,               -- MIDI: beat base at clock 0
    last = nil, seen = nil,             -- the last clock's time; any clock message's
    from = nil,                 -- when the beat was at the last clock's
    halted = false,                     -- MIDI Stop: the clocks do not move the beat
    leader = nil, led = nil,            -- the device whose clock is followed, and when its last came
    coming = false,                     -- (and whether they come, as last told: tempo.clock)
    cue = nil, cued = nil,              -- internal: the beat a Start or a Song Position said, and when
    gaps = {}, gap_i = 0, gap_sum = 0, gap_n = 0,
    running_ = false,
    stops = 0, goes = 0,                -- how many Stops of a MIDI clock's there were, and how many Starts and Continues: sequence.lua, looper.lua
    jumps = 0, jumped = 0,              -- how often the beat has jumped (Start, Song Position), and where to: sequence.lua
    tasks = {}, seq = 0, ran = 0, errors = 0,
    out_next = nil,                     -- the beat of the next clock out
    steady_ = config.default("tempo.bpm"),
    times = {}, clocks = 0,             -- MIDI: when the last Ring clocks came ([n % Ring]: the nth)
    held = nil, since = 0,              -- the steady tempo's period (us), and the clock it is from
    settled = 0,                        -- (and how well it is measured: Settle)
  }, Tempo)
end

---------------------------------------------------------------------------
-- The beat

-- The MIDI clock's period (us), or nil before two clocks
function Tempo:period()
  if self.gap_n == 0 then return nil end
  return self.gap_sum / self.gap_n
end

function Tempo:bpm()
  local p = self.driving == "midi" and self:period()
  if p then return 60e6 / (p * M.PPQ) end
  return self.lost or self.set
end

function Tempo:source()
  return self.driving
end

function Tempo:beat(now)
  now = now or self.clock()
  if self.driving == "midi" then
    if self.count < 0 then return self.base end
    local pos = self.base + self.count / M.PPQ
    local p = self:period()
    if p and not self.halted then
      -- between clocks: on at the tempo, to the next clock at most
      local f = (now - self.from) / p
      if f > 1 then f = 1 elseif f < 0 then f = 0 end
      pos = pos + f / M.PPQ
    end
    return pos
  end
  return self.b0 + (now - self.t0) * (self.lost or self.set) / 60e6
end

function Tempo:running()
  return self.running_
end

function Tempo:moving(now)
  if self.driving == "internal" then return true end
  return not self.halted and self.last ~= nil and (now or self.clock()) - self.last < M.ClockTimeout * 1000
end

function Tempo:follows(now)
  if not self.led or self.source_set == "internal" then return nil, false end
  local us = math.max((now or self.clock()) - self.led, 0)
  return self.leader or "?", us <= M.ClockTimeout * 1000, us / 1000
end

function Tempo:tell_clock(state, before)
  self.news(state, self.leader, before)
  if hooks.lists["tempo.clock"] then hooks.run("tempo.clock", state, self.leader, before) end
end

function Tempo:ms(beats)
  return beats * 60000 / self:bpm()
end

-- The internal clock goes on from here (its beat stays where it is)
function Tempo:anchor(now, beat)
  self.b0, self.t0 = beat or self:beat(now), now
end

function Tempo:set_bpm(bpm)
  -- (a setter: nil and why, not an error)
  if type(bpm) ~= "number" or bpm ~= bpm then return nil, "tempo.set_bpm: not a number" end
  local now = self.clock()
  if self.driving == "internal" then self:anchor(now) end
  self.set, self.lost = clamp_bpm(bpm), nil
  if self.driving == "internal" then self.steady_ = self.set end
  return self.set
end

-- (the beat stays where it is: a tap that moved it to a bar's first would have the loops jump)
function Tempo:tap()
  if self.driving == "midi" then return nil, "tempo.tap: a MIDI clock drives the tempo" end
  local now, taps = self.clock(), self.taps
  if #taps > 0 and now - taps[#taps] > M.TapPause * 1000 then taps = {} self.taps = taps end
  taps[#taps + 1] = now
  if #taps > M.Taps + 1 then table.remove(taps, 1) end
  if #taps > 1 then
    self:set_bpm(floor(60e6 * (#taps - 1) / math.max(now - taps[1], 1) + 0.5))
  end
  return self:bpm(), #taps
end

---------------------------------------------------------------------------
-- Tasks

local function align(beat, period)
  return ceil(beat / period - 1e-9) * period + 0        -- (+ 0: not -0)
end

-- Every task's next step on its grid, from beat on (the beat jumped from
-- beat from): tempo.after's tasks keep their distance (else one due past
-- a DAW's loop end never ran: a gate's note held)
function Tempo:realign(beat, from)
  self.jumps, self.jumped = self.jumps + 1, beat
  for _, t in ipairs(self.tasks) do
    if t.period then
      t.next = align(beat, t.period)
    elseif t.relative and from then
      t.next = t.next - from + beat
    end
  end
end

-- (a finite number: another, or nil, NaN or inf, failed every later
-- tempo.run, which stopped every script's tasks, or never ran)
local function finite(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge end

function Tempo:add(next, period, fn, ...)
  assert(type(fn) == "function", "tempo: not a function")
  assert(finite(next), "tempo: the beat is not a finite number")
  self.seq = self.seq + 1
  local t = setmetatable({
    tempo = self, next = next, period = period, fn = fn,
    args = { n = select("#", ...), ... }, seq = self.seq,
    owner = hooks.owner_now(),
  }, Task)
  self.tasks[#self.tasks + 1] = t
  return t
end

function Tempo:every(beats, fn, ...)
  assert(finite(beats) and beats > 0, "tempo.every: beats must be above 0")
  return self:add(align(self:beat(), beats), beats, fn, ...)
end

function Tempo:at(beat, fn, ...)
  return self:add(beat, nil, fn, ...)
end

function Tempo:after(beats, fn, ...)
  assert(beats == nil or finite(beats), "tempo.after: beats is not a finite number")
  local t = self:add(self:beat() + (beats or 0), nil, fn, ...)
  t.relative = true
  return t
end

function Tempo:cancel(t)
  if not t or t.cancelled then return false end
  t.cancelled = true
  for i, x in ipairs(self.tasks) do
    if x == t then
      table.remove(self.tasks, i)
      return true
    end
  end
  return false
end

function Tempo:release(owner)
  local mine = {}
  for _, t in ipairs(self.tasks) do
    if t.owner == owner then mine[#mine + 1] = t end
  end
  for _, t in ipairs(mine) do self:cancel(t) end
  return #mine
end

function Tempo:cancel_all()
  for _, t in ipairs(self.tasks) do t.cancelled = true end
  self.tasks = {}
end

function Tempo:list()
  local copy = {}
  for i, t in ipairs(self.tasks) do copy[i] = t end
  return copy
end

-- When a task runs: its step, later if it is a swung one
local Swung = { [0.5] = true, [0.25] = true, [0.125] = true }
function Tempo:due(t)
  if t.period and self.swing ~= 50 and Swung[t.period]
     and floor(t.next / t.period + 0.5) % 2 == 1 then
    return t.next + t.period * (self.swing - 50) / 50
  end
  return t.next
end

local function before(a, b)
  return a.due_ < b.due_ or (a.due_ == b.due_ and a.seq < b.seq)
end

---------------------------------------------------------------------------
-- The transport

function Tempo:transport(what, now, from)
  if what == "start" or what == "continue" then
    self.running_, self.goes = true, self.goes + 1
  else
    self.running_ = false
  end
  if what == "start" then
    self:realign(self:beat(now), from)
    self.jumped = 0
  end
  if hooks.lists["tempo." .. what] then hooks.run("tempo." .. what) end
end

local Message = { start = Start, stop = Stop, continue = Continue }

-- start, stop, continue from Lua: the internal clock only
function Tempo:control(what)
  if self.driving ~= "internal" then
    return nil, "the MIDI clock drives the tempo (its Start and Stop)"
  end
  local now = self.clock()
  local from = self:beat(now)
  if what == "start" then
    self:anchor(now, 0)
    self.out_next = 0
  end
  if self.out then self.send(Message[what]) end
  self:transport(what, now, from)
  return true
end

---------------------------------------------------------------------------
-- MIDI clock in

function Tempo:take_midi(now)
  if self.driving == "midi" then return end
  local cued = self.cue and now - self.cued < M.StartWait * 1000
  self.base, self.count = cued and self.cue or self:beat(now), -1
  self.cue, self.lost = nil, nil
  self.last, self.halted = nil, false
  self.gaps, self.gap_i, self.gap_sum, self.gap_n = {}, 0, 0, 0
  self.clocks, self.held = 0, nil
  self.driving = "midi"
end

function Tempo:release_midi(now)
  if self.driving ~= "midi" then return end
  self:anchor(now)
  self.driving = "internal"
  self.out_next = nil
end

function Tempo:add_gap(d)
  local i = self.gap_i % M.ClockAverage + 1
  self.gap_i = i
  if self.gaps[i] then
    self.gap_sum = self.gap_sum - self.gaps[i]
  else
    self.gap_n = self.gap_n + 1
  end
  self.gaps[i] = d
  self.gap_sum = self.gap_sum + d
end

function Tempo:steady() return self.steady_ end

-- A MIDI clock at t (us) for the steady tempo: the time it took for the last so many. A jitter of a few ms is
-- under 1% of the short time, and a thousandth of the long one
local Ring = 512
local Short = 0.75e6                                    -- us
local Settle = { 1.5e6, 3.8e6 }                         -- (at 300 bpm 4 s is 480 clocks)
function Tempo:steady_clock(t)
  local n, times = self.clocks, self.times
  times[n % Ring] = t
  local p = self:period()
  if not p then return end
  local k = math.min(ceil(Short / p), Ring - 1)
  if n <= k then return end
  local now, held = (t - times[(n - k) % Ring]) / k, self.held
  if not held or math.abs(now / held - 1) > M.Change then
    self.held, self.since, self.settled = now, n, 0
  else
    -- to a better measure as soon as there is one, twice; then only if it is off
    local w = math.min(n - self.since, floor(4e6 / held), Ring - 1)
    if w * held < (Settle[self.settled + 1] or Settle[#Settle]) then return end
    now = (t - times[(n - w) % Ring]) / w
    if self.settled < #Settle then self.settled = self.settled + 1
    elseif math.abs(now / held - 1) > M.Drift then self.since, self.settled = n, 1
    else return end
    self.held = now
  end
  self.steady_ = clamp_bpm(60e6 / (self.held * M.PPQ))
end

local function song_beat(d1, d2) return ((d1 or 0) + (d2 or 0) * 128) / 4 end   -- (in sixteenths)

-- The transport of a device that sends no clock (yet: a DAW's Start comes just before its first), on
-- the internal one
function Tempo:midi_transport(status, t, d1, d2)
  local what = status == Start and "start" or status == Stop and "stop" or status == Continue and "continue"
  local from, to = self:beat(t), nil
  if status == Start or status == Continue then self.halted = false end          -- (its first clock may come a little later)
  if status == Stop then self.cue = nil
  elseif status == Continue then to = self.cue          -- (from the Song Position before it)
  else to = status == Start and 0 or song_beat(d1, d2) end
  if to then
    self:anchor(t, to)
    self.cue, self.cued, self.out_next = to, t, nil
    if what ~= "start" then self:realign(to, from) end  -- (transport does a start's)
  end
  if what then self:transport(what, t, from) end
end

-- A MIDI real-time or song position message that came in at time t (us,
-- this clock's time). d1, d2: Song Position's data.
local Timing = { [Clock] = true, [Start] = true, [Continue] = true, [Stop] = true,
     [SongPosition] = true }
function Tempo:midi(status, t, d1, d2, device)
  -- (not Active Sensing and such: a keyboard's would hold the beat)
  if self.source_set == "internal" or not Timing[status] then return end
  -- "auto": not from the device the clock goes out to (its echo, through
  -- a DAW's MIDI thru or a merge, took the beat, which stopped the clock
  -- out; it went back to internal after M.ClockTimeout, and so on)
  if self.source_set == "auto" and device and device == self.out then return end
  if self.leader and device ~= self.leader and t - self.led < M.ClockTimeout * 1000 then return end
  local before, first = self.leader, false
  if status == Clock then
    first = not self.coming or device ~= before
    self.leader, self.led, self.coming = device, t, true
  elseif self.source_set == "auto" and self.driving == "internal" then
    return self:midi_transport(status, t, d1, d2)
  end
  self:take_midi(t)
  self.seen = t
  if status == Clock then
    if self.last then
      local d = t - self.last
      if d > 0 and d < M.ClockTimeout * 1000 then
        self:add_gap(d)
      end
      if d > M.Pause * (self.held or d) then    -- (it had stopped: the times before are no measure)
        self.clocks, self.since = 0, 1
      end
    end
    self.last = t
    self.clocks = self.clocks + 1
    self:steady_clock(t)
    if not self.halted then
      self.count, self.from = self.count + 1, t
    end
    if first then self:tell_clock("coming", before ~= device and before or nil) end
  elseif status == Start then
    local from = self:beat(t)
    self.base, self.count, self.halted = 0, -1, false
    self:transport("start", t, from)
  elseif status == Continue then
    self.halted, self.from = false, t   -- (no jump to the next clock)
    self:transport("continue", t)
  elseif status == Stop then
    -- the beat holds at the last clock; Continue goes on from there
    self.halted, self.stops = true, self.stops + 1
    self:transport("stop", t)
  elseif status == SongPosition then
    -- in sixteenths; the next clock is at that position
    local from = self:beat(t)
    self.base, self.count = song_beat(d1, d2), -1
    self:realign(self.base, from)
  end
end

---------------------------------------------------------------------------
-- Every main-loop pass

function Tempo:run()
  local now = self.clock()
  if self.driving == "midi" and self.source_set == "auto"
     and (not self.seen or now - self.seen > M.ClockTimeout * 1000) then
    local bpm = self.held and self.steady_ or self:period() and self:bpm()
    self:release_midi(now)
    -- (a cable came out: on as it was. After a Stop its own tempo is as good)
    if bpm and not self.halted then self.lost = clamp_bpm(bpm) end
  end
  if self.coming and (now - self.led > M.ClockTimeout * 1000 or self.source_set == "internal") then
    self.coming = false
    self:tell_clock("lost")
  end
  local pos = self:beat(now)

  if self.out and self.driving == "internal" then
    local step = 1 / M.PPQ
    if not self.out_next or pos - self.out_next > 1 then
      self.out_next = align(pos, step)  -- (the beat jumped)
    end
    while self.out_next <= pos + 1e-9 do
      self.send(Clock)
      self.out_next = self.out_next + step
    end
  end

  local tasks = self.tasks
  if #tasks == 0 then return end
  local due
  local moves = self:moving(now)        -- (while the beat stands nothing is called before it)
  for _, t in ipairs(tasks) do
    t.due_ = self:due(t)
    if t.due_ <= pos + 1e-9 + (t.ahead and moves and t.ahead / self:ms(1) or 0) then
      due = due or {}
      due[#due + 1] = t
    end
  end
  if not due then return end
  if #due > 1 then table.sort(due, before) end

  for _, t in ipairs(due) do
    if not t.cancelled then
      local ok, result
      if t.ahead then
        ok, result = run_task(self, t, describe, t.next, math.max(self:ms(t.due_ - pos), 0), unpack(t.args, 1, t.args.n))
      else
        ok, result = run_task(self, t, describe, t.next, unpack(t.args, 1, t.args.n))
      end
      if ok and t.period and result ~= false and not t.cancelled then
        t.next = t.next + t.period
        -- more than a step behind: on from the grid's next
        if t.next < pos - 1e-9 then t.next = align(pos, t.period) end
      else
        self:cancel(t)
      end
    end
  end
end

---------------------------------------------------------------------------
-- The system's tempo, on sched's clock


local out_buf = ffi.new("uint8_t[1]")
local function send_out(status)
  local device = M.default.out
  if not device then return end
  out_buf[0] = status
  require("midi").send(device, out_buf, 1)
end

-- The clock's comings and goings in the log: a loose cable must not fill it
local lines, minute, left_out = 0, nil, 0
local function news(state, device, before)
  local now = sched.now() / 60e6
  if not minute or now - minute >= 1 then
    if left_out > 0 then log("the MIDI clock came or went %d more times", left_out) end
    lines, minute, left_out = 0, now, 0
  end
  if lines >= M.ClockLines then left_out = left_out + 1 return end
  lines = lines + 1
  device = device or "?"
  if state == "coming" then
    log("the MIDI clock is %s's%s", device, before and (" now (it was %s's)"):format(before) or "")
  elseif M.default.source_set == "midi" then
    log("no MIDI clock from %s any more: the beat waits for one", device)
    if not M.default.halted then require("display").message("MIDI clock", "Lost", "The beat waits", M.LostMs, true) end
  elseif M.default.source_set == "auto" then
    log("no MIDI clock from %s any more: on by itself at %.1f bpm", device, M.default:bpm())
    if not M.default.halted then
      require("display").message("MIDI clock", "Lost", ("On at %.0f bpm"):format(M.default:bpm()), M.LostMs, true)
    end
  end
end

local default = M.new(sched.now, send_out, news)
M.default = default

for _, name in ipairs { "bpm", "set_bpm", "tap", "source", "beat", "running", "ms",
      "moving", "follows", "steady", "every", "at", "after", "cancel", "release",
      "cancel_all", "list" } do
  M[name] = function(...) return default[name](default, ...) end
end
M.BeatMs = 10                   -- the engine told where the beat is so often: a voice's LFOs keep to it (notemod.lua).
                                -- While a song is stopped it runs on, so that they do not stand still
local beat_at = 0
local told = nil                -- (what the effects have)
function M.run()
  default:run()
  local bpm = default.steady_
  if bpm ~= told then
    told = bpm
    native.md_fx_tempo(bpm)
  end
  local now = default.clock()
  if now >= beat_at then
    beat_at = now + M.BeatMs * 1000
    native.md_beat(default:bpm(), default:beat(), default:moving() and 1 or 0)
  end
end
function M.start() return default:control("start") end
function M.stop() return default:control("stop") end
function M.continue() return default:control("continue") end

-- A MIDI message as it came in (midi.lua): time is the event's 32-bit
-- microseconds
function M.midi_in(status, time, d1, d2, device)
  local now = sched.now()
  local age = (tonumber(native.md_clock_us()) - time) % 4294967296
  default:midi(status, now - age, d1, d2, device)
end

-- The time signature: nothing plays by it but those who ask for the bar
local current, settings_signature, bar = nil, config.default("tempo.time_signature"), 4
function M.time_signature() return current end
function M.bar() return bar end
function M.set_time_signature(text)
  local v = kinds.check.choice(text, Signature)
  if not v then return nil, ("tempo.set_time_signature: %s is not %s"):format(tostring(text), kinds.expect(Signature)) end
  current, bar = v, signature.beats(v)
  return true
end
M.set_time_signature(settings_signature)

function M.next(beats)
  beats = beats or bar
  return align(default:beat(), beats)
end

-- A performance's ("settings": the settings'), and what one saves
function M.apply_signature(v) M.set_time_signature(v ~= "settings" and v or settings_signature) end
function M.saved_signature() return current ~= settings_signature and current or "settings" end

-- The settings: tempo.bpm, time_signature, source, swing, clock_out
local settings_bpm = config.default("tempo.bpm")
local function configure_rest(cfg)      -- (all but the bpm: a performance may have set that)
  local t = cfg.tempo
  M.configure_source(t.source)
  default.swing = t.swing
  default.out = t.clock_out or false
  default.out_next = nil
end
function M.configure(cfg)
  settings_bpm = cfg.tempo.bpm
  default:set_bpm(settings_bpm)
  configure_rest(cfg)
end

-- A performance's tempo (perf.tempo; 0 or nil: the settings')
function M.apply(bpm)
  local lost = not (bpm and bpm > 0) and default.lost or nil    -- (a lost clock's goes on till another is asked for)
  if lost then default.set = settings_bpm return end
  default:set_bpm(bpm and bpm > 0 and bpm or settings_bpm)
end

-- What a performance saves: the internal tempo, 0 if it is the settings'
function M.saved()
  return default.set ~= settings_bpm and default.set or 0
end

-- MIDI menu: Tempo (the internal bpm), Time Sig and Clock (what drives the beat)
hooks.on("menu.build", function(menus)
  local menu = require "menu"
  local list = menus.midi
  list[#list + 1] = menu.value_item {
    name = "Tempo", min = BPM.min, max = BPM.max,
    get = function() return floor((default.lost or default.set) + 0.5) end,
    set = function(v) default:set_bpm(v) end, format = function(v) return v .. " bpm" end,
  }
  list[#list + 1] = menu.value_item {
    name = "Time Sig", choices = Signature.choices, get = M.time_signature, set = M.set_time_signature,
  }
  list[#list + 1] = menu.target_item("Clock", "tempo.source")
  list[#list].kept = true
end, { name = "tempo" })

function M.configure_source(source)
  default.source_set = source
  if source == "internal" then
    default:release_midi(default.clock())
  elseif source == "midi" then
    default:take_midi(default.clock())  -- held until a clock comes
  end
end

-- (what plays follows a setting unless it is the performance's own, which a save has to have still)
config.on_change("tempo.bpm", function(cfg)
  if M.saved() == 0 then return M.configure(cfg) end
  settings_bpm = cfg.tempo.bpm
end)
config.on_change("tempo.time_signature", function(cfg)
  local own = M.saved_signature() ~= "settings"
  settings_signature = cfg.tempo.time_signature
  if not own then M.set_time_signature(settings_signature) end
end)
config.on_change({ "tempo.source", "tempo.swing", "tempo.clock_out" }, configure_rest)

hooks.on_release("tempo", M.release, M.cancel_all)      -- (scripts.unload)

return M
