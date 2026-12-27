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
--                                its channel (off too). Its note limits, their
--                                fade and its shift apply; its note filter, velocity range
--                                and velocity response, which are of notes
--                                that come in, do not. Velocity 0: note_off
--   synth.note_off(tg, note)     the key up
--   synth.silence(tg)            every note of the TG cut at once
--   synth.layer_gain(tg, what, fn)   how loud the TG has each note (what "note") or each
--                                velocity as played ("velocity"): fn(0-127) -> 0 to 1,
--                                asked once for all; 0: not played. It multiplies what the
--                                TG's range and fade give (layers.lua has their curves).
--                                nil: none. The script's: it goes with it
--   each true, or nil and why
--
--   synth.synths()               the synths there are (cores.lua): { { name = "pad", label = "Pad" }, ... }
--   synth.synth(tg)              the one a TG plays, by name
--   synth.play_synth(tg, name)   the TG plays another from now on: with the voice it had there, if this
--                                performance has had one, else its first. Its notes end. The setting synth
--                                ("tg2.synth") does this too, where there is more than one
--
-- What a voice is, how it is read and changed, and the banks, are synthcore.lua's: it adds
-- its functions to this module (voice_get, voice_set, voice_name, bank_valid, ...), and each
-- synth core its own (the DX7's: dx7voice.lua). With more than one they are those of the synth
-- the TG plays (cores.lua); one that does not take a TG takes it last: bank_name(bank, tg).
--
-- What a TG's file has that is not understood (kept.lua; perffile.parse's lists), for
-- a save to put back:
--   synth.keep(tg, kept, voice_kept)   its settings', and its voice's, once they are
--                                set: a voice loaded after it ends the voice's
--   synth.kept(tg)               both

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local trace = require "trace"
local cores = require "cores"
local curves = require "curves"
local fault = require "fault"
local held = require "held"
local hooks = require "hooks"
local layers = require "layers"
local response = require "response"
local util = require "util"
local channels = require "channels"
local perf = require "perffile"
local config = require "config"
local targets = require "targets"
-- Fx, and midi through midi(), are required where used, as they require
-- this module.
local log = util.logger("synth")
local function midi() return require "midi" end   -- (midi requires this module)

local M = {}

-- synth.settle([tg [, name]]): the settings and voice parameters a
-- modulation route moves in steps (every TG's, a TG's or the one named) back as they
-- were set, until its next update: before they are read to be kept, stepped or
-- compared, or set (a value set that is the modulated one was not seen as a
-- change). modmatrix.lua's, once it is loaded (it requires this module).
function M.settle() end

local bor, lshift = bit.bor, bit.lshift

local Omni, Disabled = channels.Omni, channels.Disabled

-- [tg] = { bank (1-16384), bank_msb (as MIDI bank select sets it), voice
-- (1-32), channel, prev_channel, note_low, note_high, note_shift,
-- note_every, note_offset, velocity_low, velocity_high, the widths and curves of
-- their fades (note_fade, note_curve, velocity_fade, velocity_curve), delay
-- (ms), and each engine parameter
-- that is a setting by its name ("pitch_bend.range"), in the engine's
-- numbers }, for every TG (1 .. md_tg_max())
local tgs = {}
M.tgs = tgs
local active = 0                        -- md_tg_count(): the TGs that store
local expand_pc = true                  -- midi.expand_pc_across_banks
local auto_dump = false                 -- midi.auto_voice_dump_on_pc
local dump_device = "ttyS1"             -- midi.voice_dump_device
local engine_buf = ffi.new("char[512]")

local clamp = util.clamp
local core_voice                -- (below: cores.voice)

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
  note_fade = "note_fade.width", note_curve = "note_fade.curve",
  velocity_fade = "velocity_fade.width", velocity_curve = "velocity_fade.curve",
  delay = "delay_ms",
}

local init_state                -- (below: M.params first)

-- The settings synth.lua reads (again when they change: config.set)
function M.configure(cfg)
  expand_pc = cfg.midi.expand_pc_across_banks
  auto_dump = cfg.midi.auto_voice_dump_on_pc
  dump_device = cfg.midi.voice_dump_device
end

function M.start(cfg)
  M.configure(cfg)
  cores.start()
  init_state()
  core_voice.start(cfg)
end

---------------------------------------------------------------------------
-- The setters

-- The state of tg if it is active (C++'s setters ignore the others)
local function state(tg)
  if type(tg) ~= "number" or tg > active then return nil end
  return tgs[tg]
end

-- Why a TG is refused: nil and a sentence
local function no_tg(tg) return nil, ("TG%s: not an active TG"):format(tostring(tg)) end
-- Whether tg is a TG that plays: true, or nil and why
function M.is_tg(tg)
  if state(tg) then return true end
  return no_tg(tg)
end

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
  midi().tg_moved()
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
-- The voices: the cores' functions, put in M (cores.lua)

core_voice = cores.voice(M, { state = state, changed = changed, no_tg = no_tg, whole = whole })

function M.synths()
  local list = {}
  for i, c in ipairs(cores.list) do list[i] = { name = c.Name, label = c.Label } end
  return list
end
function M.synth(tg) return cores.of(tg).Name end

-- A TG's bank and voice on the synths it does not play now, for one it goes back to
local places = {}               -- [core] = { [tg] = { bank, voice, voice_kept } }
for _, c in ipairs(cores.list) do places[c] = {} end

function M.play_synth(tg, name)
  local c, s = cores.by[name], state(tg)
  if not c then return nil, ("no synth %s in this kernel"):format(tostring(name)) end
  if not s then return no_tg(tg) end
  local was = cores.of(tg)
  if c == was then return true end
  M.settle(tg)
  local place = { s.bank, s.voice, s.voice_kept }
  local ok, why = cores.put(tg, c)
  if not ok then return nil, why end
  places[was][tg] = place
  -- (what the file had for this one while another played is no more what plays)
  for _, e in ipairs(s.kept or {}) do
    if e.path[1] == "core" and type(e.raw) == "table" then
      e.raw = util.copy(e.raw)
      c.drop_kept(e.raw)
    end
  end
  local back = places[c][tg]
  if back and c.resume(tg) then s.bank, s.voice, s.voice_kept = back[1], back[2], back[3]
  else
    s.bank, s.voice_kept = 1, nil
    M.voice_drop(tg)
    M.voice_select(tg, 1)
  end
  M.display_changed()
  return true
end

-- The TG settings that only other synths have, and that are the engine's (the DX7's cutoff,
-- overdrive, ...): { [core] = { { name, its default } } }
local not_its_own = {}
for _, c in ipairs(cores.list) do
  not_its_own[c] = {}
  for name in pairs(cores.several and M.params or {}) do
    if perf.by_path[name] and not perf.schemas[c].by_path[name] then
      table.insert(not_its_own[c], { name, perf.to_number(name, perf.by_path[name][3]) })
    end
  end
end

-- As a performance is loaded: what was on the others is of the one before, and the voice comes next
function M.load_synth(tg, name)
  M.voice_drop(tg)
  for _, c in ipairs(cores.list) do
    places[c][tg] = nil
    if c ~= cores.of(tg) then c.forget(tg) end
  end
  local was = cores.of(tg)
  local ok, why = cores.put(tg, cores.by[name] or cores.first)
  if cores.of(tg) ~= was then was.forget(tg) end
  for _, x in ipairs(not_its_own[cores.of(tg)]) do M.param(tg, x[1], x[2]) end
  M.voice_drop(tg)                      -- (nor is what that one had)
  return ok, why
end

-- (see the top; the state's voice_kept is the core's to end, as it loads a voice)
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

---------------------------------------------------------------------------
-- Notes for one TG

local md_tg_keys, md_tg_keyup = native.md_tg_keys, native.md_tg_keyup
local one_key = ffi.new("int16_t[4]")
local function no_note(note) return nil, ("note %s: not 0-127"):format(tostring(note)) end
local function is_note(note) return type(note) == "number" and note >= 0 and note <= 127 end

-- (a script's keys are let go when it goes or fails: held.lua, midi.lua)
local function let_go(tg, _, note) M.note_off(tg, note) end
local function keep(tg, status, note, velocity)
  local owner = hooks.current
  if owner then held.keep(owner, let_go, tg, status, note, velocity) end
end

function M.note_off(tg, note)
  if not state(tg) then return no_tg(tg) end
  if not is_note(note) then return no_note(note) end
  md_tg_keyup(tg, note)
  keep(tg, 0x80, note, 0)
  return true
end

function M.note_on(tg, note, velocity)
  if not state(tg) then return no_tg(tg) end
  if not is_note(note) then return no_note(note) end
  velocity = clamp(whole(velocity), 0, 127)
  if velocity == 0 then return M.note_off(tg, note) end
  local gains = M.note_gains[tg]
  if gains and gains[note] == 0 then return true end    -- (as outside its limits)
  one_key[0], one_key[1], one_key[2] = tg, note, velocity
  one_key[3] = gains and gains[note] * 32767 + 0.5 or 32767
  md_tg_keys(one_key, 1, 0)
  keep(tg, 0x90, note, velocity)
  return true
end

function M.silence(tg)
  if not state(tg) then return no_tg(tg) end
  native.md_tg_control(tg, targets.Control.panic, 0)
  return true
end

---------------------------------------------------------------------------
-- Voice banks (the core's, listed by M.start), bank select and program
-- change, with the trace lines C++ wrote.

-- Banks and voices are numbered from 1, as the performance files and the menus
-- have them.

-- A TG's voice bank: only a bank that is loaded. True, or nil and why
local function bank_select(tg, bank)
  trace.write("synth", "bank tg=%d bank=%d", tg, whole(bank))
  bank = clamp(whole(bank), 1, cores.of(tg).MaxBank)
  local s = state(tg)
  if not s then return no_tg(tg) end
  if not M.bank_valid(bank, tg) then return nil, ("bank %d: not on the card"):format(bank) end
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
  M.load_bank_voice(tg, bank, voice)
  -- the voice back out (midi.voice_dump_device), if the TG has a channel
  if auto_dump and type(s.channel) == "number" then
    local _, why = midi().send_voice(tg, dump_device, 0)
    if why == "no device" then
      log.warn("no MIDI device %s (midi.voice_dump_device)", dump_device)
    end
  end
  changed()
end

-- MIDI program change (0-127): with midi.expand_pc_across_banks, programs past
-- a bank's (32..127, the DX7's) are the voices of the next banks (the TG's bank stays)
local function program_change(tg, program)
  trace.write("synth", "program tg=%d pgm=%d", tg, whole(program))
  program = whole(program)
  local offset = 0
  if expand_pc then
    program = clamp(program, 0, 127)
    offset = math.floor(program / cores.of(tg).PerBank)
    program = program % cores.of(tg).PerBank
  else
    program = clamp(program, 0, cores.of(tg).PerBank - 1)
  end
  voice_select(tg, program + 1, offset)
end

M.bank_select, M.bank_msb, M.bank_lsb = bank_select, bank_msb, bank_lsb
M.program_change = program_change

-- A TG's voice: n (1-32) of its bank (a performance file's voice)
function M.voice_select(tg, n)
  if not tgs[tg] then return end
  trace.write("synth", "voice tg=%d voice=%d", tg, whole(n))
  voice_select(tg, clamp(whole(n), 1, cores.of(tg).PerBank))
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
    core_voice.boot(tg, s)
  end
end

-- (each held to its performance setting's range: synth.set has done so,
-- but MIDI, the menus and scripts call these too)
local Row = perf.by_path
local function held(v, path) return clamp(whole(v), Row[path].min, Row[path].max) end

-- (these three are kept for inactive TGs too: true, or nil and why for
-- a TG past md_tg_max)
local function no_such_tg(tg) return nil, ("TG%s: not a TG"):format(tostring(tg)) end

-- How loud a TG has each note and each velocity: M.note_gains[tg] and
-- M.velocity_gains[tg], 128 gains from 0 to 1, for midi.lua; nil while neither a fade nor
-- a script's own (M.layer_gain) is there: the limits and the range alone say
M.note_gains, M.velocity_gains = {}, {}
local own_gains = { note = {}, velocity = {} }  -- [tg] = { gains, owner, replaced }

local function layer_gains(own, low, high, width, curve, row)
  own = own and own.gains
  if width == 0 and not own then return nil end
  return (layers.gains(function(v)
    return layers.range(v, low, high, width, curve, row.min, row.max) * (own and own[v] or 1)
  end))
end

-- (the engine has the limits, for the keys scripts play: as wide as the fade)
local function layer_notes(tg, s)
  local gains = layer_gains(own_gains.note[tg], s.note_low, s.note_high, s.note_fade, s.note_curve,
                            Row.note_low)
  local low, high = s.note_low, s.note_high
  if gains then
    low, high = 0, 127
    while low < 127 and gains[low] == 0 do low = low + 1 end
    while high > 0 and gains[high] == 0 do high = high - 1 end
  end
  M.note_gains[tg] = gains
  native.md_tg_note_limits(tg, low, high, s.note_shift)         -- (stored for inactive TGs too)
end

local function layer_velocities(tg, s)
  M.velocity_gains[tg] = layer_gains(own_gains.velocity[tg], s.velocity_low, s.velocity_high,
                                     s.velocity_fade, s.velocity_curve, Row.velocity_low)
end

local LayerOf = { note = layer_notes, velocity = layer_velocities }

function M.layer_gain(tg, what, fn)
  local s, own = tgs[tg], own_gains[what]
  if not s then return no_such_tg(tg) end
  if not own then return nil, ("%s: not note or velocity"):format(tostring(what)) end
  local owner = hooks.owner_now()
  local entry = util.unstack(own[tg], owner)
  if fn then
    local gains, why = layers.gains(fn)
    if why then return nil, ("synth.layer_gain: TG%d: %s"):format(tg, why) end
    entry = { gains = gains, owner = owner, replaced = entry }
  end
  own[tg] = entry
  LayerOf[what](tg, s)
  return true
end

hooks.on_release("synth layers", function(owner)
  for what, own in pairs(own_gains) do
    for tg, entry in pairs(own) do
      own[tg] = util.unstack(entry, owner)
      if own[tg] ~= entry then LayerOf[what](tg, tgs[tg]) end
    end
  end
end)

function M.note_limits(tg, low, high, shift)
  local s = tgs[tg]
  if not s then return no_such_tg(tg) end
  s.note_low, s.note_high = held(low, "note_low"), held(high, "note_high")
  s.note_shift = held(shift, "note_shift")
  layer_notes(tg, s)
  return true
end

-- The widths and curves of the fades of the note limits and of the velocity range
-- (layers.lua). Kept for inactive TGs too.
function M.note_fade(tg, width, curve)
  local s = tgs[tg]
  if not s then return no_such_tg(tg) end
  s.note_fade, s.note_curve = held(width, "note_fade.width"), curve
  layer_notes(tg, s)
  return true
end

function M.velocity_fade(tg, width, curve)
  local s = tgs[tg]
  if not s then return no_such_tg(tg) end
  s.velocity_fade, s.velocity_curve = held(width, "velocity_fade.width"), curve
  layer_velocities(tg, s)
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
  layer_velocities(tg, s)
  return true
end

---------------------------------------------------------------------------
-- The TG settings by their path in a performance file (perf.tg_schema), in
-- the file's form: M.set, M.get, and performance.lua's load and save.
--
-- M.bindings(tg), in the order of the schema of its synth: { path, ..., set = fn(tg, value,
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

local Special = {
  { "synth", set = call "play_synth", get = function(tg) return cores.of(tg).Name end },
  { "bank", set = call "bank_select", get = kept "bank" },
  { "voice", set = call "voice_select", get = kept "voice" },
  { "channel", set = set_channel, get = kept "channel" },
  { "note_low", "note_high", "note_shift", set = call "note_limits",
    get = kept("note_low", "note_high", "note_shift") },
  { "note_filter.every", "note_filter.offset", set = call "note_filter",
    get = kept("note_every", "note_offset") },
  { "velocity_low", "velocity_high", set = call "velocity_range",
    get = kept("velocity_low", "velocity_high") },
  { "note_fade.width", "note_fade.curve", set = call "note_fade", get = kept("note_fade", "note_curve") },
  { "velocity_fade.width", "velocity_fade.curve", set = call "velocity_fade",
    get = kept("velocity_fade", "velocity_curve") },
  { "delay_ms", set = set_delay, get = kept "delay" },
  { "device", set = function(tg, v) midi().tg_device(tg, v) end,
    get = function(tg) return midi().tg_device_text(tg) end },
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

local bindings = {}             -- [core] = its list
local binding_of = {}           -- [core] = { [path] = { binding, index } }
do
  local host = {}
  for _, b in ipairs(Special) do host[b[1]] = b end
  for _, core in ipairs(cores.list) do
    local special, list, of = setmetatable({}, { __index = host }), {}, {}
    for _, b in ipairs(core_voice.bindings) do if b.core == core then special[b[1]] = b end end
    for _, row in ipairs(perf.schemas[core]) do
      local path = row[1]
      local b = special[path]
      if not b and not of[path] then
        assert(M.params[path], "performance setting with no binding: " .. path)
        b = engine(path)
        host[path] = b
      end
      if b then
        list[#list + 1] = b
        for i, p in ipairs(b) do of[p] = { b, i } end
      end
    end
    bindings[core], binding_of[core] = list, of
  end
end
function M.bindings(tg) return bindings[cores.of(tg)] end

function reset_tgs()
  for tg = 1, native.md_tg_max() do
    for _, b in ipairs(M.bindings(tg)) do
      local values = {}
      for i, path in ipairs(b) do values[i] = perf.row(tg, path)[3] end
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
  local core = cores.of(tg)
  local e = binding_of[core][path]
  if not e then
    if not perf.by_path[path] then return nil, tostring(path) .. " is not a TG setting" end
    return nil, ("TG%s plays %s, which has no %s"):format(tostring(tg), core.Label, path)
  end
  local value = perf.check(perf.row(tg, path), v)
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
  local e, s = binding_of[cores.of(tg)][path], tgs[tg]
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
    lines[#lines + 1] = string.format("tg%d %s limits %d %d %d msb %d prev %s voice %08x",
      tg, table.concat(v, " "), s.note_low, s.note_high,
      s.note_shift, s.bank_msb, s.prev_channel, M.voice_hash(tg))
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
on_change({ "midi.expand_pc_across_banks", "midi.auto_voice_dump_on_pc", "midi.voice_dump_device" }, M.configure)
on_change("sound.master_volume", function(cfg) M.set_master_volume(cfg.sound.master_volume) end)

return M
