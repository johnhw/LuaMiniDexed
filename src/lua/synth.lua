-- synth.lua: the state of the tone generators (TGs), the voice banks,
-- bank select and program change.
--
-- Scripts set and read a TG's settings with M.set(tg, path, value) and
-- M.get(tg, path): by their path in a performance file ("volume",
-- "pitch_bend.range"), in the file's form (TGs from 1; voice 1-32; channel
-- 1-16, "omni" or "off"; portamento.mode "full_time"; switches true and
-- false). The getters answer from here: this is the only copy of the state.
--
-- Underneath, M.param(tg, name, value) sets one of the engine's
-- parameters (core/tgparam.h: named as the settings, plus the controllers
-- "expression" and "pitch_bend") in the engine's numbers (0/1 for a
-- switch, 0-based for a choice), as MIDI and SysEx do: md_tg_param clamps,
-- traces and applies it, and the state keeps a setting's value (an
-- inactive TG's is not kept). M.setter(name) is that function for one
-- parameter, for the hot paths.
--
-- For scripts that play a TG or change its voice themselves (a voice
-- allocator, a morph):
--   synth.note_on(tg, note, velocity)   a key down on this TG alone, whatever
--                                its channel (off too). Its note limits and
--                                shift apply; its note filter, velocity range
--                                and velocity response, which are of notes
--                                that come in, do not. Velocity 0: note_off
--   synth.note_off(tg, note)     the key up
--   synth.silence(tg)            every note of the TG cut at once
--   synth.voice_update(tg, voice, ext)   the TG's voice changed to this one,
--                                writing only what differs: the notes playing
--                                go on, with the new voice (voice_load ends
--                                them). voice: voices.VoiceSize bytes, the
--                                last the operators on (its bits as op_mask's;
--                                0, as voice_bytes gives it: left as they are);
--                                ext: 6 * voices.ExtSize bytes (nil: none)
--   each true, or nil and why
--
-- What a TG's file has that is not understood (kept.lua; perffile.parse's lists), for
-- a save to put back:
--   synth.keep(tg, kept, voice_kept)   its settings', and its voice's, once they are
--                                set: a voice loaded after it (voice_load) ends the
--                                voice's
--   synth.kept(tg)               both

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local trace = require "trace"
local voices = require "voices"
local curves = require "curves"
local fault = require "fault"
local waves = require "waves"
local response = require "response"
local util = require "util"
local keep = require "kept"
local channels = require "channels"
local perf = require "perffile"
local config = require "config"
local targets = require "targets"
local scripts = require "scripts"       -- (MiniDexed's SysEx header)
local hooks = require "hooks"
-- Fx, and midi through midi(), are required where used, as they require
-- this module; patch and tx81z too, as the boot does not load them.
local log = util.logger("synth")
local function midi() return require "midi" end   -- (midi requires this module)

local M = {}

-- synth.settle([tg [, name]]): the settings and voice parameters a
-- modulation route moves in steps (every TG's, a TG's or the one named) back as they
-- were set, until its next update: before they are read to be kept, stepped or
-- compared, or set (a value set that is the modulated one was not seen as a
-- change). modmatrix.lua's, once it is loaded (it requires this module).
function M.settle() end

local band, bor, bxor, lshift, rshift = bit.band, bit.bor, bit.bxor, bit.lshift, bit.rshift

local Omni, Disabled = channels.Omni, channels.Disabled

-- [tg] = { bank (1-16384), bank_msb (as MIDI bank select sets it), voice
-- (1-32), channel, prev_channel, note_low, note_high, note_shift,
-- note_every, note_offset, velocity_low, velocity_high, op_mask, delay
-- (ms), and each engine parameter
-- that is a setting by its name ("pitch_bend.range"), in the engine's
-- numbers }, for every TG (1 .. md_tg_max())
local tgs = {}
M.tgs = tgs
local active = 0                        -- md_tg_count(): the TGs that store
local expand_pc = true                  -- midi.expand_pc_across_banks
local auto_dump = false                 -- midi.auto_voice_dump_on_pc
local dump_device = "ttyS1"             -- midi.voice_dump_device
local headerless = false                -- midi.headerless_sysex_voices
local banks = nil                       -- voices.load()
local compressor = nil                  -- sound.compressor: nil, or forced on or off
local voice_buf = ffi.new("uint8_t[?]", voices.VoiceSize)
local op_buf = ffi.new("uint8_t[?]", voices.ExtSize)            -- an operator's extension
local no_ext = ffi.new("uint8_t[?]", voices.ExtSize)            -- and none (never written)
local ext_buf = ffi.new("uint8_t[?]", 6 * voices.ExtSize)       -- a voice's (a sidecar's, SysEx's)
local engine_buf = ffi.new("char[512]")
local dump_buf = ffi.new("uint8_t[?]", voices.VoiceDumpSize)

local clamp = util.clamp
local set_compressor            -- (below)

local function whole(v)                 -- the nearest whole number (0 if not a number, or NaN)
  v = tonumber(v)
  if v ~= v or v == nil then return 0 end
  return math.floor(v + 0.5)
end

---------------------------------------------------------------------------
-- The state

-- The state's keys that are kept here, not by the engine, and the
-- performance setting each starts at the default of (perffile.lua); the
-- engine's parameters start at their defaults (M.params: the engine has
-- applied them, and they are perffile's: checked below)
local StateKeys = {
  bank = "bank", voice = "voice", channel = "channel", prev_channel = "channel",
  note_low = "note_low", note_high = "note_high", note_shift = "note_shift",
  note_every = "note_filter.every", note_offset = "note_filter.offset",
  velocity_low = "velocity_low", velocity_high = "velocity_high",
  op_mask = "ops_on", delay = "delay_ms",
}

local init_state                -- (below: M.params first)

-- The settings synth.lua reads (again when they change: config.set)
function M.configure(cfg)
  expand_pc = cfg.midi.expand_pc_across_banks
  auto_dump = cfg.midi.auto_voice_dump_on_pc
  dump_device = cfg.midi.voice_dump_device
  headerless = cfg.midi.headerless_sysex_voices
  local forced = compressor
  compressor = cfg.sound.compressor
  if forced ~= compressor and tgs then          -- each TG's again, or forced
    for tg, s in pairs(tgs) do set_compressor(tg, s["compressor.enabled"]) end
  end
end

function M.start(cfg)
  M.configure(cfg)
  init_state()
  banks = voices.load(nil, headerless)
  for _, line in ipairs(banks.log) do log.warn("%s", line) end
end

---------------------------------------------------------------------------
-- The setters

-- The state of tg if it is active (C++'s setters ignore the others)
local function state(tg)
  if type(tg) ~= "number" or tg > active then return nil end
  return tgs[tg]
end

-- Why a TG or an operator is refused: nil and a sentence
local function no_tg(tg) return nil, ("TG%s: not an active TG"):format(tostring(tg)) end
-- Whether tg is a TG that plays: true, or nil and why
function M.is_tg(tg)
  if state(tg) then return true end
  return no_tg(tg)
end
local function no_op(op) return nil, ("OP%s: not an operator (1-6)"):format(tostring(op)) end
local function is_op(op) return type(op) == "number" and op >= 1 and op <= 6 end

-- The redraws asked for, taken by menu.lua: M.Redraw (the screen) and
-- M.RedrawParameter (a parameter shown may have changed)
M.Redraw, M.RedrawParameter = 1, 2
local pending = 0
function M.parameter_changed() pending = bor(pending, M.RedrawParameter) end
function M.display_changed() pending = bor(pending, M.Redraw) end
function M.take_pending()
  local p = pending
  pending = 0
  return p
end
local changed = M.parameter_changed

-- The engine's TG parameters (core/tgparam.h, in its order): [name] = {
-- id, min, max, default, setting }. A setting is kept in tgs[tg][name]; a
-- controller (expression, pitch_bend) is not.
M.params = {}
local setters = {}              -- [name] = fn(tg, value)
do
  local info = ffi.new("md_param_info")
  local set = native.md_tg_param
  local id = 0
  while native.md_tg_param_info(id, info) ~= 0 do
    local p, name = id, ffi.string(info.name)
    local lo, hi = info.min, info.max
    local def = { id = p, min = lo, max = hi, default = info.def, setting = info.setting ~= 0 }
    M.params[name] = def
    if def.setting then
      setters[name] = function(tg, v)
        v = whole(v)
        set(tg, p, v)
        local s = state(tg)
        if s then
          s[name] = clamp(v, lo, hi)
          changed()
        end
      end
    else
      setters[name] = function(tg, v) set(tg, p, whole(v)) end
    end
    id = id + 1
  end
end

-- Every TG's state before the start-up, as the engine starts (the
-- inactive TGs too)
function init_state()
  active = native.md_tg_count()
  for tg = 1, native.md_tg_max() do
    local s = { bank_msb = 0 }
    for name, p in pairs(M.params) do
      if p.setting then s[name] = p.default end
    end
    for key, path in pairs(StateKeys) do s[key] = perf.by_path[path][3] end
    tgs[tg] = s
  end
end

-- The setter of an engine parameter: fn(tg, value)
function M.setter(name)
  return assert(setters[name], "no engine parameter " .. tostring(name))
end

-- An engine parameter, in the engine's numbers
function M.param(tg, name, v)
  setters[name](tg, v)
end

-- The TG's delay in ms, decimals allowed (C++ keeps hundredths of a ms and
-- rounds to the nearest sample); the state keeps ms
local set_delay
do
  local d = M.params.delay
  M.DelayMax = perf.by_path.delay_ms.max
  assert(M.DelayMax * 100 == d.max, "perffile.lua: delay_ms: its max is not the engine's (core/tgparam.h)")
  function set_delay(tg, ms)
    local v = clamp(math.floor((tonumber(ms) or 0) * 100 + 0.5), d.min, d.max)
    native.md_tg_param(tg, d.id, v)
    local s = state(tg)
    if s then
      s.delay = v / 100
      changed()
    end
  end
end

-- The compressor: as the settings force it (sound.compressor), if they
-- do; the state keeps the TG's own (a performance's, saved with it)
do
  local c = M.params["compressor.enabled"]
  function set_compressor(tg, on)
    local v = (on == true or (type(on) == "number" and on ~= 0)) and 1 or 0
    local forced = compressor == nil and v or (compressor and 1 or 0)
    native.md_tg_param(tg, c.id, forced)
    local s = state(tg)
    if s then
      s["compressor.enabled"] = v
      changed()
    end
  end
end

-- The TG's MIDI channel (channels.lua's values: 1-16, omni, off; others
-- are ignored): going to omni remembers the channel for omni off
local ValidChannel = {}
for _, ch in ipairs(channels.All) do ValidChannel[ch] = true end

-- A TG that changes channel, or the devices it hears (midi.tg_device): its
-- notes are released, with its pedals, for their note offs and pedal ups
-- would come where it no longer hears them (they would hang; a pedal down
-- with no note sounding would hold every note to come).
local held_voice, held_pedals = ffi.new("unsigned[1]"), ffi.new("unsigned[1]")
local voice_held = ffi.new("md_voice")
local function holding(tg)              -- (and held_pedals)
  local sounding = native.md_tg_voice_count(tg, held_voice, held_pedals)
  if held_voice[0] > 0 then return true end             -- a key down (or sent, not yet applied)
  if sounding == 0 then return false end
  for i = 1, native.md_tg_voices(tg) do                      -- a note a pedal holds
    if native.md_tg_voice_info(tg, i, voice_held) ~= 0 and voice_held.sustained ~= 0 then return true end
  end
  return false
end
function M.release_pedals(tg)
  local C = targets.Control
  for _, name in ipairs(targets.Pedals) do native.md_tg_control(tg, C[name], 0) end
end
function M.release_notes(tg)
  if not state(tg) then return end
  local held = holding(tg)              -- (a release tail is not: it is not cut)
  if held or held_pedals[0] ~= 0 then M.release_pedals(tg) end
  if held then native.md_tg_control(tg, targets.Control.notes_off, 0) end
end

local function set_channel(tg, ch)
  if not ValidChannel[ch] then return end
  local s = state(tg)
  if s and s.channel ~= nil and s.channel ~= ch then M.release_notes(tg) end
  native.md_tg_midi_channel(tg, channels.engine(ch))
  if s then
    if ch == Omni and s.channel ~= Omni then s.prev_channel = s.channel end
    s.channel = ch
    changed()
  end
end

---------------------------------------------------------------------------
-- The voice of each TG. The engine keeps it: md_tg_voice_get reads it,
-- md_tg_voice_load loads a whole one (with all operators on) and
-- md_tg_voice_write changes some bytes. The voice SysEx, the voice dump and
-- the menus' voice parameters are done here.

local NameOffset, NameSize = voices.NameOffset, voices.NameSize
local OpSize, OpsOn, OpEnable = voices.OpSize, voices.OpsOn, voices.OpEnable
local read_buf = ffi.new("uint8_t[?]", voices.VoiceSize)
local write_buf = ffi.new("uint8_t[?]", voices.VoiceSize)

-- The voice of an active TG (in a buffer the next call reuses), else nil
local function voice_of(tg)
  if not state(tg) then return nil end
  native.md_tg_voice_get(tg, read_buf)
  return read_buf
end

local function write_byte(tg, offset, value)
  write_buf[0] = value
  native.md_tg_voice_write(tg, offset, write_buf, 1)
end

-- The operator mask (bit 5: OP1 ... bit 0: OP6, as the DX7's)
function M.op_mask(tg, mask)
  local s = state(tg)
  if not s then return no_tg(tg) end
  mask = clamp(whole(mask), 0, voices.AllOps)
  native.md_tg_op_mask(tg, mask)
  s.op_mask = mask
  return true
end

-- An operator's extension (voices.ExtFields: ExtSize bytes) set in the
-- engine, and its table if its wave is a table wave (waves.assign). On
-- the TX81Z's frequencies, the voice's own mode, coarse and
-- fine are set to the DX7's nearest (tx81z.dx7_of), so the voice
-- plays near its pitch without its extension (a .syx, a DX7 dump).
local ExtSize = voices.ExtSize
local function op_ext_set(tg, op, bytes)
  native.md_tg_op_ext_set(tg, op, bytes)
  native.md_tg_op_ext_get(tg, op, op_buf)                       -- (as the engine keeps it)
  waves.assign(tg, op, op_buf)               -- (a table wave's table)
  local mode, c, f = require("tx81z").dx7_of(op_buf)
  if not mode then return end
  local base = (6 - op) * OpSize
  write_buf[0], write_buf[1], write_buf[2] = mode, c, f
  native.md_tg_voice_write(tg, base + 17, write_buf, 3) -- (mode, coarse, fine)
end

-- A whole voice (156 bytes, the engine uses 155), all operators on, and
-- its operators' extension (6 * voices.ExtSize bytes, OP1 first; nil: a
-- DX7 voice, none). Everything that puts a voice into a TG comes here, so
-- that none gets half a voice. True, or nil and why.
function M.voice_load(tg, voice, ext)
  local s = state(tg)
  if not s then return no_tg(tg) end
  M.settle(tg)
  native.md_tg_voice_load(tg, voice)            -- (the extension reset)
  if ext then
    for op = 1, 6 do op_ext_set(tg, op, ext + (op - 1) * ExtSize) end
  end
  s.op_mask = voices.AllOps
  s.voice_kept = nil                            -- (another's)
  return true
end

function M.keep(tg, in_settings, in_voice)
  local s = state(tg)
  if not s then return no_tg(tg) end
  s.kept, s.voice_kept = in_settings, in_voice
  return true
end
function M.kept(tg)
  local s = state(tg)
  if s then return s.kept, s.voice_kept end
end

-- A TG's operators' extension into out (6 * voices.ExtSize bytes, OP1
-- first; new if nil), and whether any operator has one (all 0 for an
-- inactive TG)
function M.voice_ext(tg, out)
  M.settle(tg)
  out = out or ffi.new("uint8_t[?]", 6 * ExtSize)
  local any = false
  for op = 1, 6 do
    local p = out + (op - 1) * ExtSize
    native.md_tg_op_ext_get(tg, op, p)
    for i = 0, ExtSize - 1 do if p[i] ~= 0 then any = true end end
  end
  return out, any
end

-- A TG's voice into out (voices.VoiceSize bytes; new if nil): INIT VOICE
-- for an inactive TG
function M.voice_bytes(tg, out)
  M.settle(tg)
  out = out or ffi.new("uint8_t[?]", voices.VoiceSize)
  ffi.copy(out, voice_of(tg) or voices.InitVoice, voices.VoiceSize)
  return out
end

-- (see the top)
function M.voice_update(tg, voice, ext)
  local s = state(tg)
  if not voice_of(tg) then return no_tg(tg) end
  M.settle(tg)
  local moved = false
  -- (the extension first: a TX81Z operator's sets the DX7's mode, coarse and
  -- fine, which are the voice's to say)
  for op = 1, 6 do
    native.md_tg_op_ext_get(tg, op, op_buf)
    local base = (op - 1) * ExtSize
    for k = 0, ExtSize - 1 do
      if op_buf[k] ~= (ext and ext[base + k] or 0) then
        op_ext_set(tg, op, ext and ext + base or no_ext)
        moved = true
        break
      end
    end
  end
  local now, i = voice_of(tg), 0
  while i < OpsOn do                    -- (the runs of bytes that differ)
    local j = i
    while j < OpsOn and voice[j] ~= now[j] do j = j + 1 end
    if j > i then
      native.md_tg_voice_write(tg, i, voice + i, j - i)
      moved = true
    end
    i = j + 1
  end
  if voice[OpsOn] ~= 0 and voice[OpsOn] ~= s.op_mask then
    M.op_mask(tg, voice[OpsOn])
    moved = true
  end
  if moved then M.display_changed() end
  return true
end

---------------------------------------------------------------------------
-- Notes for one TG

local md_tg_keydown, md_tg_keyup = native.md_tg_keydown, native.md_tg_keyup
local function no_note(note) return nil, ("note %s: not 0-127"):format(tostring(note)) end
local function is_note(note) return type(note) == "number" and note >= 0 and note <= 127 end

function M.note_off(tg, note)
  if not state(tg) then return no_tg(tg) end
  if not is_note(note) then return no_note(note) end
  md_tg_keyup(tg, note)
  return true
end

function M.note_on(tg, note, velocity)
  if not state(tg) then return no_tg(tg) end
  if not is_note(note) then return no_note(note) end
  velocity = clamp(whole(velocity), 0, 127)
  if velocity == 0 then return M.note_off(tg, note) end
  md_tg_keydown(tg, note, velocity)
  return true
end

function M.silence(tg)
  if not state(tg) then return no_tg(tg) end
  native.md_tg_control(tg, targets.Control.panic, 0)
  return true
end

-- The modulation of an operator's amount (a blend's: waves.lua), -99 to
-- 99, added to every note's; never saved, and 0 again at a voice load or a
-- System Reset.
-- The "opN.amount" curve targets (modmatrix) set it too.
function M.amount_offset(tg, op, x)
  if not state(tg) then return no_tg(tg) end
  if not is_op(op) then return no_op(op) end
  native.md_tg_op_amount_offset(tg, op, math.floor(x))
  return true
end

-- An operator's gain, -99 to 99 steps of 0.75 dB (-74 to +74 dB) added to
-- its level in every note (after its envelope); never saved, and 0 again
-- at a voice load or a System Reset. The "opN.gain" curve targets (modmatrix) set it too:
-- a tremolo, a fade or a crossfade of one operator, at audio rate.
function M.op_gain(tg, op, x)
  if not state(tg) then return no_tg(tg) end
  if not is_op(op) then return no_op(op) end
  native.md_tg_op_gain(tg, op, math.floor(x))
  return true
end

-- A System Reset: none of a script's gains and amount offsets is left (an
-- operator, or a whole TG, silent until its next voice)
hooks.on_release("operators", nil, function()
  for tg = 1, active do
    for op = 1, 6 do
      native.md_tg_op_gain(tg, op, 0)
      native.md_tg_op_amount_offset(tg, op, 0)
    end
  end
end)

-- One operator's extension (ExtSize bytes; all 0: none)
function M.op_ext(tg, op, bytes)
  if not state(tg) then return no_tg(tg) end
  if not is_op(op) then return no_op(op) end
  op_ext_set(tg, op, bytes)
  return true
end

-- An operator's wave (waves.lua: a name or an id) and its parameters by
-- name ({ amount = 40 }; a missing one: its default; each held to its
-- range). true, or nil and an error.
function M.set_wave(tg, op, wave, params)
  local w = waves.find(wave)
  if not w then return nil, "no wave " .. tostring(wave) end
  if not state(tg) then return no_tg(tg) end
  if not is_op(op) then return no_op(op) end
  params = params or {}
  native.md_tg_op_ext_get(tg, op, op_buf)
  op_buf[voices.ExtWave] = w.id
  for _, p in ipairs(w.params) do
    local v = tonumber(params[p.name]) or p.default
    op_buf[voices.ExtParam[p.slot]] = clamp(whole(v), p.min or 0, p.max)
  end
  op_ext_set(tg, op, op_buf)
  return true
end

-- An operator's wave (its name; its id if no wave has it) and its
-- parameters by name; or nil and why
function M.wave(tg, op)
  if not state(tg) then return no_tg(tg) end
  if not is_op(op) then return no_op(op) end
  native.md_tg_op_ext_get(tg, op, op_buf)
  local w = waves.find(op_buf[voices.ExtWave])
  if not w then return op_buf[voices.ExtWave], {} end
  local params = {}
  for _, p in ipairs(w.params) do
    params[p.name] = op_buf[voices.ExtParam[p.slot]]
  end
  return w.name, params
end

-- Key curve n (1 to M.KeyCurves): the output level an operator with
-- key_curve = n has at each note, in place of the DX7's level scaling (the
-- DX7II's fractional scaling), every TG's. A unit is an output level step
-- of the DX7's scaling (about 0.75 dB), -127 to 127: negative quieter.
-- spec: a function(note) -> offset (note 0-127); a list of { note, offset }
-- points (straight between them, the ends held); 128 numbers (note 0
-- first); nil: none (0 everywhere). true, or nil and why. Lua's start sets
-- every curve to none: scripts define them (SD:/lua/scripts).
-- A script's goes when it is unloaded: the curve it replaced is back.
M.KeyCurves = voices.OpField.key_curve.max
M.key_curves = {}               -- [n] = the 128 offsets set (note 0 first)
local key_curve_top = {}        -- [n] = { values, owner =, replaced = }: who set it
local curve_buf = ffi.new("int8_t[128]")
local function play_key_curve(n)
  local values = key_curve_top[n] and key_curve_top[n].values
  M.key_curves[n] = values
  for i = 1, 128 do curve_buf[i - 1] = values and values[i] or 0 end
  native.md_key_curve_set(n, curve_buf)
end
function M.key_curve(n, spec)
  if type(n) ~= "number" or n ~= math.floor(n) or n < 1 or n > M.KeyCurves then
    return nil, ("key curve: %s is not 1-%d"):format(tostring(n), M.KeyCurves)
  end
  local values = {}
  if spec == nil then
    for i = 1, 128 do values[i] = 0 end
  elseif type(spec) == "function" then
    for i = 1, 128 do
      local ok, v = pcall(spec, i - 1)
      if not ok then return nil, "key curve: " .. tostring(v) end
      values[i] = v
    end
  elseif type(spec) == "table" and type(spec[1]) == "table" then
    local pts = {}
    for i, p in ipairs(spec) do
      if type(p[1]) ~= "number" or type(p[2]) ~= "number" then
        return nil, ("key curve: point %d is not { note, offset }"):format(i)
      end
      pts[i] = p
    end
    table.sort(pts, function(a, b) return a[1] < b[1] end)
    for i = 1, 128 do
      local x, v = i - 1, nil
      if x <= pts[1][1] then v = pts[1][2]
      elseif x >= pts[#pts][1] then v = pts[#pts][2]
      else
        for k = 2, #pts do
          local a, b = pts[k - 1], pts[k]
          if x <= b[1] then v = a[2] + (b[2] - a[2]) * (x - a[1]) / (b[1] - a[1]) break end
        end
      end
      values[i] = v
    end
  elseif type(spec) == "table" and #spec == 128 then
    for i = 1, 128 do values[i] = spec[i] end
  else
    return nil, "key curve: a function, a list of { note, offset } or 128 numbers"
  end
  for i = 1, 128 do
    local v = values[i]
    if type(v) ~= "number" or v ~= v then
      return nil, ("key curve: note %d: %s is not a number"):format(i - 1, tostring(v))
    end
    values[i] = math.max(-127, math.min(127, math.floor(v + 0.5)))
  end
  local owner = hooks.owner_now()
  -- (over another script's, not the same one's before; MiniDexed's own: over none)
  local below = owner and util.unstack(key_curve_top[n], owner) or nil
  key_curve_top[n] = { values = spec ~= nil and values or nil, owner = owner, replaced = below }
  play_key_curve(n)
  return true
end
hooks.on_release("key curves", function(owner)
  for n, top in pairs(key_curve_top) do
    local left = util.unstack(top, owner)
    if left ~= top then
      key_curve_top[n] = left
      play_key_curve(n)
    end
  end
end)
for n = 1, M.KeyCurves do native.md_key_curve_set(n, nil) end   -- (none until a script's)
require "algorithms"            -- (and algorithms 33-128 as 1, until a script's)

-- A voice parameter by its path (voices.lua's fields): the voice's own
-- ("algorithm", "lfo.speed") or an operator's ("op3.level", "op1.on").
-- M.voice_field(path) -> op (0: the voice's own; 1-6), the field; nil if
-- there is none. An operator's byte is in its OpSize bytes (the voice
-- keeps OP6 first); "on" is its bit of the operator mask (bit 5: OP1).
local field_cache = {}
function M.voice_field(path)
  local e = field_cache[path]
  if e then return e[1], e[2] end
  local op, name = tostring(path):match("^op([1-6])%.(.+)$")
  local f
  if op then
    op, f = tonumber(op), voices.OpField[name]
  else
    op, f = 0, voices.VoiceField[path]
  end
  if not f then return nil end
  field_cache[path] = { op, f }
  return op, f
end

local function offset_of(op, f)
  return op == 0 and f[2] or (6 - op) * OpSize + f[2]
end

-- The parameter's value as the voice keeps it (0 to voices.field_max), 0
-- for an inactive TG or no such parameter
function M.voice_get(tg, path)
  local s, op, f = state(tg), M.voice_field(path)
  if not s or not op then return 0 end
  if f.ext then                 -- (the voice's own: OP1's block)
    native.md_tg_op_ext_get(tg, op == 0 and 1 or op, op_buf)
    return op_buf[f[2]]
  end
  if f[2] == OpEnable then return band(rshift(s.op_mask, 6 - op), 1) end
  return voice_of(tg)[offset_of(op, f)]
end

-- Sets the parameter (as voice_get has it), held to 0 to voices.field_max.
-- true, or nil and why (not a voice parameter, or the TG is not playing)
function M.voice_set(tg, path, value)
  local s, op, f = state(tg), M.voice_field(path)
  if not op then return nil, tostring(path) .. " is not a voice parameter" end
  if not s then return nil, ("TG%s is not playing"):format(tostring(tg)) end
  M.settle(tg, path)
  value = clamp(whole(value), 0, voices.field_max(f))   -- (held to its range)
  if f.ext then
    if op == 0 then op = 1 end  -- (the voice's own: OP1's block)
    trace.write("synth", "voice_set tg=%d op=%d ext=%d v=%d", tg, op, f[2], value)
    native.md_tg_op_ext_get(tg, op, op_buf)
    if f[2] == voices.ExtWave and value ~= op_buf[voices.ExtWave] then
      -- a new wave: its parameters' defaults (the old wave's may be
      -- past their ranges)
      local w = waves.find(value)
      if w then M.set_wave(tg, op, w.id) return true end
    end
    op_buf[f[2]] = value
    op_ext_set(tg, op, op_buf)
    return true
  end
  trace.write("synth", "voice_set tg=%d op=%d offset=%d v=%d", tg, op, f[2] - (op == 0 and voices.Common or 0), value)
  if f[2] == OpEnable then
    local mask = lshift(1, 6 - op)
    M.op_mask(tg, value ~= 0 and bor(s.op_mask, mask)
      or band(s.op_mask, bxor(mask, 255)))
  else
    write_byte(tg, offset_of(op, f), value)
  end
  return true
end

-- The voice name, up to 10 characters ("" for an inactive TG); a control
-- character or a byte above 126 shown as a space (an ESC would reach the
-- display as a command)
function M.voice_name(tg)
  local v = voice_of(tg)
  if not v then return "" end
  local n = 0
  while n < NameSize and v[NameOffset + n] ~= 0 do n = n + 1 end
  return (ffi.string(v + NameOffset, n):gsub("[\1-\31\127-\255]", " "))
end

function M.set_voice_name(tg, name)
  if not state(tg) then return no_tg(tg) end
  name = tostring(name)
  trace.write("synth", "voice_name tg=%d name=%s", tg, name)
  ffi.fill(write_buf, NameSize)
  ffi.copy(write_buf, name, math.min(#name, NameSize))
  native.md_tg_voice_write(tg, NameOffset, write_buf, NameSize)
  return true
end

local checksum = voices.checksum

-- What a Yamaha voice SysEx message of n bytes is (as Dexed checks it):
-- "voice" (one voice), "bank" (32), "param", offset (a voice parameter
-- change: the byte, 0-511) or "function", number (a function parameter);
-- else nil and why it is refused. Just nil for an inactive TG.
function M.sysex_kind(tg, msg, n)
  if not state(tg) then return nil end
  if n < 2 or msg[n - 1] ~= 0xF7 then return nil, "end status byte not detected" end
  if msg[1] ~= 0x43 then return nil, "vendor not Yamaha" end
  if n == 7 then                                -- parameter change
    local group = rshift(band(msg[3], 0x7C), 2)
    if group == 0 then
      return "param", band(msg[4], 0x7F) + band(msg[3], 3) * 128
    elseif group == 2 then
      return "function", msg[4]
    end
    return nil, "unknown parameter change"
  elseif n == voices.VoiceDumpSize then         -- one voice
    local ok, why = voices.check_voice_dump(msg, n)
    if not ok then return nil, why end
    return "voice"
  elseif n == 4104 then                 -- a bank
    if band(msg[3], 0x7F) ~= 9 then return nil, "not a bank bulk upload" end
    if bor(lshift(msg[4], 7), msg[5]) ~= 0x1000 then return nil, "wrong bank bulk upload length" end
    if checksum(msg, 6, 4096) ~= msg[n - 2] then return nil, "bank checksum error" end
    return "bank"
  end
  return nil, "unknown message"
end

-- A single voice dump (voices.VoiceDumpSize bytes, checked) loaded into a TG; name
-- characters above 126 become spaces
function M.sysex_voice_load(tg, msg)
  if not state(tg) then return end
  M.settle(tg)                          -- (here, for it uses write_buf)
  ffi.copy(write_buf, msg + 6, OpsOn)
  write_buf[OpsOn] = 0
  for i = NameOffset, NameOffset + NameSize - 1 do
    if write_buf[i] > 126 then write_buf[i] = 32 end
  end
  local name = ffi.string(write_buf + NameOffset, NameSize):match("^[^%z]*")
  trace.write("synth", "voice_load tg=%d name=%s", tg, name)
  M.voice_load(tg, write_buf)
  changed()
end

-- A voice parameter change: the byte at offset (0..155). The engine holds
-- each byte to its range (CMiniDexed::WriteVoice: an algorithm to 31, a
-- feedback to 7, a name character to 127); the hook point voice.edited
-- (tg, offset, value) is told the value kept (the menus show it).
function M.sysex_voice_data(tg, offset, value)
  if not state(tg) then return end
  offset, value = whole(offset), band(whole(value), 0x7F)       -- (a SysEx byte)
  trace.write("synth", "voice_data tg=%d n=%d v=%d", tg, offset, value)
  if offset >= 0 and offset <= OpsOn then
    write_byte(tg, offset, value)
    hooks.run("voice.edited", tg, offset, voice_of(tg)[offset])
  end
  changed()
end

-- A single voice dump (voices.VoiceDumpSize bytes) of a TG's voice: INIT
-- VOICE for an inactive TG
function M.voice_dump(tg, out)
  local s = tgs[tg]
  if not s then return end
  M.settle(tg)
  ffi.copy(out + 6, voice_of(tg) or voices.InitVoice, OpsOn)
  out[0], out[1], out[2], out[3], out[4], out[5] = voices.voice_header(channels.sysex(s.channel))
  out[6 + OpsOn], out[7 + OpsOn] = checksum(out, 6, OpsOn), 0xF7
end

-- The operators' extension over SysEx (notes/waves.md §7): our
-- own messages, F0 7D 4D 44 cmd 0n ... F7 (scripts.Header: as the
-- script upload's). n is the channel, as in a DX7 voice dump; vv the
-- format (voices.ExtVersion); cs a DX7 checksum of the data before it.
--   10 0n vv <6 x ExtSize bytes, OP1 first> cs   a voice's (87 bytes)
--   11 0n op ff xx                               an operator's byte: op
--                                                0-5 (OP1-OP6), ff the
--                                                byte (0-12), xx its value
--   12 0n                                        a request: answered with a 10
--   13 0n vv <32 x 6 x ExtSize bytes> cs         a bank's (2505 bytes)
-- A DX7 voice dump resets a TG's extension, so the DX7 dump goes first,
-- then the extension. A newer format's message (more bytes an operator)
-- is read for the bytes this one knows; format 1's (voices.ExtSizeV1 bytes
-- an operator) with the rest 0.
M.ExtSysEx = { dump = 0x10, param = 0x11, request = 0x12, bank = 0x13 }
M.ExtDumpSize = 9 + 6 * ExtSize
local ExtVoiceSize = 6 * ExtSize

-- A TG's extension message (M.ExtDumpSize bytes into out); and whether
-- the voice has an extension
function M.ext_dump(tg, out)
  local s = tgs[tg]
  if not s then return end
  scripts.put_header(out)
  out[4], out[5], out[6] = M.ExtSysEx.dump, channels.sysex(s.channel), voices.ExtVersion
  local _, any = M.voice_ext(tg, out + 7)
  out[7 + ExtVoiceSize], out[8 + ExtVoiceSize] = checksum(out, 7, ExtVoiceSize), 0xF7
  return any
end

-- The bytes an operator takes in an extension message (a dump of count
-- voices, n bytes): ExtSize, more in a newer format, ExtSizeV1 in format
-- 1; or nil and why
function M.ext_stride(msg, n, count)
  local size = n - 9
  if n < 10 or msg[n - 1] ~= 0xF7 then return nil, "end status byte not detected" end
  local version = msg[6]
  if version < 1 then return nil, "extension format 0" end
  if size % (6 * count) ~= 0 then return nil, "wrong extension length" end
  local stride = size / (6 * count)
  local want = version == 1 and voices.ExtSizeV1 or ExtSize
  if stride < want or (version <= voices.ExtVersion and stride ~= want) then
    return nil, "wrong extension length"
  end
  if checksum(msg, 7, size) ~= msg[n - 2] then return nil, "extension checksum error" end
  return stride
end

-- A voice's extension from p (6 operators of stride bytes) into ext_buf
local function ext_read(p, stride)
  ffi.fill(ext_buf, 6 * ExtSize)
  local n = math.min(stride, ExtSize)
  for op = 0, 5 do ffi.copy(ext_buf + op * ExtSize, p + op * stride, n) end
  return ext_buf
end

-- An extension message (checked: M.ext_stride) given to a TG's voice
function M.sysex_ext_load(tg, msg, stride)
  if not state(tg) then return end
  M.settle(tg)
  ext_read(msg + 7, stride)
  trace.write("synth", "ext_load tg=%d", tg)
  for op = 1, 6 do op_ext_set(tg, op, ext_buf + (op - 1) * ExtSize) end
  changed()
end

-- An operator's byte (11): op 1-6, the byte's offset (voices.ExtFields)
function M.sysex_ext_param(tg, op, offset, value)
  if not state(tg) or op < 1 or op > 6 or offset < 0 or offset >= ExtSize then return end
  trace.write("synth", "ext_param tg=%d op=%d n=%d v=%d", tg, op, offset, value)
  native.md_tg_op_ext_get(tg, op, op_buf)
  op_buf[offset] = band(value, 0x7F)
  op_ext_set(tg, op, op_buf)
  changed()
end

-- The bank last received over SysEx (M.sysex_bank_add), which a bank's
-- extension message (13) goes with
local received_bank

-- A bank's extension message (checked: M.ext_stride) written as the
-- sidecar of the bank last received (voices.set_ops). Returns that bank,
-- or nil and an error.
function M.sysex_bank_ext(msg, stride)
  if not received_bank then return nil, "no bank received for it" end
  local all, patch = {}, require "patch"
  for v = 1, voices.PerBank do
    local ops = patch.ops_from_ext(ext_read(msg + 7 + (v - 1) * 6 * stride, stride))
    if next(ops) then all[v] = ops end
  end
  local ok, err = voices.set_ops(banks, received_bank, all)
  trace.write("synth", "bank_ext bank=%d ok=%d", received_bank, ok and 1 or 0)
  if not ok then return nil, err end
  return received_bank
end

---------------------------------------------------------------------------
-- Voice banks (voices.lua, loaded by M.start), bank select and program
-- change, with the trace lines C++ wrote: the engine only gets the voice
-- (md_tg_voice_load).

-- Banks are numbered from 1 (the number their file name starts with) and
-- voices from 1 (1-32), as the performance files and the menus have them

function M.bank_valid(bank)
  return voices.is_valid(banks, bank)
end

-- The next loaded bank up or down from bank, wrapping around
function M.bank_next(bank, up)
  if bank < 1 or bank > voices.MaxBank then return 1 end
  return up and voices.next_up(banks, bank) or voices.next_down(banks, bank)
end

function M.bank_name(bank)
  if bank < 1 or bank > voices.MaxBank then return "" end
  return voices.bank_name(banks, bank)
end

-- A TG's voice bank: only a bank that is loaded. True, or nil and why
local function bank_select(tg, bank)
  trace.write("synth", "bank tg=%d bank=%d", tg, whole(bank))
  bank = clamp(whole(bank), 1, voices.MaxBank)
  local s = state(tg)
  if not s then return no_tg(tg) end
  if not voices.is_valid(banks, bank) then return nil, ("bank %d: not on the card"):format(bank) end
  s.bank = bank
  changed()
  return true
end

-- MIDI bank select (CC 0 and 32): MSB and LSB 0-127; bank MSB * 128 +
-- LSB + 1
local function bank_msb(tg, msb)
  local s = state(tg)
  if not s then return end
  trace.write("synth", "bank_msb tg=%d msb=%d", tg, whole(msb))
  s.bank_msb = clamp(whole(msb), 0, 127)
end

local function bank_lsb(tg, lsb)
  local s = state(tg)
  if not s then return end
  trace.write("synth", "bank_lsb tg=%d lsb=%d", tg, whole(lsb))
  bank_select(tg, lshift(s.bank_msb, 7) + clamp(whole(lsb), 0, 127) + 1)
end

-- A voice (1-32) of the TG's bank, or of a bank after it
local function voice_select(tg, voice, offset)
  local s = state(tg)
  if not s then return end
  s.voice = voice
  local bank = s.bank + (offset or 0)
  M.voice_load(tg, voices.get_voice(banks, bank, voice, voice_buf),
         voices.get_ext(banks, bank, voice, ext_buf))   -- (its sidecar's)
  local ops = voices.get_ops(banks, bank, voice)
  if ops then                           -- (its waves that no script has defined)
    local _, in_voice = require("patch").unknown_fields({ ops = ops })
    s.voice_kept = in_voice and { voice = in_voice }
  end
  -- the voice back out (midi.voice_dump_device), if the TG has a channel
  if auto_dump and type(s.channel) == "number" then
    local _, why = midi().send_voice(tg, dump_device, 0)
    if why == "no device" then
      log.warn("no MIDI device %s (midi.voice_dump_device)", dump_device)
    end
  end
  changed()
end

-- MIDI program change (0-127): with midi.expand_pc_across_banks, programs
-- 32..127 are the voices of the next three banks (the TG's bank stays)
local function program_change(tg, program)
  trace.write("synth", "program tg=%d pgm=%d", tg, whole(program))
  program = whole(program)
  local offset = 0
  if expand_pc then
    program = clamp(program, 0, 127)
    offset = rshift(program, 5)
    program = program % 32
  else
    program = clamp(program, 0, 31)
  end
  voice_select(tg, program + 1, offset)
end

M.bank_select, M.bank_msb, M.bank_lsb = bank_select, bank_msb, bank_lsb
M.program_change = program_change

-- A TG's voice: n (1-32) of its bank (a performance file's voice)
function M.voice_select(tg, n)
  if not tgs[tg] then return end
  trace.write("synth", "voice tg=%d voice=%d", tg, whole(n))
  voice_select(tg, clamp(whole(n), 1, voices.PerBank))
end

-- The name of voice n (1-32) of a bank, as the bank has it
function M.bank_voice_name(bank, n)
  return voices.voice_name(banks, bank, n)
end

-- Stores a TG's voice as it is now (edits and all) as voice n (1-32) of a
-- bank, and writes the bank's file, and its operators' extension into the
-- bank's sidecar (voices.store); the TG then has that bank and voice.
-- Returns true, or nil and an error.
function M.store_voice(tg, bank, n)
  M.settle(tg)
  local v = voice_of(tg)
  if not v then return no_tg(tg) end
  local ext, any = M.voice_ext(tg)
  local s = state(tg)
  local ops = any and require("patch").ops_from_ext(ext) or nil
  for _, e in ipairs(s.voice_kept and s.voice_kept.voice or {}) do
    if e.fields then                    -- (a wave no script has defined, for when one has)
      ops = ops or {}
      keep.merge({ e }, { ops = ops })
    end
  end
  local ok, err = voices.store(banks, bank, n, v, ops)
  trace.write("synth", "store_voice tg=%d bank=%d voice=%d ok=%d", tg, bank, n, ok and 1 or 0)
  if not ok then return nil, err end
  s.bank, s.voice = bank, n
  changed()
  return true
end

-- A bank bulk dump (4104 bytes, checked by M.sysex_kind) saved as a new
-- bank (voices.add). Returns its number, or nil and an error.
function M.sysex_bank_add(msg)
  local bank, err = voices.add(banks, ffi.string(msg + 6, voices.BankSize), "received")
  trace.write("synth", "bank_add bank=%d", bank or 0)
  received_bank = bank
  return bank, err
end

-- The master volume, 0-127 as the settings have it (sound.master_volume;
-- the engine squares it for loudness): set (kept to the range, fractions
-- allowed) and read (to the nearest step). M.VolumeStep: the menu's step,
-- and volume_up's and volume_down's (actions.lua).
M.VolumeStep = 8
local MasterVolume = config.row("sound.master_volume")      -- (its range: 0 to 1 for C++)
function M.set_master_volume(v)
  native.md_master_volume(clamp(v, MasterVolume.min, MasterVolume.max) / MasterVolume.max)
end
function M.master_volume()
  return math.floor((curves.setting("master_volume") or 0) + 0.5)
end

-- The output muted (actions.lua's mute), or not
function M.mute(on) native.md_mute_set(on and 1 or 0) end
function M.muted() return native.md_mute_get() == 1 end

-- Chunks the sound device filled with silence since the start (each a gap
-- heard: the audio took longer than its time)
function M.underruns() return native.md_audio_underruns() end

-- The start-up (main.lua), before the start-up performance: the master
-- volume and the effects (fx.start) from the settings, and each active
-- TG's voice (its default: the engine has applied every parameter's) and
-- compressor (as the settings may force it). A start-up performance that
-- does not load leaves this, which is the empty performance's state.
-- After a full reset the engine has what was set before it: every setting and
-- controller is put back at its default first.
local reset_tgs                 -- (below: M.Bindings first)
function M.boot(cfg)
  M.set_master_volume(cfg.sound.master_volume)
  require("fx").start(cfg)
  if (MINIDEXED_START or 1) > 1 then fault.call("synth: reset", reset_tgs) end
  for tg = 1, active do
    local s = tgs[tg]
    M.voice_select(tg, s.voice)
    set_compressor(tg, s["compressor.enabled"])
  end
end

-- (each held to its performance setting's range: synth.set has done so,
-- but MIDI, the menus and scripts call these too)
local Row = perf.by_path
local function held(v, path) return clamp(whole(v), Row[path].min, Row[path].max) end

-- (these three are kept for inactive TGs too: true, or nil and why for
-- a TG past md_tg_max)
local function no_such_tg(tg) return nil, ("TG%s: not a TG"):format(tostring(tg)) end

function M.note_limits(tg, low, high, shift)
  local s = tgs[tg]
  if not s then return no_such_tg(tg) end
  low, high, shift = held(low, "note_low"), held(high, "note_high"), held(shift, "note_shift")
  native.md_tg_note_limits(tg, low, high, shift)        -- (stored for inactive TGs too)
  s.note_low, s.note_high, s.note_shift = low, high, shift
  return true
end

-- The note filter (as the DX7II's odd/even notes, to share the notes of a
-- channel among TGs for more polyphony): the TG plays only the notes whose
-- number mod every is offset. every 1: all notes. Kept for inactive TGs
-- too (as the note limits).
function M.note_filter(tg, every, offset)
  local s = tgs[tg]
  if not s then return no_such_tg(tg) end
  every = held(every, "note_filter.every")
  offset = clamp(whole(offset), 0, every - 1)
  if s.note_every ~= every or s.note_offset ~= offset then
    trace.write("synth", "note_filter tg=%d every=%d offset=%d", tg, every, offset)
  end
  s.note_every, s.note_offset = every, offset
  return true
end

-- The velocity range: the TG plays only the note ons whose velocity (as
-- played, before the response curve) is from low to high, for velocity
-- layers and splits; every note off. Kept for inactive TGs too.
function M.velocity_range(tg, low, high)
  local s = tgs[tg]
  if not s then return no_such_tg(tg) end
  s.velocity_low, s.velocity_high = held(low, "velocity_low"), held(high, "velocity_high")
  return true
end

---------------------------------------------------------------------------
-- The TG settings by their path in a performance file (perf.tg_schema), in
-- the file's form: M.set, M.get, and performance.lua's load and save.
--
-- M.Bindings, in perf.tg_schema's order: { path, ..., set = fn(tg, value,
-- ...) (nil and why if it was not set), get = fn(tg, state) -> value, ... }. A setting with an engine
-- parameter of its name (core/tgparam.h) is bound to it; the others are
-- bound here (Special), and a binding of several settings sets them
-- together. A setting's range is perffile.lua's; the engine parameter's is
-- what the engine takes, and the setting's must be in it (checked here,
-- once).

for _, row in ipairs(perf.tg_schema) do
  local info = M.params[row[1]]
  if info then
    local lo, hi = row.min or 0, row.max or (row.choices and #row.choices - 1) or 1
    local def = perf.to_number(row, row[3])
    assert(info.min == lo and hi == info.max and def == info.default,
      ("perffile.lua: %s: range %s..%s, default %s; the engine's %d..%d, %d (core/tgparam.h)")
      :format(row[1], tostring(lo), tostring(hi), tostring(def), info.min, info.max, info.default))
  end
end

-- get: the state's values as they are (one key, the most used: no garbage)
local function kept(a, ...)
  if select("#", ...) == 0 then return function(_, s) return s[a] end end
  local keys = { a, ... }
  return function(_, s)
    local out = {}
    for i, key in ipairs(keys) do out[i] = s[key] end
    return unpack(out)
  end
end
-- M's setter by name, looked up when called (a script may wrap it)
local function call(name) return function(...) return M[name](...) end end
-- a setting of the engine's (in its numbers), as the file has it
local function engine(name)
  local row = perf.by_path[name]
  return { name, set = function(tg, v) setters[name](tg, perf.to_number(row, v)) end,
     get = function(_, s) return perf.from_number(row, s[name]) end }
end

-- A voice as text, "AB 01 ..." (its bytes as hex), and back
-- (voices.from_hex)
local text_buf = ffi.new("uint8_t[?]", voices.VoiceSize)
local function voice_text(tg)
  local v = voice_of(tg)
  if not v then return "" end
  return util.hex(v, voices.VoiceSize)
end

local Special = {
  { "bank", set = call "bank_select", get = kept "bank" },
  { "voice", set = call "voice_select", get = kept "voice" },
  { "channel", set = set_channel, get = kept "channel" },
  { "note_low", "note_high", "note_shift", set = call "note_limits",
    get = kept("note_low", "note_high", "note_shift") },
  { "note_filter.every", "note_filter.offset", set = call "note_filter",
    get = kept("note_every", "note_offset") },
  { "velocity_low", "velocity_high", set = call "velocity_range",
    get = kept("velocity_low", "velocity_high") },
  { "delay_ms", set = set_delay, get = kept "delay" },
  { "compressor.enabled", set = set_compressor,
    get = function(_, s) return s["compressor.enabled"] ~= 0 end },
  { "device", set = function(tg, v) midi().tg_device(tg, v) end,
    get = function(tg) return midi().tg_device_text(tg) end },
  { "voice_data",               -- (its byte 155 not used: ops_on is the operators on)
    set = function(tg, text)
    if text == "" or not state(tg) then return end
    local v = voices.from_hex(text, text_buf)
    if v then
      M.voice_load(tg, v)
    else
      fault.warn("performance", ("TG%d voice_data is not 156 hex bytes: ignored"):format(tg))
    end
    end,
    get = voice_text },
  -- the operators' extension (after voice_data: a voice load resets
  -- it), as patch.ops_from_ext has it: { [op] = { wave = , ... } }; none
  -- (empty): the voice's own (its bank's sidecar's, if any)
  { "ops",
    set = function(tg, ops)
    if not state(tg) or ops == nil or next(ops) == nil then return end
    local patch = require "patch"
    local ext, err = patch.ops_to_ext(ops)
    if not ext then
      fault.warn("performance", ("TG%d ops: %s: ignored"):format(tg, err))
      return
    end
    for op = 1, 6 do op_ext_set(tg, op, ext + (op - 1) * ExtSize) end
    end,
    get = function(tg)
    if not state(tg) then return {} end
    return require("patch").ops_from_ext((M.voice_ext(tg)))
    end },
  -- (after voice_data and ops: a voice load turns them all on)
  { "ops_on", set = function(tg, mask)
    local s = state(tg)
    if s and s.op_mask ~= mask then M.op_mask(tg, mask) end
    end, get = kept "op_mask" },
}
-- The responses (response.lua): one binding
do
  local Sources = response.Sources
  local b = {}
  for i, source in ipairs(Sources) do b[i] = "response." .. source end
  b.set = function(tg, ...)
    for i, source in ipairs(Sources) do
      local ok, err = response.set(tg, source, (select(i, ...)))
      if not ok then
        fault.warn("performance", ("TG%d response.%s: %s: linear"):format(tg, source, err))
        response.set(tg, source, "linear")
      end
    end
  end
  b.get = function(tg)
    local out = {}
    for i, source in ipairs(Sources) do out[i] = response.get(tg, source) end
    return unpack(out)
  end
  Special[#Special + 1] = b
end

M.Bindings = {}
local binding_of = {}           -- [path] = { binding, index }
do
  local special = {}
  for _, b in ipairs(Special) do special[b[1]] = b end
  for _, row in ipairs(perf.tg_schema) do
    local path = row[1]
    local b = special[path]
    if not b and not binding_of[path] then
      assert(M.params[path], "performance setting with no binding: " .. path)
      b = engine(path)
    end
    if b then
      M.Bindings[#M.Bindings + 1] = b
      for i, p in ipairs(b) do binding_of[p] = { b, i } end
    end
  end
end

function reset_tgs()
  for tg = 1, native.md_tg_max() do
    for _, b in ipairs(M.Bindings) do
      local values = {}
      for i, path in ipairs(b) do values[i] = perf.by_path[path][3] end
      b.set(tg, unpack(values, 1, #b))
    end
    tgs[tg].kept = nil
    if tg <= active then native.md_tg_reset_controllers(tg) end
  end
end

-- Sets a TG setting by its path, as a performance file has it ("voice",
-- 1-32; "channel", 1-16, "omni" or "off"; "portamento.mode", "full_time";
-- a number is kept to the setting's range). Returns true, or nil and why
-- (not a setting, not a value of it, a bank that is not on the card, or the TG
-- is not playing).
function M.set(tg, path, v)
  local e = binding_of[path]
  if not e then return nil, tostring(path) .. " is not a TG setting" end
  local value = perf.check(path, v)
  if value == nil then return nil, ("%s: %s is not a value of it"):format(path, tostring(v)) end
  local s = state(tg)
  if not s then return nil, ("TG%s is not playing"):format(tostring(tg)) end
  M.settle(tg, path)
  trace.write("synth", "tg_set tg=%d %s=%s", tg, path,
        type(value) == "table" and "{...}" or tostring(value))
  local b, i = e[1], e[2]
  if #b == 1 then                       -- (no garbage: CCs and modulation come here)
    local _, why = b.set(tg, value)
    if why then return nil, why end
    return true
  end
  local values = { b.get(tg, s) }
  values[i] = value
  local _, why = b.set(tg, unpack(values, 1, #b))
  if why then return nil, why end
  return true
end

-- A TG setting by its path, as a performance file has it; nil for a path
-- that is not one
function M.get(tg, path)
  local e, s = binding_of[path], tgs[tg]
  if not e or not s then return nil end
  return (select(e[2], e[1].get(tg, s)))
end

function M.prev_channel(tg)
  local s = tgs[tg]
  return s and s.prev_channel or Disabled
end

-- How many TGs play (the TG count setting: TGs 1 to this)
function M.tg_count() return native.md_tg_count() end

-- The MIDI channel of a TG (as M.get(tg, "channel"), but quicker)
function M.channel(tg)
  local s = tgs[tg]
  return s and s.channel or Disabled
end

-- The settings M.dump shows, in order: the bank, voice and channel, and
-- those that are engine parameters
M.Names = { "bank", "voice", "channel" }
for _, row in ipairs(perf.tg_schema) do
  if M.params[row[1]] then M.Names[#M.Names + 1] = row[1] end
end

-- The state, one line per TG, with a hash of each
-- TG's voice (its SysEx dump from the engine) and the engine's own state:
-- to compare two runs
function M.dump()
  local lines = {}
  for tg = 1, native.md_tg_max() do
    local s = tgs[tg]
    local v = {}
    for _, name in ipairs(M.Names) do v[#v + 1] = tostring(M.get(tg, name)) end
    M.voice_dump(tg, dump_buf)
    local h = 0                 -- exact in a double: h * 31 < 2^37
    for i = 0, voices.VoiceDumpSize - 1 do h = (h * 31 + dump_buf[i]) % 4294967296 end
    lines[#lines + 1] = string.format("tg%d %s limits %d %d %d msb %d prev %s voice %08x",
      tg, table.concat(v, " "), s.note_low, s.note_high,
      s.note_shift, s.bank_msb, s.prev_channel, h)
  end
  -- the engine's own state: what no parameter shows
  for tg = 1, native.md_tg_count() do
    native.test.md_test_engine(tg, engine_buf, 512)
    lines[#lines + 1] = ("engine tg%d %s"):format(tg, ffi.string(engine_buf))
  end
  native.test.md_test_engine(0, engine_buf, 512)
  lines[#lines + 1] = "engine " .. ffi.string(engine_buf)
  return lines
end

-- The state of a TG, for saving a performance (as M.tgs[tg])
function M.tg_state(tg) return tgs[tg] end

-- A TG's voices: how many sound (not yet silent), and how many have their
-- key down
local voice_down = ffi.new("unsigned[1]")
function M.voice_count(tg)
  local sounding = native.md_tg_voice_count(tg, voice_down, nil)
  return sounding, voice_down[0]
end

-- Voice i of a TG (1 up to md_tg_voices(tg)): { note (-1: not in use), down,
-- sustained, sounding, level (log2, 0 silent: 1 is 6 dB), gain and pitch
-- (semitones): its own (expression.lua) }, or nil
local voice_info = ffi.new("md_voice")
function M.voice_info(tg, i)
  if native.md_tg_voice_info(tg, i, voice_info) == 0 then return nil end
  local v = voice_info
  return { note = v.note, down = v.down ~= 0, sustained = v.sustained ~= 0,
     sounding = v.sounding ~= 0, level = v.level, gain = v.gain, pitch = v.pitch }
end

-- The settings this module applies at once when they change (config.set)
local on_change = config.on_change
-- (not midi.headerless_sysex_voices: read when the banks are listed, at
-- boot)
on_change({ "midi.expand_pc_across_banks", "midi.auto_voice_dump_on_pc", "midi.voice_dump_device",
      "sound.compressor" }, M.configure)
on_change("sound.master_volume", function(cfg) M.set_master_volume(cfg.sound.master_volume) end)

return M
