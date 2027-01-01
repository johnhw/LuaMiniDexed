-- modmatrix.lua: the modulation matrix: sources (controllers, LFOs, the
-- notes played) move sound parameters around their settings.
--
--   modmatrix.set(m)          the performance's matrix: m = { lfos = { lfo,
--                             ... }, egs = { eg, ... }, routes = { route,
--                             ... }, macros = { macro, ... } } or nil (none);
--                             the scripts' routes stay. Returns the warnings.
--   modmatrix.get()           the performance's matrix (a copy), or nil
--   modmatrix.part(kind, n)   one part of the performance's matrix (itself: not to be
--                             changed): kind "lfo", "eg" or "route"; false: none there
--   modmatrix.set_part(kind, n, x)   sets it (false: none), the others going on
--                             as they are: true, or nil and why. (A route taken
--                             out leaves its number free until the matrix is set)
--   modmatrix.macro(n)        macro n's value (1-modmatrix.Macros): 0-127, and its
--                             name ("": none)
--   modmatrix.set_macro(n, v), modmatrix.set_macro_name(n, name)   true, or nil and why
--   modmatrix.level_time(k), modmatrix.set_level_time(k, ms)   the performance's
--                             level_attack or level_release (below)
--   modmatrix.source_names()  the sources there are, a script's too, but for the CCs
--                             by number and the game controllers'
--   modmatrix.uses(name)      whether a route has it for its source, or its by
--   modmatrix.movable(t)      whether a route can move a target (targets.find's): true,
--                             or nil and why
--   modmatrix.route(r)        a route of a script's own; returns it, or nil
--                             and the error
--   modmatrix.remove(r)       takes a route out: true, or nil and why
--   modmatrix.lfo(n, lfo)     sets LFO n (1-modmatrix.LFOs), nil removes it. A
--                             script's is over the performance's until the
--                             script removes it or is unloaded, whatever
--                             performance loads meanwhile; then the
--                             performance's is back
--   modmatrix.lfo_rate(n), modmatrix.set_lfo_rate(n, hz)   the rate of the LFO n that plays (Hz)
--   modmatrix.depth(n), modmatrix.set_depth(n, v), modmatrix.depth_span(n)   the performance's route n's depth, and
--                             how far its target goes
--   modmatrix.eg(n, eg)       the same for envelope n (1-modmatrix.EGs)
--   modmatrix.source(name, fn)
--                             a source of a script's own: fn(now) gives its
--                             value (now: sched.now(), us); nil removes it
--   modmatrix.sources()       the scripts' sources: { { name, owner, max_us,
--                             off }, ... }
--   modmatrix.value(source [, channel [, now]])
--                             a source's value now (or at time now, us)
--   modmatrix.clear()         every route, LFO, envelope and source gone (a
--                             System Reset does this, then sets the
--                             performance's again)
--   modmatrix.rest([ch])      the controllers' sources at rest, as the engine's
--                             are by Reset All Controllers: the wheel, breath,
--                             foot, aftertouch and pitch bend 0, expression 1
--                             (midi.lua and performance.lua call it; ch nil:
--                             every channel)
--   modmatrix.keys_up([ch])   no key is held (on channel ch, or any): the envelopes let go, the
--                             keys' pressures gone. For who ends the notes with no panic (midi.lua)
--   modmatrix.targets()       the targets moved now: { { target, tg, value,
--                             setting }, ... } (in the targets' units)
--
-- A route: { source = "mod_wheel", target = "cutoff", depth = 0.4, tg = 1 }
--   source   what moves it, 0 to 1 unless said:
--              "mod_wheel" (CC 1), "breath_control" (CC 2), "foot_control" (CC 4),
--              "expression" (CC 11; 1 until one comes), "cc74" (any CC 0-119), "aftertouch",
--              "poly_aftertouch" (the most any key held is pressed:
--              each key's poly aftertouch, until its note off),
--              "pitch_bend" (-1 to 1), "velocity" (of the last note on),
--              "note" (the last note on: 0 for 0, 1 for 127),
--              "lfo1" ... (-1 to 1), "eg1" ... (an envelope: 0 to 1),
--              a game controller's: "pad1_left_x" (a stick, -1 to 1),
--              "pad1_rt" (a trigger, 0 to 1), "pad1_a" (a button, 0 or
--              1), "pad1_axis3" (0 to 1); 0 with no pad (gamepad.lua),
--              "macro1" ... (0 to 1), "tg1_level" ... (how loud a TG is, before
--              its volume: a loud note about 0.5, a chord 1),
--              a script's source by its name (modmatrix.source), or (from
--              a script) a function: fn(now) -> value
--   target   what it moves: any numeric target of targets.lua, named as
--            everywhere else: a TG setting ("cutoff", "portamento.time"),
--            a voice parameter ("op3.level", "voice.feedback"),
--            "pitch_bend", "op2.amount", "master_volume", an effect
--            parameter ("reverb.level"); "tg3.cutoff" names the TG; the matrix's
--            own: "mod.lfo2.rate" (Hz, 0.01 to 50; an LFO in beats leaves the beat while it is
--            moved), "mod.route3.depth" (the performance's third route's, in that
--            one's units: at 0 in the file, two sources may open it); a script's
--            setting, "script.NAME.KEY" (a number; the script need not be there yet)
--   depth    how far the source at 1 moves the target, in the target's
--            own units, as a performance file has them (cutoff 0-99:
--            depth 40 opens it by 40); negative: the other way; default 1
--   by       a second source (any of the above), which scales the depth: with it
--            at 0 the route does nothing, at 1 all it can (an LFO by the mod wheel)
--   tg       the TG, a list { 1, 2 }, or nil: every TG (per-TG
--            targets, unless the target's name says). TGs past the TG
--            count are left out (a performance for 16 TGs on a Pi 3)
--   channel  the channel (1-16) the controllers or notes (source and by) come
--            from; nil: any
--
-- An LFO: { shape = "sine", rate = 2 } (Hz), or { shape = "triangle",
-- beats = 4 } (one cycle every 4 beats, in time with tempo.lua); shape:
-- sine, triangle, saw, square, random (a new value each cycle) or smooth
-- (a new value each cycle, glided to on a curve: a drift); phase: 0 to 1,
-- where in the cycle it starts; key_sync = true: every note on starts it
-- again at its phase (as the DX7's LFO sync: random and smooth take a new
-- value), with channel (1-16) the notes of that channel only.
--
-- An envelope (an EG, as a DX7II's pan EG): { rates = { 60, 40, 30, 50 },
-- levels = { 99, 20, 50, 50 } }: four rates and four levels, 0-99, as a
-- voice's EGs have them. It rests at level 4; a note on starts it towards
-- level 1, then 2, then 3, where it stays while keys are held; when the
-- last key is let go it goes back to level 4. Each stage starts from where
-- the last left off (no jump). A rate is the time a whole sweep (0 to 99)
-- takes: 40 s at rate 0, halved every 9 (about 0.9 s at 50, 20 ms at 99),
-- a part of a sweep in proportion. trigger: "single" (the default: a note
-- starts it only when no key was held, so legato notes go on through it)
-- or "multi" (every note on starts it again); channel: the notes of that
-- channel only (else any). Its value is the level / 99. It is one value
-- for every TG it moves: all of a TG's notes together, not one a note.
--
-- A macro: { name = "Brightness", value = 40 } (0-127): one control for all that
-- is routed from it. A performance with no route from one has M.Standard's. "macro1" is a target too (targets.lua), so a CC, MIDI learn, a menu,
-- or another route moves it.
--
-- A TG's level follows its peaks: up within level_attack ms, down within
-- level_release (the matrix's own fields, 0-5000; nil: M.LevelAttack, M.LevelRelease).
-- One TG ducks another: { source = "tg1_level", target = "tg2.volume", depth = -100 }.
--
-- A script's source is called at every update (every M.Interval ms): it
-- should take microseconds, not milliseconds (the console's mod command
-- shows each one's longest call). One that fails, gives something other
-- than a number, or is too slow time after time (fault.slow), is turned
-- off (0 from then on) and the error logged; the other sources go on. A
-- route may name a source no script has made yet (a performance's route
-- to a script's source): it is 0 until one does.
--
-- Each target's value is its setting (as the menus and the performance
-- have it) plus what every route to it adds, kept to its range. The
-- values are worked out every modmatrix.Interval ms. A target with an
-- audio-rate form (curves.lua: the numeric TG settings the engine takes,
-- pitch_bend, the amounts, the effects' parameters) glides there in the
-- audio loop, on a curve, so it does not step; at most curves.Slots (256)
-- of those at a time, shared with scripts' curves. Any other (a DX7 voice's
-- parameter, note_shift, a macro) is moved at each update, in its own steps (the target's move:
-- targets.lua). A setting stays what it is: the menus show it and a performance
-- saves it, not the modulated value; and the matrix is saved as set. When no route moves a target any more,
-- its setting applies again.
--
-- A performance keeps its matrix as mod = { lfos = { ... }, egs = { ... },
-- routes = { ... }, macros = { ... } }, the macros as they are when it is saved. What a script made (routes, LFOs, envelopes, sources) goes
-- when the script is unloaded.

local hooks = require "hooks"
local curves = require "curves"
local native = require "native"
local ffi = require "ffi"
local fault = require "fault"
local rng = require "rng"
local sched = require "sched"
local tempo = require "tempo"

local M = {}

M.Interval = 5                  -- ms between two updates
M.LFOs = 8
M.EGs = 8
M.LFORates = { 0.01, 50 }       -- Hz: what moves an LFO's rate keeps to
M.Routes = 64                   -- a performance's that part and set_part reach (a file may have more)
M.Macros = 8
M.MacroNameSize = 16
M.LevelAttack = 5               -- ms: a TG's level (tgN_level) follows a rise,
M.LevelRelease = 150            -- and a fall;
M.LevelGain = 4                 -- 1 is at a quarter of full scale: a chord (a loud note: about 0.5)
M.Owner = "modmatrix"           -- the curves' and hooks' owner

local floor, sin, pi, abs, huge, exp = math.floor, math.sin, math.pi, math.abs, math.huge, math.exp
local md_tg_peak = native.md_tg_peak

local util = require "util"
local targets_mod = require "targets"
local log, copy = util.logger("modmatrix"), util.copy

-- The sources named for their CC (as MIDI 1.0 numbers them): any other CC
-- is "ccN"
M.NamedCCs = { mod_wheel = 1, breath_control = 2, foot_control = 4, expression = 11 }
M.Shapes = { "sine", "triangle", "saw", "square", "random", "smooth" }  -- an LFO's
local Shapes = {}
for _, name in ipairs(M.Shapes) do Shapes[name] = true end

local perf = nil                -- the performance's matrix, as set (a copy; a route taken out: false)
local macros = {}               -- [n] = { value (0-127), name, moved (its value as a route has it now) }
local lfos = {}                 -- [n] = { shape, rate or beats, phase, cycle, value }: the one
        -- playing (of those made: make_slots)
local egs = {}                  -- [n] = { rates, levels, trigger, channel, stage, from, t0,
        -- keys = { [ch * 128 + note] = true }, held }: the same
local routes = {}               -- every route: { spec, source fn, by (fn or nil), keys, depth, owner,
        -- slot (its number in the performance's) }
local targets = {}              -- key -> { t (targets.find's), tg, name, lo, hi, sum; at audio
        -- rate: id, arg, scale, slot, last, times, values }
local cc = {}                   -- [cc] = value 0..1, any channel; cc_ch[ch][cc]
local cc_ch = {}
local last = { aftertouch = 0, poly_aftertouch = 0, pitch_bend = 0, velocity = 0, note = 0 }
local last_ch = {}              -- [ch] = { aftertouch, poly_aftertouch, pitch_bend, velocity, note }
local pressed = {}              -- [ch][note] = the key's poly aftertouch 0..1, until its note off
local next_due = 0
local sources = {}              -- [name] = a script's source: { name, fn, owner, max_us, off }

for n = 1, M.Macros do macros[n] = { value = 0, name = "" } end

for ch = 1, 16 do
  cc_ch[ch] = {}
  last_ch[ch] = { aftertouch = 0, poly_aftertouch = 0, pitch_bend = 0, velocity = 0, note = 0 }
  pressed[ch] = {}
end

-- The controllers at rest (CSynthEngine::ResetControllers' list). A source of
-- any channel rests too if what it has is ch's: the last to come in, as far
-- as is known
local RestCC = { [1] = 0, [2] = 0, [4] = 0, [11] = 1 }
local RestLast = { aftertouch = 0, pitch_bend = 0 }
local function rest(any, own, values)
  for k, v in pairs(values) do
    if any[k] == own[k] then any[k] = v end
    own[k] = v
  end
end
function M.rest(ch)
  for c = ch or 1, ch or 16 do
    rest(cc, cc_ch[c], RestCC)
    rest(last, last_ch[c], RestLast)
  end
end

M.rest()
for k, v in pairs(RestCC) do cc[k] = v end

---------------------------------------------------------------------------
-- Sources

local function now_us()
  return sched.now()
end

-- (their own: a script's math.randomseed has its numbers to itself)
local draw
local function random()
  draw = draw or rng.new(rng.fresh())
  return draw()
end

-- Where an LFO is, in cycles: by its time (l.at: the rate that t0 goes with), or by the beat
local function lfo_at(l, now)
  if l.at then return (now - (l.t0 or 0)) / 1e6 * l.at end
  return (tempo.beat() - (l.beat0 or 0)) / l.beats
end
local function lfo_value(l, now)
  local x = lfo_at(l, now)
  local rate = l.moved or l.rate
  if rate ~= l.at then          -- (another rate goes on from where it is. In beats and no longer moved: with the beat again)
    if rate then l.t0 = now - x / rate * 1e6 end
    l.at = rate
  end
  x = x + (l.phase or 0)
  local cycle = floor(x)
  x = x - cycle
  if l.shape == "sine" then return sin(2 * pi * x)
  elseif l.shape == "triangle" then
    if x < 0.25 then return 4 * x elseif x < 0.75 then return 2 - 4 * x end
    return 4 * x - 4
  elseif l.shape == "saw" then return 2 * x - 1
  elseif l.shape == "square" then return x < 0.5 and 1 or -1
  end
  if l.shape == "smooth" then
    -- random points, one a cycle; a Catmull-Rom curve through them
    local p = l.points
    if l.cycle == cycle - 1 then                -- the next cycle: one more point
      p[1], p[2], p[3], p[4] = p[2], p[3], p[4], random() * 2 - 1
    elseif l.cycle ~= cycle then                -- the start, or a jump
      p = {}
      for i = 1, 4 do p[i] = random() * 2 - 1 end
      l.points = p
    end
    l.cycle = cycle
    local a, b, c, d = p[1], p[2], p[3], p[4]
    local v = b + 0.5 * x * (c - a + x * (2 * a - 5 * b + 4 * c - d
                  + x * (3 * (b - c) + d - a)))
    if v > 1 then return 1 elseif v < -1 then return -1 end
    return v
  end
  if l.cycle ~= cycle then                      -- random: a value per cycle
    l.cycle, l.value = cycle, random() * 2 - 1
  end
  return l.value
end

-- An envelope's time for a whole sweep at rate r (s)
local function eg_sweep(r) return 40 * 2 ^ (-r / 9) end

-- An envelope's level at now (us): stage 0 at rest (level 4), 1-3 towards
-- levels 1-3 (3 held), 4 back to level 4; each from e.from at e.t0
local function eg_level(e, now)
  while e.stage ~= 0 do
    local s = e.stage
    local target = e.levels[s] / 99
    local span = target - e.from
    local dur = abs(span) * eg_sweep(e.rates[s]) * 1e6
    local elapsed = now - e.t0
    if elapsed < 0 then elapsed = 0 end
    if elapsed < dur then return e.from + span * elapsed / dur end
    if s == 3 then return target end            -- held until the keys are let go
    e.from, e.t0 = target, e.t0 + dur
    e.stage = s == 4 and 0 or s + 1
  end
  return e.levels[4] / 99
end

-- Its value at now: a stage the notes asked for (e.go: 1 started, 4
-- released) starts now, from where it was, on the updates' clock
local function eg_value(e, now)
  local go = e.go
  if go then
    e.go = nil
    e.from = eg_level(e, now)
    e.t0, e.stage = now, go
  end
  return eg_level(e, now)
end

-- How loud TG tg is now: its peaks followed (once at each time it is asked for)
local followed = {}             -- [tg] = { v, t }
local function tg_level(tg, now)
  local f = followed[tg]
  if not f then
    f = { v = 0, t = now - 1e6 }
    followed[tg] = f
  end
  local ms = (now - f.t) / 1000
  if ms ~= 0 then
    local peak = md_tg_peak(tg) * M.LevelGain
    if peak > 1 then peak = 1 end
    local over = M.level_time(peak > f.v and "level_attack" or "level_release")
    -- (a time since the last that is negative, or a time of 0: there at once)
    f.v = ms > 0 and over > 0 and peak + (f.v - peak) * exp(-ms / over) or peak
    f.t = now
  end
  return f.v
end

-- A script's source's value: 0 once it has failed
local function call_source(src, now)
  if src.off then return 0 end
  local t0 = native.md_clock_us()
  local ok, v = hooks.call(src, src.where, src.fn, now)
  local us = tonumber(native.md_clock_us() - t0)
  if us > src.max_us then src.max_us = us end
  if ok and type(v) == "number" and v == v and v ~= huge and v ~= -huge then return v end
  src.off = true
  if ok then                            -- (a failure: call has said so)
    local why = "gave " .. tostring(v) .. ", not a number"
    fault.report(src.where, why)
    if src.owner then hooks.failed(src.owner, why) end
  end
  log("source %s turned off: 0 from now on", src.name)
  return 0
end

-- The built-in sources with a number in their name, a row each: { the name, what may stand there, fn(n, ch, more)
-- -> its function (now -> value), or nil and why; how many are listed (M.source_names) }
local function cc_source(n, ch)
  if n > 119 then return nil end
  local t = ch and cc_ch[ch] or cc
  return function() return t[n] or 0 end
end
local Numbered = {
  { "cc(%d+)", "a CC 0-119", cc_source },
  { "pad(%d+)_([%w_]+)", "a pad's", function(n, _, control) return require("gamepad").source(n, control) end },
  { "lfo(%d+)", "an LFO 1-" .. M.LFOs, function(n)
    return n >= 1 and n <= M.LFOs and function(now) return lfos[n] and lfo_value(lfos[n], now) or 0 end
  end, M.LFOs },
  { "eg(%d+)", "an envelope 1-" .. M.EGs, function(n)
    return n >= 1 and n <= M.EGs and function(now) return egs[n] and eg_value(egs[n], now) or 0 end
  end, M.EGs },
  { "macro(%d+)", "a macro 1-" .. M.Macros, function(n)
    local macro = macros[n]
    return macro and function() return (macro.moved or macro.value) / 127 end
  end, M.Macros },
  { "tg(%d+)_level", "a TG", function(n)        -- (one past the TG count: silent)
    if n > native.md_tg_max() then return function() return 0 end end
    return n >= 1 and function(now) return tg_level(n, now) end
  end, native.md_tg_count() },
}
-- The row of a name, its number and what comes after; nil: it is none of these
local function numbered(name)
  for _, row in ipairs(Numbered) do
    local n, more = name:match("^" .. row[1] .. "$")
    if n then return row, tonumber(n), more end
  end
end

-- A source's function (now -> value), or nil and the error
local function source_fn(name, ch, owner)
  if type(name) == "function" then
    local src = { name = "(function)", where = "modmatrix source (function)", fn = name,
          owner = owner, max_us = 0, slow_stops = true }
    return function(now) return call_source(src, now) end
  end
  if type(name) ~= "string" then return nil, "no source" end
  if M.NamedCCs[name] then return cc_source(M.NamedCCs[name], ch) end   -- (M.: modules may set it)
  if last[name] then
    local t = ch and last_ch[ch] or last
    return function() return t[name] end
  end
  local row, n, more = numbered(name)
  if row then
    local fn, why = row[3](n, ch, more)
    if not fn then return nil, why or ("not %s: %s"):format(row[2], name) end
    return fn
  end
  if not name:match("^[%a_][%w_]*$") then return nil, "not a source name: " .. name end
  -- a script's source, looked up each time: it may come later, or go
  return function(now)
    local src = sources[name]
    return src and call_source(src, now) or 0
  end
end

function M.value(name, ch, now)
  local fn = source_fn(name, ch)
  return fn and fn(now or now_us()) or nil
end

function M.source(name, fn)
  if type(name) ~= "string" or not name:match("^[%a_][%w_]*$") then
    return nil, "a name: letters, digits and _"
  end
  if M.NamedCCs[name] or last[name] or numbered(name) then return nil, "a built-in source: " .. name end
  if fn == nil then sources[name] = nil return true end
  if type(fn) ~= "function" then return nil, "not a function" end
  sources[name] = { name = name, where = "modmatrix source " .. name, fn = fn,
        owner = hooks.owner_now() or "script", max_us = 0, slow_stops = true }
  return true
end

local Played = { "aftertouch", "poly_aftertouch", "pitch_bend", "velocity", "note" }
function M.source_names()
  local list = {}
  for name in pairs(M.NamedCCs) do list[#list + 1] = name end
  table.sort(list, function(a, b) return M.NamedCCs[a] < M.NamedCCs[b] end)
  for _, name in ipairs(Played) do list[#list + 1] = name end
  for _, row in ipairs(Numbered) do
    for n = 1, row[4] or 0 do list[#list + 1] = (row[1]:gsub("%(%%d%+%)", n)) end
  end
  for _, src in ipairs(M.sources()) do list[#list + 1] = src.name end
  return list
end

function M.sources()
  local list = {}
  for name, src in pairs(sources) do
    list[#list + 1] = { name = name, owner = src.owner, max_us = src.max_us, off = src.off }
  end
  table.sort(list, function(a, b) return a.name < b.name end)
  return list
end

-- The controllers, as they come in (not used up: the TGs get them too), with no routes too: a knob
-- moved then is where it is when a matrix comes that has it for a source
local function on_cc(ch, n, v)
  cc[n], cc_ch[ch][n] = v / 127, v / 127
end
local function on_aftertouch(ch, v)
  last.aftertouch, last_ch[ch].aftertouch = v / 127, v / 127
end
local function on_pitch_bend(ch, v)
  local x = v / 8192
  if x > 1 then x = 1 end
  last.pitch_bend, last_ch[ch].pitch_bend = x, x
end
-- poly_aftertouch: the most of the keys' pressures, on a channel and on
-- any, worked out again when one changes
local function pressure(ch)
  local most = 0
  for _, p in pairs(pressed[ch]) do
    if p > most then most = p end
  end
  last_ch[ch].poly_aftertouch = most
  for c = 1, 16 do
    local p = last_ch[c].poly_aftertouch
    if p > most then most = p end
  end
  last.poly_aftertouch = most
end
local function release(ch, note)
  local p = pressed[ch][note]
  pressed[ch][note] = nil
  if p and p > 0 then pressure(ch) end
end
local function on_poly_aftertouch(ch, note, v)
  pressed[ch][note] = v / 127
  pressure(ch)
end
-- The envelopes: a note on starts each of its channel's (single: only
-- from no key held); the last key let go releases it
local function eg_note_on(ch, note)
  for _, e in pairs(egs) do
    if not e.channel or e.channel == ch then
      local k = ch * 128 + note
      if e.held == 0 or e.trigger == "multi" then e.go = 1 end
      if not e.keys[k] then
        e.keys[k] = true
        e.held = e.held + 1
      end
    end
  end
end
local function eg_note_off(ch, note)
  for _, e in pairs(egs) do
    local k = ch * 128 + note
    if e.keys[k] then
      e.keys[k] = nil
      e.held = e.held - 1
      if e.held == 0 then e.go = 4 end
    end
  end
end
local function eg_let_go(ch)
  for _, e in pairs(egs) do
    local was = e.held
    for k in pairs(e.keys) do
      if not ch or floor(k / 128) == ch then
        e.keys[k] = nil
        e.held = e.held - 1
      end
    end
    if was > 0 and e.held == 0 then e.go = 4 end
  end
end

-- The LFOs with key_sync: a note on (of their channel) starts each again
local function lfo_note_on(ch)
  for _, l in pairs(lfos) do
    if l.key_sync and (not l.channel or l.channel == ch) then
      if l.beats then l.beat0 = tempo.beat() end
      l.t0 = now_us()
      l.cycle = nil             -- (random, smooth: a new value, in its first cycle again)
    end
  end
end

local function on_note(ch, note, vel)
  lfo_note_on(ch)
  last.note, last_ch[ch].note = note / 127, note / 127
  last.velocity, last_ch[ch].velocity = vel / 127, vel / 127
  release(ch, note)             -- (struck again: no pressure yet)
  eg_note_on(ch, note)
end
local function on_note_off(ch, note)
  release(ch, note)
  eg_note_off(ch, note)
end
-- All Notes Off, All Sound Off, System Reset: no key is held
local function on_panic(ch)             -- (M.keys_up)
  for c = ch or 1, ch or 16 do
    pressed[c] = {}
    pressure(c)
  end
  eg_let_go(ch)
end
M.keys_up = on_panic
local function hook_point(point, fn)
  hooks.on(point, fn, { name = M.Owner, owner = M.Owner, order = -100 })
end
hook_point("midi.cc", on_cc)
hook_point("midi.aftertouch", on_aftertouch)
hook_point("midi.pitch_bend", on_pitch_bend)
-- The notes, while there are routes
local Hooks = {
  { "midi.note_on", on_note },
  { "midi.note_off", on_note_off }, { "midi.poly_aftertouch", on_poly_aftertouch },
  { "midi.panic", on_panic },
}
local hooked = false

local function hook(on)
  if on == hooked then return end
  hooked = on
  -- the keys held are known only while hooked: none, to begin with (one
  -- held already counts once its pressure comes)
  if on then on_panic() end
  for _, h in ipairs(Hooks) do
    if on then
      hook_point(h[1], h[2])
    else
      hooks.off(h[1], M.Owner, M.Owner)
    end
  end
end

---------------------------------------------------------------------------
-- Targets
--
-- A target with an audio-rate form (targets.curve) takes a curve slot
-- and glides; any other numeric one is moved at every update (rounded, for
-- whole numbers), from its setting as it is then: one changed meanwhile (a menu, a CC, a
-- performance loaded) counts at once, and what ended the move (a set, another voice) is seen by the
-- value applied.

function M.movable(t)
  if t.later then return true end       -- (what it names is not there yet)
  if not t.curve and not (t.min and t.move) then return nil, "not a number a route can move" end
  if t.fixed or t.name == "polyphony" then
    return nil, "a route cannot move it (each change would end notes, or lose the wave's parameters)"
  end
  return true
end

-- A route's targets: { { key, t (targets.find's), tg (1- or nil) }, ... },
-- or nil and the error
local function route_keys(r)
  local t, err = targets_mod.find(r.target)
  if not t then return nil, err end
  local movable, why = M.movable(t)
  for _, own in pairs(t.variants or {}) do movable = movable or M.movable(own) end
  if not movable then return nil, r.target .. ": " .. why end
  if not t.per_tg then return { { t.path, t } } end
  local tgs = t.tg
  if tgs ~= nil and r.tg ~= nil then return nil, r.target .. ": the TG given twice" end
  if tgs == nil then tgs = r.tg end
  if tgs == nil or tgs == "all" then
    tgs = {}
    for n = 1, native.md_tg_count() do tgs[n] = n end
  elseif type(tgs) == "number" then
    tgs = { tgs }
  elseif type(tgs) ~= "table" then
    return nil, "tg: a number, a list or nil"
  end
  -- a TG past the TG count is left out: a performance made for more TGs
  -- plays on a Pi with fewer, as its own TGs past the count are
  local list = {}
  for _, n in ipairs(tgs) do
    if type(n) ~= "number" or n < 1 or n ~= math.floor(n) then
      return nil, "no TG " .. tostring(n)
    end
    local own = targets_mod.at(t, n)     -- (a TG whose synth has none is left out too, while it plays that)
    if n <= native.md_tg_count() and own and M.movable(own) then list[#list + 1] = { t.name .. "@" .. n, own, n } end
  end
  return list
end

-- Starts a glide from the target's last value to v (the curve's units)
-- over an interval
local function glide(x, v)
  x.times[0], x.times[1] = 0, M.Interval
  x.values[0], x.values[1] = x.last or v, v
  native.md_curve_start(x.slot, x.id, x.ctg, x.arg, curves.Interp.linear, 0, 2, x.times, x.values)
  x.last = v
end

-- The targets the routes name now: new ones get a curve (if they move at
-- audio rate), ones no route names any more give theirs back
local unmoved = 0               -- targets without a curve, as last logged
local report = nil              -- { first, missed }: logged by the next M.run
local function rebuild()
  local want = {}
  for _, r in ipairs(routes) do
    for _, k in ipairs(r.keys) do want[k[1]] = k end
  end
  for k, x in pairs(targets) do
    if not want[k] then
      if x.slot then curves.stop(x.slot) else x.t.move(x.tg, nil) end   -- the setting applies again
      targets[k] = nil
    end
  end
  local missed, first = 0, nil
  for k, w in pairs(want) do
    if not targets[k] then
      local t, tg = w[2], w[3]
      local x = { t = t, tg = tg, name = t.name, sum = 0, lo = t.min, hi = t.max }
      if t.curve then
        x.id, x.ctg, x.arg, x.scale = targets_mod.curve(t, tg)
        x.slot = curves.claim(M.Owner)
        x.times, x.values = ffi.new("float[2]"), ffi.new("float[2]")
        -- how far the value applied may be from the one asked for: an
        -- operator's gain and amount are whole
        x.near = t.kind == "engine" and t.whole and x.scale == 1 and 0.51
          or (x.hi - x.lo) / x.scale * 1e-4
      end
      if t.curve and not x.slot then
        missed = missed + 1
        first = first or (t.name .. (tg and (" TG" .. tg) or ""))
      else
        targets[k] = x
      end
    end
  end
  -- one line, not one a target, and in the next tick: a script adding
  -- routes one by one rebuilds each time. Again when the number changes.
  if missed ~= unmoved then report = missed > 0 and { first, missed } or nil end
  unmoved = missed
  hook(#routes > 0)
  next_due = 0
end

-- A TG plays another synth (cores.lua): its routes to what the one before had end, and to what this one
-- has begin
require("cores").on_change(function(tg)
  for k, x in pairs(targets) do
    if x.tg == tg and x.t.core then
      if x.slot then curves.stop(x.slot) end
      targets[k] = nil
    end
  end
  for _, r in ipairs(routes) do r.keys = route_keys(r.spec) or {} end
  rebuild()
end)

---------------------------------------------------------------------------
-- Routes and LFOs

-- What the performance (owner false) and the scripts set of LFOs or
-- envelopes: list[n] = { { x, owner }, ... }, the last one playing (now[n]:
-- lfos or egs), the performance's first
-- take_over(x, was): x plays from now on, where was did (nil: none did)
local function make_slots(now, take_over)
  local list = {}
  local slots = {}
  local function show(n)
    local l, was = list[n], now[n]
    local x = l and l[#l] and l[#l][1]
    if x and x ~= was then take_over(x, was) end
    now[n] = x
  end
  local function drop(n, owner)
    for i = #(list[n] or {}), 1, -1 do
      if list[n][i][2] == owner then table.remove(list[n], i) end
    end
  end
  function slots.set(n, x, owner)
    drop(n, owner)
    local l = list[n] or {}
    list[n] = l
    if x then table.insert(l, owner == false and 1 or #l + 1, { x, owner }) end
    show(n)
  end
  function slots.owner(n)               -- (of the one that plays; nil: none does)
    local l = list[n]
    if l and l[#l] then return l[#l][2] end
  end
  function slots.release(owner)
    for n in pairs(list) do drop(n, owner) show(n) end
  end
  function slots.clear(n)               -- (n nil: all)
    for k in pairs(list) do
      if n == nil or k == n then list[k] = nil show(k) end
    end
  end
  return slots
end
-- (One edited, or changed for another, while keys are held goes on from where it is: a new one would rest
-- until the next note)
local lfo_slots = make_slots(lfos, function(l, was)
  if was and was.key_sync and l.key_sync then l.t0, l.beat0 = was.t0, was.beat0 end
  l.at = l.rate
  if was and was.shape == l.shape then l.cycle, l.value, l.points = was.cycle, was.value, was.points end
end)
local eg_slots = make_slots(egs, function(e, was)
  e.stage, e.go, e.keys, e.held = 0, nil, {}, 0
  if not was or was.channel ~= e.channel then return end
  local now = now_us()
  e.from, e.t0 = eg_level(was, now), now
  e.stage, e.go, e.keys, e.held = was.stage, was.go, copy(was.keys), was.held
end)

-- modmatrix.lfo and modmatrix.eg: x checked, as owner's. nil from the
-- console or a module: whoever's it is
local function set_slot(slots, n, x, owner)
  owner = owner == nil and hooks.owner_now() or owner
  if x == nil and owner == nil then slots.clear(n) else slots.set(n, x, owner == nil and "script" or owner) end
  return true
end

local function is_index(n, max) return type(n) == "number" and n >= 1 and n <= max and n == floor(n) end
local function is_channel(ch) return ch == nil or is_index(ch, 16) end

-- A number, not NaN nor infinite
local function finite(v) return type(v) == "number" and v == v and v ~= 1/0 and v ~= -1/0 end

local function check_lfo(l)
  if type(l) ~= "table" then return nil, "not a table" end
  if not Shapes[l.shape or "sine"] then return nil, "unknown shape: " .. tostring(l.shape) end
  if l.beats then
    if not finite(l.beats) or l.beats <= 0 then return nil, "beats: above 0" end
  elseif not finite(l.rate) or l.rate <= 0 or l.rate > 50 then   -- (NaN passed)
    return nil, "rate: Hz, above 0 to 50 (or beats)"
  end
  if l.phase ~= nil and not finite(l.phase) then return nil, "phase: 0 to 1" end
  if l.key_sync ~= nil and type(l.key_sync) ~= "boolean" then return nil, "key_sync: true or false" end
  if not is_channel(l.channel) then return nil, "channel: 1-16" end
  return { shape = l.shape or "sine", rate = l.rate, beats = l.beats, phase = l.phase,
           key_sync = l.key_sync or nil, channel = l.channel }
end

local function set_lfo(n, l, owner)
  if not is_index(n, M.LFOs) then return nil, ("LFO 1-%d"):format(M.LFOs) end
  local x, err
  if l ~= nil then
    x, err = check_lfo(l)
    if not x then return nil, err end
  end
  return set_slot(lfo_slots, n, x, owner)
end
function M.lfo(n, l) return set_lfo(n, l) end

-- Its rate in Hz, and as a route has it now (nil: no such LFO). Set: nil and why, if it is in beats
function M.lfo_rate(n)
  local l = lfos[n]
  if not l then return nil end
  local rate = l.rate or tempo.bpm() / 60 / l.beats
  return rate, l.moved or rate
end
function M.set_lfo_rate(n, hz)
  local l = lfos[n]
  if not l then return nil, ("no LFO %d is set"):format(n) end
  if l.beats then return nil, ("LFO %d goes by the beat"):format(n) end
  if not finite(hz) then return nil, "rate: Hz" end
  l.rate, l.moved = util.clamp(hz, M.LFORates[1], M.LFORates[2]), nil
  local own = perf and type(perf.lfos) == "table" and perf.lfos[n]
  if own and lfo_slots.owner(n) == false then own.rate = l.rate end
  return true
end
-- (its target's move: targets.lua)
function M.move_lfo_rate(n, hz) if lfos[n] then lfos[n].moved = hz end end

local function check_eg(e)
  if type(e) ~= "table" then return nil, "not a table" end
  for _, k in ipairs { "rates", "levels" } do
    local t = e[k]
    if type(t) ~= "table" then return nil, k .. ": four numbers 0-99" end
    for i = 1, 4 do
      local v = t[i]
      if not finite(v) or v < 0 or v > 99 then return nil, ("%s[%d]: 0-99"):format(k, i) end
    end
  end
  if e.trigger ~= nil and e.trigger ~= "single" and e.trigger ~= "multi" then
    return nil, "trigger: \"single\" or \"multi\""
  end
  if not is_channel(e.channel) then return nil, "channel: 1-16 or nil" end
  local r, l = e.rates, e.levels
  return { rates = { r[1], r[2], r[3], r[4] }, levels = { l[1], l[2], l[3], l[4] },
       trigger = e.trigger or "single", channel = e.channel, stage = 0, from = 0, t0 = 0,
       keys = {}, held = 0 }
end

local function set_eg(n, e, owner)
  if not is_index(n, M.EGs) then return nil, ("envelope 1-%d"):format(M.EGs) end
  local x, err
  if e ~= nil then
    x, err = check_eg(e)
    if not x then return nil, err end
  end
  return set_slot(eg_slots, n, x, owner)
end
function M.eg(n, e) return set_eg(n, e) end

local function make_route(spec, owner)
  if type(spec) ~= "table" then return nil, "not a table" end
  if not is_channel(spec.channel) then return nil, "channel: 1-16 or nil" end
  local fn, err = source_fn(spec.source, spec.channel, owner)
  if not fn then return nil, err end
  local by
  if spec.by ~= nil then
    by, err = source_fn(spec.by, spec.channel, owner)
    if not by then return nil, "by: " .. err end
  end
  if spec.depth ~= nil and not finite(spec.depth) then return nil, "depth: a number" end
  local keys
  keys, err = route_keys(spec)
  if not keys then return nil, err end
  return { spec = spec, fn = fn, by = by, keys = keys, owner = owner, depth = spec.depth or 1 }
end

function M.route(spec)
  local r, err = make_route(spec, hooks.owner_now() or "script")
  if not r then return nil, err end
  routes[#routes + 1] = r
  rebuild()
  return spec
end

-- The depth of the performance's route n, and as another route has it now (nil: no such route); what its
-- target's range is (nil: not known). Set: true, or nil and why
local function in_slot(n)
  for i = 1, #routes do
    if routes[i].slot == n then return routes[i] end
  end
end
function M.depth(n)
  local r = in_slot(n)
  if r then return r.depth, r.moved or r.depth end
end
function M.depth_span(n)
  local r = in_slot(n)
  local key = r and r.keys[1]
  local t = key and key[2]
  return t and t.min and t.max and t.max - t.min
end
function M.set_depth(n, v)
  local r = in_slot(n)
  if not r then return nil, ("no route %d"):format(n) end
  if not finite(v) then return nil, "depth: a number" end
  r.depth, r.moved, r.spec.depth = v, nil, v
  local own = perf and type(perf.routes) == "table" and perf.routes[n]
  if own then own.depth = v end
  return true
end
-- (its target's move: targets.lua)
function M.move_depth(n, v)
  local r = in_slot(n)
  if r then r.moved = v end
end

function M.remove(spec)
  local n = #routes
  for i = n, 1, -1 do
    if routes[i].spec == spec then table.remove(routes, i) end
  end
  if #routes == n then return nil, "not a route here" end
  rebuild()
  return true
end

function M.release(owner)
  for i = #routes, 1, -1 do
    if routes[i].owner == owner then table.remove(routes, i) end
  end
  for name, src in pairs(sources) do
    if src.owner == owner then sources[name] = nil end
  end
  lfo_slots.release(owner)
  eg_slots.release(owner)
  rebuild()
end

---------------------------------------------------------------------------
-- Macros

local standard = nil            -- nil: the performance has its own macros; false: M.Standard's, and none was moved yet; true: routed
local add_standard, no_standard         -- (below)

local function is_macro(n)
  if is_index(n, M.Macros) then return true end
  return nil, ("macro 1-%d"):format(M.Macros)
end

function M.macro(n)
  local macro = macros[n]
  if not macro then return nil, select(2, is_macro(n)) end
  local own = macro.name
  if own == "" and standard ~= nil and M.Standard[n] then own = M.Standard[n][1] end
  return macro.value, own
end

-- What a performance that says nothing of its macros has: the same in every one, and at 0 the sound as it is. The
-- routes come with the first macro that is moved, so a performance whose macros nobody touches costs nothing
M.Standard = {
  { "Brighter", { target = "brighter", depth = 99 } },
  { "Longer", { target = "longer", depth = 99 } },
  { "Reverb", { target = "reverb_send", depth = 60 }, { target = "reverb.level", depth = 1 } },
  { "Echo", { target = "delay_send", depth = 40 }, { target = "delay.level", depth = 0.7 } },
  { "Darker", { target = "cutoff", depth = -70 } },
}

function M.set_macro(n, v)
  local ok, why = is_macro(n)
  if not ok then return nil, why end
  if not finite(v) then return nil, "a macro: 0-127" end
  if standard == false and v ~= 0 and M.Standard[n] then add_standard() end
  macros[n].value, macros[n].moved = util.clamp(v, 0, 127), nil
  return true
end
-- (its target's move: targets.lua)
function M.move_macro(n, v) macros[n].moved = v end

function M.set_macro_name(n, name)
  local ok, why = is_macro(n)
  if not ok then return nil, why end
  if type(name) ~= "string" then return nil, "a macro's name: a text" end
  macros[n].name = name:gsub("[%c\128-\255]", ""):gsub("^%s+", ""):sub(1, M.MacroNameSize):gsub("%s+$", "")
  return true
end

-- Whether a route is from a macro; and whether a performance has one that is: then its macros are its own
local function from_macro(r)
  return type(r) == "table" and (tostring(r.source):find("^macro%d") or tostring(r.by):find("^macro%d")) ~= nil
end
local function has_macros(m)
  for _, r in pairs(type(m.routes) == "table" and m.routes or {}) do if from_macro(r) then return true end end
  return false
end

function add_standard()
  standard = true
  for n, x in ipairs(M.Standard) do
    for i = 2, #x do
      local spec = copy(x[i])
      spec.source = "macro" .. n
      local r = make_route(spec, false)
      if r then                                 -- (none: a kernel without it)
        r.standard = true
        routes[#routes + 1] = r
      end
    end
  end
  rebuild()
end

-- The performance has a route of its own from a macro: the standard ones go
function no_standard()
  standard = nil
  for i = #routes, 1, -1 do
    if routes[i].standard then table.remove(routes, i) end
  end
end

local function set_macros(list, warnings)
  for _, macro in ipairs(macros) do macro.value, macro.name, macro.moved = 0, "", nil end
  if list == nil then return end
  if type(list) ~= "table" then warnings[#warnings + 1] = "macros: not a table" return end
  for n, x in pairs(list) do
    local ok, why = is_macro(n)
    if ok and type(x) ~= "table" then ok, why = nil, "not a table" end
    if ok and x.value ~= nil then ok, why = M.set_macro(n, x.value) end
    if ok and x.name ~= nil then ok, why = M.set_macro_name(n, x.name) end
    if not ok then warnings[#warnings + 1] = ("macros[%s]: %s"):format(tostring(n), why) end
  end
end

---------------------------------------------------------------------------
-- The performance's

local LevelTimes = { level_attack = "LevelAttack", level_release = "LevelRelease" }     -- (ms)
local function level_time(v)
  if finite(v) and v >= 0 and v <= 5000 then return v end
  return nil, "ms, 0 to 5000"
end

function M.level_time(k) return perf and perf[k] or M[LevelTimes[k]] end

function M.set_level_time(k, ms)
  local v, why = level_time(ms)
  if not v then return nil, k .. ": " .. why end
  if v == M.level_time(k) then return true end
  perf = perf or {}
  perf[k] = v ~= M[LevelTimes[k]] and v or nil
  return true
end

function M.set(m)
  local warnings = {}
  for i = #routes, 1, -1 do
    if routes[i].owner == false then table.remove(routes, i) end
  end
  lfo_slots.release(false)
  eg_slots.release(false)
  perf = nil
  standard = nil
  set_macros(type(m) == "table" and m.macros or nil, warnings)
  if type(m) == "table" then
    perf = copy(m)
    for k in pairs(LevelTimes) do
      local v, why = level_time(perf[k])
      if perf[k] ~= nil and not v then warnings[#warnings + 1] = k .. ": " .. why end
      perf[k] = v
    end
    for n, l in pairs(type(m.lfos) == "table" and m.lfos or {}) do
      local ok, err = set_lfo(n, l, false)
      if not ok then warnings[#warnings + 1] = ("lfos[%s]: %s"):format(tostring(n), err) end
    end
    for n, e in pairs(type(m.egs) == "table" and m.egs or {}) do
      local ok, err = set_eg(n, e, false)
      if not ok then warnings[#warnings + 1] = ("egs[%s]: %s"):format(tostring(n), err) end
    end
    for i, spec in ipairs(type(m.routes) == "table" and m.routes or {}) do
      local r, err = make_route(copy(spec), false)
      if r then
        r.slot = i
        routes[#routes + 1] = r
      else
        warnings[#warnings + 1] = ("routes[%d]: %s"):format(i, err)
      end
    end
  end
  for _, w in ipairs(warnings) do fault.warn("modulation", w .. ": ignored") end
  if not has_macros(type(m) == "table" and m or {}) then
    standard = false
    for n = 1, #M.Standard do if macros[n].value ~= 0 then add_standard() break end end      -- (as it was saved)
  end
  rebuild()
  return warnings
end

function M.get()
  local m, list = copy(perf), {}
  if m and type(m.routes) == "table" then       -- (without the free numbers)
    local kept, now = {}, {}                    -- now[a route's number] = the one it gets
    for i, r in ipairs(m.routes) do if type(r) == "table" then kept[#kept + 1] = r now[i] = #kept end end
    for _, r in ipairs(kept) do                 -- (what moves a route's depth goes with it; one that is gone: a free number)
      local of = type(r.target) == "string" and tonumber(r.target:match("^mod%.route(%d+)%.depth$"))
      if of then r.target = ("mod.route%d.depth"):format(now[of] or math.min(#kept + 1, M.Routes)) end
    end
    m.routes = kept
  end
  local last_one = 0
  for n = 1, M.Macros do
    local v, name = macros[n].value, macros[n].name
    list[n] = { value = v ~= 0 and v or nil, name = name ~= "" and name or nil }
    if next(list[n]) ~= nil then last_one = n end
  end
  for n = last_one + 1, M.Macros do list[n] = nil end
  if last_one > 0 then
    m = m or {}
    m.macros = list
  elseif m then
    m.macros = nil
  end
  return m
end

-- One part at a time. [kind] = { the matrix's list, how many, its setter, its checker }
local Parts = { lfo = { "lfos", M.LFOs, set_lfo }, eg = { "egs", M.EGs, set_eg }, route = { "routes" } }
local function part_of(kind, n)
  local p = Parts[kind]
  if not p then return nil, tostring(kind) .. ": lfo, eg or route" end
  if not is_index(n, p[2] or M.Routes) then return nil, ("%s 1-%d"):format(kind, p[2] or M.Routes) end
  local list = perf and perf[p[1]]
  return p, type(list) == "table" and list or nil
end

function M.part(kind, n)
  local p, list = part_of(kind, n)
  if not p then return nil, list end
  return list and list[n] or false
end

function M.set_part(kind, n, x)
  local p, list = part_of(kind, n)
  if not p then return nil, list end
  x = x and copy(x) or false
  if p[3] then
    local ok, why = p[3](n, x or nil, false)
    if not ok then return nil, why end
  else
    local r, why
    if x then
      r, why = make_route(x, false)
      if not r then return nil, why end
      r.slot = n
      if standard ~= nil and from_macro(x) then no_standard() end
    end
    for i = #routes, 1, -1 do
      if routes[i].owner == false and routes[i].slot == n then table.remove(routes, i) end
    end
    routes[#routes + 1] = r
    rebuild()
  end
  perf = perf or {}
  if not list then
    list = {}
    perf[p[1]] = list
  end
  if p[3] then list[n] = x or nil
  else                                  -- (a list with no gaps: false for a number that is free)
    for i = #list + 1, n - 1 do list[i] = false end
    list[n] = x
    while #list > 0 and not list[#list] do list[#list] = nil end
  end
  if next(list) == nil then perf[p[1]] = nil end
  if next(perf) == nil then perf = nil end
  return true
end

function M.clear()
  routes, perf, sources = {}, nil, {}
  standard = false              -- (no macros of its own: M.Standard's again, as one is moved)
  set_macros()
  lfo_slots.clear()
  eg_slots.clear()
  rebuild()
end

function M.targets()
  local list = {}
  for _, x in pairs(targets) do
    local value, setting
    if x.slot then
      value = x.last and x.last * x.scale
      setting = tonumber(native.md_curve_target(x.id, x.ctg, x.arg, 0)) * x.scale
    else
      value, setting = x.t.applied(x.tg), x.t.get(x.tg)
    end
    list[#list + 1] = { x.name, x.tg, value, setting }
  end
  table.sort(list, function(a, b)
    return a[1] < b[1] or (a[1] == b[1] and (a[2] or 0) < (b[2] or 0))
  end)
  return list
end

-- (no garbage: a stick that moves asks at each step)
function M.uses(name)
  for i = 1, #routes do
    local spec = routes[i].spec
    if spec.source == name or spec.by == name then return true end
  end
  return false
end

function M.routes()
  local list = {}
  for i, r in ipairs(routes) do list[i] = { spec = r.spec, owner = r.owner } end
  return list
end

---------------------------------------------------------------------------
-- Every main-loop pass (main.tick); now: microseconds (sched's)

function M.run(now)
  if report then
    local first, missed = report[1], report[2]
    report = nil
    log("no free curve for %s%s: not moved", first,
        missed > 1 and (" and %d more targets"):format(missed - 1) or "")
  end
  if #routes == 0 then return end
  now = now or now_us()
  if now < next_due then return end
  next_due = now + M.Interval * 1000

  for _, x in pairs(targets) do x.sum = 0 end
  for _, r in ipairs(routes) do
    local v = r.fn(now) * (r.moved or r.depth)
    if r.by then v = v * r.by(now) end
    if v ~= v or v == 1/0 or v == -1/0 then v = 0 end   -- (a source gone wrong: no NaN reaches a target)
    for _, k in ipairs(r.keys) do
      local x = targets[k[1]]
      if x then x.sum = x.sum + v end
    end
  end
  for _, x in pairs(targets) do
    if x.slot then
      local setting = tonumber(native.md_curve_target(x.id, x.ctg, x.arg, 0))
      if setting == setting then                -- (not NaN: a target there is)
        local v = setting * x.scale + x.sum
        if x.lo then
          if v < x.lo then v = x.lo elseif v > x.hi then v = x.hi end
        end
        v = v / x.scale
        if not x.last or abs(v - x.last) > 1e-5 then
          glide(x, v)
        elseif abs(v - setting) > x.near then
          -- its glide has ended, and the engine is at the bare setting: it
          -- was applied over it since (or a voice load took an operator's
          -- gain): moved again. (Elsewhere: a script's curve moves it.)
          if abs(native.md_curve_target(x.id, x.ctg, x.arg, 1) - setting) <= x.near
             and native.md_curve_state(x.slot, nil, nil) == 2 then
            glide(x, v)
          end
        end
      end
    else
      if x.t.renew then                 -- (a script's setting: its script may have come since, or a route's its target)
        x.t.renew(x.t)
        x.lo, x.hi = x.t.min, x.t.max
      end
      local v = x.t.get(x.tg)
      if type(v) == "number" and x.lo then
        v = v + x.sum
        if x.t.whole then v = floor(v + 0.5) end
        if v < x.lo then v = x.lo elseif v > x.hi then v = x.hi end
        if v ~= x.t.applied(x.tg) then x.t.move(x.tg, v) end
      end
    end
  end
end

-- What a script made goes when it is unloaded. System Reset: the performance's
-- matrix as it was set, and nothing else (the curves' own reset is before
-- this one: this module requires curves)
hooks.on_release("modmatrix", M.release, function()
  local p = M.get()                     -- (its macros as they are now)
  M.clear()
  M.set(p)
end)

return M
