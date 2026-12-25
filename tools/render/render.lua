-- render.lua: a performance played on the host, to a WAV file (render.sh
-- runs it, from src/, with the engine's library as arg[1]).
--
-- The performance is read by the kernel's own perffile.lua (voice tables,
-- operator waves and all) and the settings by config.lua; the TGs are
-- Synth_Dexed with MiniDexed's patches, and the effects the kernel's
-- (render.cpp). What it does as the kernel does: each TG's voice, ops,
-- volume, pan, detune, cutoff, resonance, sends, delay_ms, compressor (and its settings),
-- mono, phase, pitch bend range, portamento time, mod wheel and aftertouch
-- routing; channels, note limits, note shift and note filters; the
-- effects from the settings with the performance's overrides; the master
-- volume; the modulation matrix's LFOs and routes (the sources below; the
-- targets: the TG settings above, opN.amount, opN.gain, and effect parameters).
-- What it leaves out: response curves (linear), tuning, scripts, voice
-- banks other than the built-in one (bank 1), effect routes other than
-- the default, the TX81Z's DX7-nearest copy (the extension plays anyway).
--
-- A score is a Lua file returning a table:
--   { length = 12,                   seconds rendered (default: to the
--                                    last event, plus tail)
--     tail = 4,                      seconds after the last event
--     { at = 0, note = 60, vel = 100, len = 2, ch = 1 },   a note
--     { at = 0, notes = { 48, 55, 64 }, vel = 90, len = 4 },  a chord
--     { at = 1, cc = 1, value = 64, ch = 1 },               a CC
--     { at = 1, cc = 1, to = 127, over = 3 },               a CC swept
--     { at = 2, aftertouch = 80 },
--   }
-- ch defaults to 1. Times in seconds.

local ffi = require "ffi"
local lib_path = arg[1]
local perf_path, score_path, out_path = arg[2], arg[3], arg[4]
local opts = {}
for i = 5, #arg do
  local k, v = arg[i]:match("^([%w_]+)=(.*)$")
  if not k then error("not KEY=VALUE: " .. arg[i]) end
  opts[k] = tonumber(v) or v
end

ffi.cdef [[
int r_init (unsigned nTGs, unsigned nNotes, unsigned nRate, unsigned nEngine, unsigned nOver);
unsigned md_tg_count (void);
unsigned md_voice_byte_max (unsigned nOffset);
unsigned md_op_ext_max (unsigned nField);
void md_tg_voice_load (unsigned nTG, const uint8_t *pVoice);
void md_tg_op_ext_set (unsigned nTG, unsigned nOp, const uint8_t *pExt);
void md_tg_op_ext_get (unsigned nTG, unsigned nOp, uint8_t *pExt);
double md_tx81z_freq (const uint8_t *pExt);
int md_wave_table (int nSlot, const float *pAmps, const float *pPhases, unsigned nCount);
unsigned md_wave_table_slots (void);
void md_log (int nLevel, const char *pMessage);
void md_tg_op_tables_set (unsigned nTG, unsigned nOp, const int8_t *pSlots, unsigned nCount);
unsigned md_tg_op_tables_get (unsigned nTG, unsigned nOp, int8_t *pSlots);
int md_tg_op_table_get (unsigned nTG, unsigned nOp);
void md_tg_op_amount_offset (unsigned nTG, unsigned nOp, int nOffset);
void md_tg_op_gain (unsigned nTG, unsigned nOp, int nGain);
unsigned r_tg_last (unsigned nTG, float *pOut);
int r_tg (unsigned nTG, const char *pName, float fValue);
int r_control (unsigned nTG, const char *pName, unsigned nValue);
int r_fx (const char *pEffect, const char *pParam, float fValue);
void r_master (float fVolume);
void r_key (unsigned nTG, unsigned nNote, unsigned nVelocity, float fGain);
void r_settle (void);
void r_run (unsigned nFrames);
void r_stats (float *pTGRMS, float *pTGPeak, float *pMix, unsigned long *pClipped);
int r_write (const char *pPath);
]]
local E = ffi.load(lib_path)

package.path = "lua/?.lua;lua/?/init.lua;cores/dexed/lua/?.lua;" .. package.path
package.preload.lfs = function() return {} end
package.preload.native = function()
  return setmetatable({ constants = { ChannelOmni = 16, ChannelDisabled = 17 } },
          { __index = E })
end

local quiet = opts.quiet == 1
local function say(...) if not quiet then print(string.format(...)) end end
local function warn(...) io.stderr:write("render: ", string.format(...), "\n") end

-- The settings: a file's, or the defaults, on a Pi 4
local Platform = { Model = 4, AllToneGenerators = 32, MaxNotes = 64, MultiCore = true,
       ThruRoutes = 32, MaxEncoders = 16, MaxRouteSteps = 8 }
local config = require "config"
for k, v in pairs(Platform) do if config[k] == nil and k:match("^Max") then config[k] = v end end
local cfg
if opts.settings then
  cfg = config.load(opts.settings, Platform)
else
  cfg = config.resolve({}, Platform)
end
local tgs = tonumber(opts.tgs) or cfg.engine.tone_generators
local notes = tonumber(opts.notes) or cfg.engine.polyphony
local engines = { msfa = 0, mki = 1, opl = 2 }
local engine = engines[opts.engine or cfg.engine.type] or 0
local Rate = 48000
local over = tonumber(opts.oversampling) or cfg.engine.oversampling
assert(E.r_init(tgs, notes, Rate, engine, over) == 1, "the engine cannot start")

-- The performance
local perffile = require "perffile"
local layers = require "layers"
local perf, why, warnings = perffile.load(perf_path, tgs)
if not perf then error(perf_path .. ": " .. tostring(why)) end
for _, w in ipairs(warnings or {}) do warn("%s: %s", perf_path, w) end

-- Each TG: its voice, then its settings
local patch = require "patch"
local voices = require "voices"
local rom = require "voices_rom"
local waves = require "waves"
local ExtSize = voices.ExtSize
local buf = ffi.new("uint8_t[156]")
local ext_buf = ffi.new("uint8_t[?]", ExtSize)

local function hex_voice(text)
  local i = 0
  for byte in text:gmatch("%x%x") do buf[i] = tonumber(byte, 16); i = i + 1 end
  return i == 156 and buf or nil
end

local Settings = { "volume", "pan", "detune", "cutoff", "resonance", "reverb_send",
       "delay_send", "delay_ms", "compressor.enabled", "compressor.pre_gain",
       "compressor.threshold", "compressor.ratio", "compressor.attack", "compressor.release",
       "mono", "polyphony", "pitch_bend.range", "portamento.time", "mod_wheel.range",
       "aftertouch.range", "phase", "filter.mode", "filter.drive", "filter.output",
       "filter.poles", "overdrive" }
local function get(t, path)
  for part in path:gmatch("[^.]+") do
    if type(t) ~= "table" then return nil end
    t = t[part]
  end
  return t
end
local function num(v, name)
  if v == true then return 1 elseif v == false then return 0 end
  local row = perffile.by_path[name]
  if type(v) == "string" and row and row.choices then  -- a choice: 0 for its first
    for i, c in ipairs(row.choices) do if c == v then return i - 1 end end
  end
  return v
end

local tg_set = {}       -- [tg][name] = the setting (for the routes)
for t = 1, tgs do
  local s = perf.tg[t]
  local v = s.voice_data ~= "" and hex_voice(s.voice_data) or nil
  if not v then
    if s.bank ~= 1 then warn("TG%d: bank %d is not here: the built-in bank's voice", t, s.bank) end
    v = hex_voice(rom[s.voice] or rom[1])
  end
  E.md_tg_voice_load(t, v)
  if s.ops and next(s.ops) then
    local ext, err = patch.ops_to_ext(s.ops)
    if not ext then
      warn("TG%d ops: %s", t, err)
    else
      for op = 1, 6 do
        E.md_tg_op_ext_set(t, op, ext + (op - 1) * ExtSize)
        E.md_tg_op_ext_get(t, op, ext_buf)
        waves.assign(t, op, ext_buf)
      end
    end
  end
  tg_set[t] = {}
  for _, name in ipairs(Settings) do
    local x = num(get(s, name), name)
    tg_set[t][name] = x
    E.r_tg(t, name, x)
  end
  for _, c in ipairs { "mod_wheel", "aftertouch" } do
    local bits = (s[c].pitch and 1 or 0) + (s[c].amplitude and 2 or 0) + (s[c].eg_bias and 4 or 0)
    E.r_tg(t, c .. ".target", bits)
  end
  if s.response then
    for k, r in pairs(s.response) do
      if r ~= "linear" then warn("TG%d: response.%s is played linear here", t, k) end
    end
  end
end

-- solo=2,3: only those TGs sound
if opts.solo then
  local keep = {}
  for n in tostring(opts.solo):gmatch("%d+") do keep[tonumber(n)] = true end
  for t = 1, tgs do
    if not keep[t] then E.r_tg(t, "volume", 0); tg_set[t].volume = -1000 end
  end
end

-- The effects: the settings, then the performance's overrides
local fx_value = {}     -- ["reverb.size"] = value
local function choice(p, v)
  if v == true then return 1 elseif v == false then return 0 end
  if type(v) == "string" and p.choices then
    local i = 0
    for c in p.choices:gmatch("[^,]+") do
      if c == v then return i end
      i = i + 1
    end
    return nil
  end
  return v
end
local function section_of(root, sec) return get(root, sec) end
for _, effect in ipairs(require "fxparams") do
  local base = section_of(cfg, effect.section) or {}
  local over = perf.effects and section_of(perf.effects, effect.section) or {}
  for _, p in ipairs(effect.params) do
    local v = over[p.name]
    if v == nil then v = base[p.name] end
    if v == nil then v = p.default end
    local x = choice(p, v)
    if x == nil then
      warn("%s.%s: %s is not a value", effect.section, p.name, tostring(v))
    else
      fx_value[effect.name .. "." .. p.name] = x
      if E.r_fx(effect.name, p.name, x) == 0 then
        warn("%s.%s: no such effect parameter", effect.name, p.name)
      end
    end
  end
end
if cfg.effects and cfg.effects.route then warn("effects.route: the default route is played") end
E.r_master(cfg.sound.master_volume / 127)

-- The modulation matrix (modmatrix.lua's sources and the targets above)
local tempo = perf.tempo ~= 0 and perf.tempo or (cfg.tempo and cfg.tempo.bpm) or 120
local lfos, routes, macros = {}, {}, {}
local function lfo_value(l, time)
  local hz = l.rate or (tempo / 60 / (l.beats or 1))
  local ph = (time * hz + (l.phase or 0)) % 1
  local shape = l.shape or "sine"
  if shape == "sine" then return math.sin(2 * math.pi * ph)
  elseif shape == "triangle" then return 1 - 4 * math.abs(ph - 0.5)
  elseif shape == "saw" then return 2 * ph - 1
  elseif shape == "square" then return ph < 0.5 and 1 or -1
  else  -- random, smooth: a value each cycle (smooth glides to it)
    local n = math.floor(time * hz + (l.phase or 0))
    l.vals = l.vals or {}
    local function at(k)
      if not l.vals[k] then l.vals[k] = math.random() * 2 - 1 end
      return l.vals[k]
    end
    if shape == "random" then return at(n) end
    local f = ph * ph * (3 - 2 * ph)
    return at(n) + (at(n + 1) - at(n)) * f
  end
end
if perf.mod then
  lfos = perf.mod.lfos or {}
  macros = perf.mod.macros or {}
  for _, r in ipairs(perf.mod.routes or {}) do
    routes[#routes + 1] = r
    if (r.source .. " " .. (r.by or "")):find("tg%d+_level") then warn("a TG's level is no source here") end
  end
end
local Ranges = { volume = { 0, 127 }, pan = { 0, 127 }, detune = { -99, 99 }, cutoff = { 0, 99 },
     resonance = { 0, 99 }, reverb_send = { 0, 99 }, delay_send = { 0, 99 } }
local fx_range = {}
for _, effect in ipairs(require "fxparams") do
  for _, p in ipairs(effect.params) do fx_range[effect.name .. "." .. p.name] = { p.min, p.max } end
end

local state = { cc = {}, mod_wheel = 0, aftertouch = 0, pitch_bend = 0, velocity = 0, note = 0 }
local function source(name, time)
  local l = name:match("^lfo(%d+)$")
  if l then return lfos[tonumber(l)] and lfo_value(lfos[tonumber(l)], time) or 0 end
  local m = name:match("^macro(%d+)$")
  if m then return ((macros[tonumber(m)] or {}).value or 0) / 127 end
  local c = name:match("^cc(%d+)$")
  if c then return (state.cc[tonumber(c)] or 0) / 127 end
  local named = { mod_wheel = 1, breath_control = 2, foot_control = 4, expression = 11 }
  if named[name] then return (state.cc[named[name]] or 0) / 127 end
  return state[name] or 0
end

local function clamp(x, r) return math.max(r[1], math.min(r[2], x)) end
local amount_moved = {}
local warned_target = false
local function apply_routes(time)
  if #routes == 0 then return end
  local sums = {}       -- [key] = { kind, tg, name, sum }
  for _, r in ipairs(routes) do
    local v = source(r.source, time) * (r.depth or 1) * (r.by and source(r.by, time) or 1)
    local target = r.target
    local tgn, rest = target:match("^tg(%d+)%.(.+)$")
    if tgn then target = rest end
    local list = tgn and { tonumber(tgn) } or (type(r.tg) == "table" and r.tg) or (r.tg and { r.tg })
    if fx_range[target] then
      local k = "fx:" .. target
      sums[k] = sums[k] or { "fx", nil, target, 0 }
      sums[k][4] = sums[k][4] + v
    else
      if not list then list = {} for t = 1, tgs do list[t] = t end end
      for _, t in ipairs(list) do
        if t > tgs then goto next end   -- (past the TG count: left out, as modmatrix.lua does)
        local k = ("%d:%s"):format(t, target)
        sums[k] = sums[k] or { "tg", t, target, 0 }
        sums[k][4] = sums[k][4] + v
        ::next::
      end
    end
  end
  for _, s in pairs(sums) do
    local kind, t, name, sum = s[1], s[2], s[3], s[4]
    if kind == "fx" then
      local e, p = name:match("^(%w+)%.(.+)$")
      E.r_fx(e, p, clamp(fx_value[name] + sum, fx_range[name]))
    elseif Ranges[name] then
      E.r_tg(t, name, clamp(tg_set[t][name] + sum, Ranges[name]))
    elseif name:match("^op%d%.amount$") then
      E.md_tg_op_amount_offset(t, tonumber(name:match("%d")), math.floor(sum + 0.5))
      amount_moved[t] = true
    elseif name:match("^op%d%.gain$") then
      E.md_tg_op_gain(t, tonumber(name:match("%d")), math.floor(sum + 0.5))
    elseif not warned_target then
      warned_target = true
      warn("route target %s is not played here", name)
    end
  end
end

E.r_settle()            -- (the voices loaded: before any note, as on the Pi)

-- The score, as key events at frames
local score = dofile(score_path)
local events = {}
local function add(t, fn) events[#events + 1] = { frame = math.floor(t * Rate), fn = fn, seq = #events } end
local function channel_tgs(ch)
  local out = {}
  for t = 1, tgs do
    local c = perf.tg[t].channel
    if c == "omni" or c == ch then out[#out + 1] = t end
  end
  return out
end
local function key(ch, note, vel)
  if vel > 0 then state.velocity, state.note = vel / 127, note / 127 end
  for _, t in ipairs(channel_tgs(ch)) do
    local s = perf.tg[t]
    local f = s.note_filter
    local n = note + s.note_shift
    if vel == 0 then
      if n >= 0 and n <= 127 then E.r_key(t, n, 0, 1) end
    else
      local by_note, by_velocity = s.note_fade, s.velocity_fade
      local gain = layers.range(note, s.note_low, s.note_high, by_note.width, by_note.curve)
                   * layers.range(vel, s.velocity_low, s.velocity_high, by_velocity.width, by_velocity.curve, 1)
      if gain >= layers.Least and n >= 0 and n <= 127
         and (f.every <= 1 or note % f.every == f.offset) then
        E.r_key(t, n, vel, gain)
      end
    end
  end
end
local function cc(ch, num, value)
  state.cc[num] = value
  for _, t in ipairs(channel_tgs(ch)) do
    if num == 1 then E.r_control(t, "mod_wheel", value)
    elseif num == 64 then E.r_control(t, "sustain", value)
    elseif num == 7 then E.r_tg(t, "volume", value); tg_set[t].volume = value
    elseif num == 11 then E.r_tg(t, "expression", value) end
  end
end
local last = 0
for _, ev in ipairs(score) do
  local ch = ev.ch or 1
  local at = ev.at or 0
  local list = ev.notes or (ev.note and { ev.note })
  if list then
    for _, n in ipairs(list) do
      add(at, function() key(ch, n, ev.vel or 100) end)
      if ev.len then
        add(at + ev.len, function() key(ch, n, 0) end)
        last = math.max(last, at + ev.len)
      end
    end
  elseif ev.cc and ev.over then
    local from = ev.value or state.cc[ev.cc] or 0
    local steps = math.max(1, math.floor(ev.over * 100))
    for i = 0, steps do
      add(at + ev.over * i / steps, function() cc(ch, ev.cc, math.floor(from + (ev.to - from) * i / steps + 0.5)) end)
    end
    last = math.max(last, at + ev.over)
  elseif ev.cc then
    add(at, function() cc(ch, ev.cc, ev.value) end)
  elseif ev.aftertouch then
    add(at, function()
      state.aftertouch = ev.aftertouch / 127
      for _, t in ipairs(channel_tgs(ch)) do E.r_control(t, "aftertouch", ev.aftertouch) end
    end)
  end
  last = math.max(last, at)
end
table.sort(events, function(a, b) if a.frame ~= b.frame then return a.frame < b.frame end return a.seq < b.seq end)

local length = score.length or (last + (score.tail or 4))
local total = math.floor(length * Rate)
local Block = 256
local i, frame = 1, 0
while frame < total do
  while events[i] and events[i].frame <= frame do events[i].fn(); i = i + 1 end
  apply_routes(frame / Rate)
  E.r_run(Block)
  frame = frame + Block
end
assert(E.r_write(out_path) == 1, "cannot write " .. out_path)

-- The levels
local rms, peak = ffi.new("float[?]", tgs), ffi.new("float[?]", tgs)
local mix, clipped = ffi.new("float[2]"), ffi.new("unsigned long[1]")
E.r_stats(rms, peak, mix, clipped)
say("%s: %.1f s, %d TGs", out_path, length, tgs)
for t = 0, tgs - 1 do
  if peak[t] > -100 then say("  TG%-2d  rms %6.1f dB  peak %6.1f dB", t + 1, rms[t], peak[t]) end
end
say("  mix   rms %6.1f dB  peak %6.1f dB  clipped %d samples", mix[0], mix[1], tonumber(clipped[0]))
