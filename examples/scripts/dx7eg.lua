-- dx7eg.lua: the DX7's envelopes, worked out in Lua and played through
-- the operators' gains (curves.lua's opN.gain targets), to show that a
-- script's envelope can be as exact as the engine's own.
--
-- When it is on, each operator's own EG in the TGs it plays is opened up
-- (levels 1-3 at 99, rates 2 and 3 at 99: the operator rises at its own
-- rate 1 to its full level, and stays there) and the script moves the
-- operator's gain along the difference from the curve that the voice's EG
-- would have given: the same arithmetic as the engine's (Synth_Dexed's
-- env.cpp, below), so the same levels at the same times. At a key up both
-- EGs go on to level 4 at rate 4, as the DX7's do, and the gain follows
-- the difference again.
--
-- Menu: DX7 EG (at the end of the main menu)
--   TG      the first TG; its voice is the one played
--   Voices  how many TGs, from that one, share the notes: one note each
--           (a curve moves a whole TG, so each note needs a TG of its own;
--           1: one note at a time)
--   On      on or off
--
-- Give the TGs a MIDI channel of their own: the script takes that
-- channel's notes (every channel's, if the first TG is on Omni) and its
-- sustain pedal, and gives each note to a TG itself, with that TG's note
-- limits, note shift and the voice's transpose. A performance saved while it
-- is on has the voices as they were, not with their EGs opened up. Loading a
-- performance, or a program change on the channel, turns it off. A note given a TG that is still sounding the one before (its
-- release: a curve moves the whole TG) cuts that one short.
--
-- How close it comes: the gain moves in 0.75 dB steps (as the DX7's output
-- level), and the curve is read once an audio buffer (2.7 ms at 48 kHz,
-- chunk 256): within about 0.5 dB of the engine's levels, 0.2 dB on
-- average, past an attack's first few ms. Left out: the DX7II's EG shift, and the amplitude
-- modulation's depth (it follows the operator's own EG, now at the top).
-- notes/synth.md (Modulation) has the measurements.

local floor, min = math.floor, math.min
local voices = require "voices"
local OpSize, VoiceSize = voices.OpSize, voices.VoiceSize

-- Where an operator's field is among its bytes (voices.OpFields), and the
-- operator (1-6; the voice keeps OP6 first) in the voice
local function field(name) return voices.OpField[name][2] end
local Rate1, Level1 = field "rate1", field "level1"
local function op_offset(op) return (6 - op) * OpSize end

---------------------------------------------------------------------------
-- The model: the engine's EG (Synth_Dexed's env.cpp, with
-- ACCURATE_ENVELOPE), one block of 64 samples at a time, as the engine
-- reads it. Levels as the engine has them: 2^16 is 0.0235 dB.

local Model = { Block = 64 }

local LevelLUT = { [0] = 0, 5, 9, 13, 17, 20, 23, 25, 27, 29, 31, 33, 35, 37, 39, 41, 42, 43, 45, 46 }
local Statics = { [0] = 1764000, 1764000, 1411200, 1411200, 1190700, 1014300, 992250,
  882000, 705600, 705600, 584325, 507150, 502740, 441000, 418950,
  352800, 308700, 286650, 253575, 220500, 220500, 176400, 145530,
  145530, 125685, 110250, 110250, 88200, 88200, 74970, 61740,
  61740, 55125, 48510, 44100, 37485, 31311, 30870, 27562, 27562,
  22050, 18522, 17640, 15435, 14112, 13230, 11025, 9261, 9261, 7717,
  6615, 6615, 5512, 5512, 4410, 3969, 3969, 3439, 2866, 2690, 2249,
  1984, 1896, 1808, 1411, 1367, 1234, 1146, 926, 837, 837, 705,
  573, 573, 529, 441, 441 }
local Q24, Q16 = 2 ^ 24, 2 ^ 16

function Model.scaleoutlevel(l) return l >= 20 and 28 + l or LevelLUT[l] end

local Env = {}
Env.__index = Env

-- An EG as a note starts it: rates and levels (4 each, 0-99), the
-- operator's output level (Model.outlevel), its rate scaling
-- (Model.rate_scaling) and the sample rate
function Model.env(rates, levels, outlevel, rate_scaling, rate)
  local e = setmetatable({ rates = rates, levels = levels, ol = outlevel, rs = rate_scaling,
                           srm = floor(44100 / rate * Q24), level = 0, down = true }, Env)
  e:advance(0)
  return e
end

function Env:advance(ix)
  self.ix = ix
  if ix >= 4 then return end
  local newlevel = self.levels[ix + 1]
  local actual = floor(Model.scaleoutlevel(newlevel) / 2) * 64 + self.ol - 4256
  if actual < 16 then actual = 16 end
  self.target = actual * Q16
  self.rising = self.target > self.level
  local qrate = min(floor(self.rates[ix + 1] * 41 / 64) + self.rs, 63)
  if self.target == self.level or (ix == 0 and newlevel == 0) then
    local r = min(self.rates[ix + 1] + self.rs, 99)
    local count = r < 77 and Statics[r] or 20 * (99 - r)
    if r < 77 and ix == 0 and newlevel == 0 then count = floor(count / 20) end
    self.static = floor(count * self.srm / Q24)
  else
    self.static = 0
  end
  self.inc = floor((4 + qrate % 4) * 2 ^ (2 + 6 + floor(qrate / 4)) * self.srm / Q24)
end

-- The next block's level
function Env:sample()
  if self.static ~= 0 then
    self.static = self.static - Model.Block
    if self.static <= 0 then
      self.static = 0
      self:advance(self.ix + 1)
    end
  end
  if self.ix < 3 or (self.ix < 4 and not self.down) then
    if self.static ~= 0 then                    -- luacheck: ignore (as env.h)
    elseif self.rising then
      if self.level < 1716 * Q16 then self.level = 1716 * Q16 end
      self.level = self.level + floor((17 * Q24 - self.level) / Q24) * self.inc
      if self.level >= self.target then
        self.level = self.target
        self:advance(self.ix + 1)
      end
    else
      self.level = self.level - self.inc
      if self.level <= self.target then
        self.level = self.target
        self:advance(self.ix + 1)
      end
    end
  end
  return self.level
end

function Env:keyup()
  if self.down then
    self.down = false
    self:advance(3)
  end
end

-- At rest: held at level 3 while the key is down, at level 4 after
function Env:resting() return self.ix >= (self.down and 3 or 4) and self.static == 0 end

-- The blocks from here on that each add the same step to the level, with
-- no stage starting or ending in them, and that step: math.huge at rest;
-- 0 if the next block is not one (Env:sample() it). A decay is one such
-- run, an attack a run for each 2^24 of level (its step is in proportion
-- to 17 * 2^24 less the level, in whole 2^24s), a wait one: so an EG is a
-- few straight lines, and is followed that way instead of block by block.
local Jump, Top = 1716 * Q16, 17 * Q24
function Env:plain()
  if self.static ~= 0 then return math.ceil(self.static / Model.Block) - 1, 0 end
  if not (self.ix < 3 or (self.ix < 4 and not self.down)) then return math.huge, 0 end
  local level = self.level
  if self.rising then
    if level < Jump then return 0, 0 end
    local m = floor((Top - level) / Q24)
    local step = m * self.inc
    local k = min(floor((Top - m * Q24 - level) / step) + 1,      -- (in this 2^24)
                  math.ceil((self.target - level) / step) - 1)    -- (short of the target)
    return k > 0 and k or 0, step
  end
  local k = math.ceil((level - self.target) / self.inc) - 1
  return k > 0 and k or 0, -self.inc
end

-- k blocks of Env:plain()'s
function Env:step(k, step)
  self.level = self.level + k * step
  if self.static ~= 0 then self.static = self.static - k * Model.Block end
end

-- n blocks on (as n Env:sample()s)
function Env:skip(n)
  while n > 0 do
    local k, step = self:plain()
    if k == math.huge then return end
    if k >= 1 then
      k = min(k, n)
      self:step(k, step)
      n = n - k
    else
      self:sample()
      n = n - 1
    end
  end
end

-- The EG an operator is given to play under the script's: its attack at
-- its own rate 1 (so that the two rise together, which a buffer's gain
-- could not follow) to the top, held there, then its own rate 4 and level 4
function Model.opened(rates, levels)
  return { rates[1], 99, 99, rates[4] }, { 99, 99, 99, levels[4] }
end

-- A voice's operator (1-6): its rates, its levels, and its offset in the voice
function Model.op(voice, op)
  local off = op_offset(op)
  local r, l = {}, {}
  for i = 1, 4 do r[i], l[i] = voice[off + Rate1 + i - 1], voice[off + Level1 + i - 1] end
  return r, l, off
end

-- dx7note.cpp's output level for an operator (its keyboard level scaling,
-- velocity): it matters only where a level is held at the bottom
local ExpScale = { [0] = 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 14, 16, 19, 23, 27, 33, 39, 47, 56, 66,
  80, 94, 110, 126, 142, 158, 174, 190, 206, 222, 238, 250 }
local VelData = { [0] = 0, 70, 86, 97, 106, 114, 121, 126, 132, 138, 142, 148, 152, 156, 160, 163,
  166, 170, 173, 174, 178, 181, 184, 186, 189, 190, 194, 196, 198, 200, 202,
  205, 206, 209, 211, 214, 216, 218, 220, 222, 224, 225, 227, 229, 230, 232,
  233, 235, 237, 238, 240, 241, 242, 243, 244, 246, 246, 248, 249, 250, 251,
  252, 253, 254 }
local function scale_curve(group, depth, curve)
  local s
  if curve == 0 or curve == 3 then
    s = floor(group * depth * 329 / 4096)
  else
    s = floor(ExpScale[min(group, 32)] * depth * 329 / 32768)
  end
  return curve < 2 and -s or s
end
local function cdiv(a, b) local q = a / b return q < 0 and -floor(-q) or floor(q) end  -- (C's)

local Level, Breakpoint, VelocitySens = field "level", field "breakpoint", field "velocity_sens"
local LeftDepth, RightDepth = field "left_depth", field "right_depth"
local LeftCurve, RightCurve = field "left_curve", field "right_curve"
local RateScaling = field "rate_scaling"
function Model.outlevel(voice, op, note, velocity)
  local off = op_offset(op)
  local ol = Model.scaleoutlevel(voice[off + Level])
  local offset = note - voice[off + Breakpoint] - 17
  if offset >= 0 then
    ol = ol + scale_curve(cdiv(offset + 1, 3), voice[off + RightDepth], voice[off + RightCurve])
  else
    ol = ol + scale_curve(cdiv(-(offset - 1), 3), voice[off + LeftDepth], voice[off + LeftCurve])
  end
  ol = min(127, ol) * 32
  local v = VelData[floor(math.max(0, min(127, velocity)) / 2)] - 239
  ol = ol + floor((voice[off + VelocitySens] * v + 7) / 8) * 16
  return ol < 0 and 0 or ol
end

function Model.rate_scaling(voice, op, note)
  local x = min(31, math.max(0, floor(note / 3) - 7))
  return floor(voice[op_offset(op) + RateScaling] * x / 8)
end

-- The gain curve (curves.lua's points: { ms, steps of 0.75 dB }) that takes
-- the own EG to the target's levels from their next block on, until both
-- rest (or for limit blocks): exact, the straight runs of both EGs
-- (Env:plain) joined; if that is more than 64 points, within tol steps of
-- the levels (0.1 or more, until 64 do). Also returns the blocks it covers
-- and the points before any were left out. Early by lead ms: half an audio buffer
-- (the curve is read at a buffer's start, for the whole buffer). The EGs
-- are left where the curve ends.
local GainStep = 2 ^ 21
function Model.curve(target, own, rate, limit, lead, tol)
  local ms = 1000 * Model.Block / rate
  local xs, vs = { 0 }, { (target:sample() - own:sample()) / GainStep }
  local b = 0
  while b < limit do
    local kt, st = target:plain()
    local ko, so = own:plain()
    local k = min(kt, ko, limit - b)
    if k == math.huge then break end            -- (both at rest)
    if k >= 1 then
      target:step(k, st) own:step(k, so)
    else
      target:sample() own:sample()
      k = 1
    end
    b = b + k
    xs[#xs + 1], vs[#vs + 1] = b, (target.level - own.level) / GainStep
  end
  tol = tol or 0.01
  while true do
    -- each segment as long as one line from its start keeps within tol of
    -- every point (the levels are straight between them): lo, hi are the
    -- slopes that do
    local pts = { { 0, vs[1] } }
    local a, va, lo, hi = xs[1], vs[1], -math.huge, math.huge
    local i, last = 2, xs[1]
    while i <= #xs do
      local d = xs[i] - a
      local l2 = math.max(lo, (vs[i] - tol - va) / d)
      local h2 = min(hi, (vs[i] + tol - va) / d)
      if l2 > h2 then           -- (never at the first point after a): a new segment from the last
        va = va + (lo + hi) / 2 * (last - a)
        a = last
        pts[#pts + 1] = { a * ms, va }
        lo, hi = -math.huge, math.huge
      else
        lo, hi, last, i = l2, h2, xs[i], i + 1
      end
    end
    if last > a then pts[#pts + 1] = { last * ms, va + (lo + hi) / 2 * (last - a) } end
    if #pts <= 64 then
      lead = lead or 0
      for _, p in ipairs(pts) do p[1] = math.max(0, p[1] - lead) end
      return pts, b, #xs
    end
    tol = tol < 0.1 and 0.1 or tol * 2
  end
end

if ... == "model" then return Model end         -- (tests and tools take the model alone)

---------------------------------------------------------------------------
-- The script

local ffi = require "ffi"
local hooks = require "hooks"
local menu = require "menu"
local synth = require "synth"
local curves = require "curves"
local sched = require "sched"
local config = require "config"
local channels = require "channels"
local util = require "util"

local cfg = { tg = 1, voices = 1, on = false }
local Rate = config.current.sound.sample_rate
local Lead = select(2, config.audio_chunk(config.current)) / 2000      -- (half a buffer, ms)
local Limit = floor(60 * Rate / Model.Block)    -- (an EG still moving after a minute: held there)

local group = {}        -- the TGs playing: { tg, ... }
local saved = {}        -- [tg] = { voice, ext, op_mask, ops (as a save has the extension), kept } as they were
local open              -- the voice with its EGs opened, as the TGs were given it
local ops = {}          -- [op] = { rates, levels } of the voice played (nil: left alone)
local voice             -- its bytes
local slots = {}        -- [tg][op] = the curve's slot
local playing = {}      -- [tg] = { note, velocity, t0 (us), up (us or nil), held (by the pedal) }
local sustain = false

local function envs(op, note, velocity)
  local r, l = ops[op][1], ops[op][2]
  local r2, l2 = Model.opened(r, l)
  local ol, rs = Model.outlevel(voice, op, note, velocity), Model.rate_scaling(voice, op, note)
  return Model.env(r, l, ol, rs, Rate),
         Model.env(r2, l2, ol, rs, Rate)
end

local warned = {}
local function warn(what)
  if not warned[what] then warned[what] = true print("dx7eg: " .. what) end
end

local function play_curves(tg, fn)
  slots[tg] = slots[tg] or {}
  for op = 1, 6 do
    if ops[op] then
      local pts = fn(op)
      local slot, err = curves.play { target = ("op%d.gain"):format(op), tg = tg, points = pts,
                                      interp = "linear", slot = slots[tg][op] }
      if slot then slots[tg][op] = slot else warn(("OP%d's curve: %s"):format(op, tostring(err))) end
    end
  end
end

-- The note the engine plays for a key on tg (its note limits and shift,
-- synthengine.cpp's ApplyNoteLimits, and the voice's transpose: Synth_Dexed's
-- keydown), or nil if it plays none
local Transpose = voices.VoiceField.transpose[2]
local function engine_note(tg, note)
  local s = synth.tg_state(tg)
  if s then
    if note < (s.note_low or 0) or note > (s.note_high or 127) then return nil end
    note = note + (s.note_shift or 0)
    if note < 0 or note > 127 then return nil end
  end
  note = note + voice[Transpose] - 24
  return note >= 0 and note or nil
end

local function key_down(tg, note, velocity)
  local played = engine_note(tg, note)
  if not played then return end
  if playing[tg] then synth.silence(tg) end       -- (its release: the new curve is the TG's)
  playing[tg] = { note = note, played = played, velocity = velocity, t0 = sched.now() }
  play_curves(tg, function(op)
    local target, own = envs(op, played, velocity)
    return (Model.curve(target, own, Rate, Limit, Lead))
  end)
  synth.note_on(tg, note, velocity)
end

local function key_up(tg)
  local p = playing[tg]
  p.up, p.held = sched.now(), false
  local blocks = floor((p.up - p.t0) * Rate / 1e6 / Model.Block)
  play_curves(tg, function(op)
    local target, own = envs(op, p.played, p.velocity)
    target:skip(blocks) own:skip(blocks)        -- (where they are now)
    target:keyup() own:keyup()
    return (Model.curve(target, own, Rate, Limit, Lead))
  end)
  synth.note_off(tg, p.note)
end

-- The TG for a new note (of those that play it: their note limits): the
-- one free longest, else the oldest note's; nil if none plays it (then no
-- note is taken from a TG)
local function choose(note)
  local best, best_t
  for _, tg in ipairs(group) do
    if engine_note(tg, note) then
      local p = playing[tg]
      if not p then return tg end
      local t = p.up and p.up - 1e12 or p.t0  -- (a free one before any held)
      if not best_t or t < best_t then best, best_t = tg, t end
    end
  end
  if best and not playing[best].up then key_up(best) end
  return best
end

-- Whether tg still has the opened voice it was given (no other was loaded since)
local function opened(tg)
  return open ~= nil and ffi.string(synth.voice_bytes(tg), VoiceSize) == ffi.string(open, VoiceSize)
end

-- Off: the TGs as they were. Their notes, held or releasing, are cut: the
-- curves gone, a note would jump to its opened EG's level. A TG whose voice
-- is no longer the opened one (another voice loaded into it meanwhile)
-- keeps that voice.
local function stop()
  for tg in pairs(playing) do synth.silence(tg) end
  for _, s in pairs(slots) do
    for _, slot in pairs(s) do curves.stop(slot) end
  end
  for tg, v in pairs(saved) do
    if opened(tg) then
      synth.voice_load(tg, v[1], v[2])
      if v[3] then synth.op_mask(tg, v[3]) end
      synth.keep(tg, (synth.kept(tg)), v[5])
    end
  end
  group, saved, ops, slots, playing, open = {}, {}, {}, {}, {}, nil
  sustain = false
end

local function start()
  stop()
  if not cfg.on then return end
  local ref = cfg.tg
  if synth.synth(ref) ~= "dexed" then
    cfg.on = false
    return warn("TG" .. ref .. " does not play the DX7")
  end
  local v, ext = synth.voice_bytes(ref), synth.voice_ext(ref)
  voice = {}
  for i = 0, VoiceSize - 1 do voice[i] = v[i] end
  open = synth.voice_bytes(ref)
  for op = 1, 6 do
    local r, l, off = Model.op(voice, op)
    local r2, l2 = Model.opened(r, l)
    local same = true
    for i = 1, 4 do same = same and r2[i] == r[i] and l2[i] == l[i] end
    if not same then
      ops[op] = { r, l }
      for i = 1, 4 do open[off + Rate1 + i - 1], open[off + Level1 + i - 1] = r2[i], l2[i] end
    end
  end
  local file = require("performance").capture().tg
  for tg = ref, min(ref + cfg.voices - 1, synth.tg_count()) do
    if synth.synth(tg) ~= "dexed" then break end       -- (another synth's: its voice is its own)
    group[#group + 1] = tg
    local mask = synth.tg_state(tg) and synth.tg_state(tg).op_mask
    local _, kept = synth.kept(tg)              -- (what its file had that is not understood)
    saved[tg] = { synth.voice_bytes(tg), (synth.voice_ext(tg)), mask, file[tg].ops, kept }
    synth.voice_load(tg, open, ext)
    if mask then synth.op_mask(tg, mask) end    -- (voice_load turns every operator on)
  end
  if synth.channel(ref) == channels.Disabled then warn("TG" .. ref .. " has no MIDI channel") end
end

local function ours(ch)
  if not cfg.on then return false end
  local c = synth.channel(cfg.tg)
  return c == ch or c == channels.Omni
end

-- A key up: the notes the script started on that key (others, such as
-- ones held from before it was on, go on to the engine as they would)
local function note_off(ch, note)
  if not ours(ch) then return end
  local mine = false
  for tg, p in pairs(playing) do
    if p.note == note and not p.up then
      mine = true
      if not p.held then
        if sustain then p.held = true else key_up(tg) end
      end
    end
  end
  return mine or nil
end

hooks.on("midi.note_on", function(ch, note, velocity)
  if not ours(ch) then return end
  if velocity == 0 then return note_off(ch, note) end
  local tg = choose(note)
  if tg then key_down(tg, note, velocity) end
  return true                           -- (none plays it: not to the engine either)
end)
hooks.on("midi.note_off", note_off)

-- The sustain pedal: the script's (the engine's would hold the notes as
-- well, past the release curves)
hooks.on("midi.cc", function(ch, cc, value)
  if cc ~= 64 or not ours(ch) then return end
  sustain = value >= 64
  if not sustain then
    for tg, p in pairs(playing) do
      if p.held then key_up(tg) end
    end
  end
  return true
end)

-- A program change loads another voice into the TG: off first (the voice
-- that was there given back), then the change goes on
hooks.on("midi.program", function(ch)
  if not ours(ch) then return end
  cfg.on = false
  stop()
end)

-- A panic that ended the channel's notes, or all (ch nil): the script's
-- notes up, with their release curves, and the pedal off
hooks.on("midi.panic", function(ch)
  if ch ~= nil and not ours(ch) then return end
  sustain = false
  for tg, p in pairs(playing) do
    if not p.up then key_up(tg) end
  end
end)

-- A save has the TGs' voices as they were
hooks.on("performance.save", function(perf)
  for tg, v in pairs(saved) do
    if synth.synth(tg) == "dexed" and opened(tg) then
      local t = perf.tg[tg]
      t.voice_data, t.ops, t.voice_kept = util.hex(v[1], VoiceSize), v[4], v[5]
    end
  end
end)

hooks.on("performance.applied", function()
  saved = {}                    -- (the performance's voices stay)
  cfg.on = false
  stop()
end)

local function item(name, key, min_, max_, format)
  return menu.value_item {
    name = name, min = min_, max = max_, format = format,
    get = function() return cfg[key] end,
    set = function(v) cfg[key] = v start() end,
  }
end

hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.submenu_item("DX7 EG", {
    item("TG", "tg", 1, synth.tg_count(), function(v) return "TG" .. v end),
    item("Voices", "voices", 1, 8),
    menu.value_item {
      name = "On", min = 0, max = 1,
      format = function(v) return v == 1 and "On" or "Off" end,
      get = function() return cfg.on and 1 or 0 end,
      set = function(v) cfg.on = v == 1 start() end,
    },
  }))
end)

return {
  unload = stop,
  model = Model,
  set = function(tg, voices, on)        -- (from the console: dx7eg.set(1, 4, true))
    cfg.tg, cfg.voices, cfg.on = tg, voices, on
    start()
  end,
}
