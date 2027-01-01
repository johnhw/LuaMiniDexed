-- synth.lua: the state of the tone generators (TGs), the voice banks,
-- bank select and program change.
--
-- Scripts set and read a TG's settings with M.set(tg, path, value) and
-- M.get(tg, path): by their path in a performance file ("volume",
-- "pitch_bend.range"), in the file's form (TGs from 1; voice 1-32; channel
-- 1-16, "omni" or "off"; portamento.mode "full_time"; switches true and
-- false). M.set gives true, or nil and why (not a setting, not a value of it, a bank
-- that is not on the card, or the TG is not playing); a number is kept to the setting's
-- range. M.get gives nil for a path that is not one of the TG's synth.
-- M.set_all(tg, values) sets them all (below).
--
-- They are kept here alone, as they are set: M.tg_state(tg) (M.tgs[tg]) has each by its
-- path. What setting one does is in Set, or for some that work together in Apply (below).
--
-- Underneath, M.param(tg, name, value) sets one of the engine's
-- parameters (core/tgparam.h: named as the settings, plus the controllers
-- "expression" and "pitch_bend") in the engine's numbers (0/1 for a
-- switch, 0-based for a choice), as MIDI and SysEx do: md_tg_param clamps,
-- traces and applies it, and the state keeps the setting's value (an
-- inactive TG's is not kept). M.setter(name) is that function for one
-- parameter, for the hot paths.
--
-- For scripts that play a TG or change its voice themselves (a voice
-- allocator, a morph):
--   synth.note_on(tg, note, velocity)   a key down on this TG alone, whatever
--                                its channel (off too). Its note limits, their
--                                fade, its note filter and its shift apply; its velocity range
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
--   synth.sound(tg)              what a TG plays, as a value: its synth, that one's own settings of the TG, its
--                                bank and voice number, and the voice itself, edits and all (nil and why: it
--                                does not play)
--   synth.set_sound(tg, x)       the TG plays that from now on: true, or nil and why (there is no
--                                memory for its synth), and it is as it was. For an undo, a copy to another TG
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
local display = require "display"
local fault = require "fault"
local held = require "held"
local hooks = require "hooks"
local layers = require "layers"
local response = require "response"
local util = require "util"
local channels = require "channels"
local perf = require "perffile"
local config = require "config"
local tuning = require "tuning"
-- Fx, and midi through midi(), are required where used, as they require
-- this module.
local log = util.logger("synth")
local function midi() return require "midi" end   -- (midi requires this module)

local M = {}

-- The engine's performance controls (CTG::TControl): [name] = its id for md_tg_control
M.Control = {}
do
  local i = 0
  while true do
    local name = native.md_tg_control_name(i)
    if name == nil then break end
    M.Control[ffi.string(name)] = i
    i = i + 1
  end
end
-- Those that hold notes
M.Pedals = { "sustain", "sostenuto", "hold" }

function M.settle() end         -- (does nothing: lua-1.6's scripts may call it. What a route moves is not in the settings)

local bor, lshift = bit.bor, bit.lshift

local Omni, Disabled = channels.Omni, channels.Disabled

-- [tg] = every setting by its path in a performance file, as a file has it (every synth's, whichever
-- it plays; but for synth and the voice, which cores.lua and that synth keep); and bank_msb (as MIDI
-- bank select sets it), prev_channel (before omni), kept and voice_kept (M.keep). For every TG
-- (1 .. md_tg_max())
local tgs = {}
M.tgs = tgs
-- [tg] = the same as they are heard: with what a route of the matrix has moved for now
-- (M.move) over them. What a setting does is done with these
local heard = {}
M.heard = heard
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

local init_state, force_compressor      -- (below: M.params first)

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
  force_compressor(cfg)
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
-- id, min, max, default (the first synth's), setting }. A setting is kept in tgs[tg], under its name (delay's,
-- in hundredths of a ms, is delay_ms); a controller (expression, pitch_bend) is not.
M.params = {}
local setters = {}              -- [name] = fn(tg, value)
do
  local info = ffi.new("md_param_info")
  local set = native.md_tg_param
  local id = 0
  while native.md_tg_param_info(1, id, info) ~= 0 do
    local p, name = id, ffi.string(info.name)
    local lo, hi = info.min, info.max
    local path = name == "delay" and "delay_ms" or name
    local row = perf.by_path[path]      -- (nil: of the filter or compressor, and no synth here has it)
    local def = { id = p, min = lo, max = hi, default = info.def, setting = info.setting ~= 0 and row ~= nil }
    M.params[name] = def
    if def.setting then
      local number = row[2] == "number"
      setters[name] = function(tg, v)
        v = whole(v)
        set(tg, p, v)
        local s = state(tg)
        if s then
          v = clamp(v, lo, hi)
          if number then s[path] = v
          elseif path == "delay_ms" then s[path] = v / 100
          else s[path] = perf.from_number(row, v) end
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
    local s = { bank_msb = 0, prev_channel = perf.by_path.channel[3] }
    for _, row in ipairs(perf.tg_schema) do
      local path = row[1]
      if path == "bank" or path == "voice" or path ~= "synth" and not perf.VoicePaths[path] then s[path] = row[3] end
    end
    tgs[tg], heard[tg] = s, setmetatable({}, { __index = s })
  end
end

-- The setter of an engine parameter: fn(tg, value)
function M.setter(name)
  return assert(setters[name], "no engine parameter " .. tostring(name))
end

-- A TG's compressor (tone.lua): as the settings force it (sound.compressor), if they do; the state
-- keeps the TG's own (a performance's, saved with it)
local forced_compressor = nil           -- (nil, or forced on or off)
local function set_compressor(tg, on)
  local v = on
  if forced_compressor ~= nil then v = forced_compressor end
  native.md_tg_param(tg, M.params["compressor.enabled"].id, v and 1 or 0)
  local s = state(tg)
  if s then
    s["compressor.enabled"] = on
    changed()
  end
end
function force_compressor(cfg)
  local was = forced_compressor
  forced_compressor = cfg.sound.compressor
  if was ~= forced_compressor then      -- each TG's again, or forced
    for tg, s in pairs(tgs) do set_compressor(tg, s["compressor.enabled"]) end
  end
end
config.on_change("sound.compressor", force_compressor)

-- An engine parameter, in the engine's numbers
function M.param(tg, name, v)
  setters[name](tg, v)
end

-- The TG's MIDI channel (channels.lua's values: 1-16, omni, off; others
-- are ignored): going to omni remembers the channel for omni off
local ValidChannel = {}
for _, ch in ipairs(channels.All) do ValidChannel[ch] = true end

-- A TG that changes channel, or the devices it hears: its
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
  for _, name in ipairs(M.Pedals) do native.md_tg_control(tg, M.Control[name], 0) end
end
function M.release_notes(tg)
  if not state(tg) then return end
  local held = holding(tg)              -- (a release tail is not: it is not cut)
  if held or held_pedals[0] ~= 0 then M.release_pedals(tg) end
  if held then native.md_tg_control(tg, M.Control.notes_off, 0) end
  midi().tg_moved()
end

local function set_channel(tg, ch)
  if not ValidChannel[ch] then return end
  local s = state(tg)
  if s and s.channel ~= ch then M.release_notes(tg) end
  native.md_tg_midi_channel(tg, channels.engine(ch))
  if s then
    if ch == Omni and s.channel ~= Omni then s.prev_channel = s.channel end
    s.channel = ch
    midi().devices_changed()
    changed()
  end
end

-- The devices a TG hears ("umidi1,ttyS1"; "" or "any": all): M.devices[tg], for midi.lua
M.devices = {}                  -- [tg] = { [device name] = true }, or nil (any device)
local function set_devices(tg, text)
  local s = tgs[tg]
  if text == "any" then text = "" end
  if s.device ~= text then M.release_notes(tg) end
  s.device = text
  local names
  for name in text:gmatch("[^,%s]+") do
    names = names or {}
    names[name] = true
  end
  M.devices[tg] = text ~= "" and (names or {}) or nil
  midi().devices_changed()
end

---------------------------------------------------------------------------
-- The voices: the cores' functions, put in M (cores.lua)

core_voice = cores.voice(M, { state = state, changed = changed, no_tg = no_tg, whole = whole, synth = M,
  say = function(...) require("menu").progress(...) end,
  failed = function(title)
    -- (a name, not a reason: shortly.lua is to leave it alone)
    require("menu").message("", "Not loaded", title:sub(1, require("display").columns() - 1), 4000, true)
  end,
  params = config.current and config.current.synth.params })

function M.synths()
  local list = {}
  for i, c in ipairs(cores.list) do list[i] = { name = c.Name, label = c.Label } end
  return list
end
function M.synth(tg) return cores.of(tg).Name end

-- [tg][core] = the TG's sound on a synth that it has had in this performance and does not play now.
-- (Its filter and compressor, tone.lua's, are the TG's, as its volume is: the next one has them)
local sounds = {}

function M.sound(tg)
  local s, core = state(tg), cores.of(tg)
  if not s then return no_tg(tg) end
  local own = {}
  for path in pairs(perf.schemas[core].mine) do
    if not perf.VoicePaths[path] then own[path] = M.get(tg, path) end
  end
  return { synth = core.Name, own = own, bank = s.bank, voice = s.voice, copy = M.voice_copy(tg), kept = util.copy(s.kept) }
end

-- (on the synth it plays, which is x's; back: it comes back to it, with the filter and
-- compressor that the TG has now)
local function put_sound(tg, x, back)
  local s, rows = tgs[tg], perf.schemas[cores.of(tg)].by_path
  for path, v in pairs(x.own) do
    if not (back and rows[path].tone) and not util.same(M.get(tg, path), v) then M.set(tg, path, v) end
  end
  s.bank, s.voice = x.bank, x.voice
  M.voice_paste(tg, x.copy)
end

function M.set_sound(tg, x)
  local ok, why = M.play_synth(tg, x.synth)
  if not ok then return nil, why end
  put_sound(tg, x)
  tgs[tg].kept = util.copy(x.kept)
  return true
end

-- What path is on a TG of core c when nobody has said; of a core without it, the first's: the state is as the last left it
local function default_of(c, path)
  local row = perf.schemas[c].by_path[path] or perf.schemas[cores.first].by_path[path]
  return row and row[3]
end

function M.play_synth(tg, name)
  local c, s = cores.by[name], state(tg)
  if not c then return nil, ("no synth %s in this kernel"):format(tostring(name)) end
  if not s then return no_tg(tg) end
  local was = cores.of(tg)
  if c == was then return true end
  local x = M.sound(tg)
  local ok, why = cores.put(tg, c)
  if not ok then
    put_sound(tg, x)
    return nil, why
  end
  -- (the filter and the compressor go with the TG; but what the two synths begin with otherwise, the compressor's
  -- switch, is the new one's if nobody has changed it)
  for _, row in ipairs(perf.schemas[c]) do
    local path, before = row[1], default_of(was, row[1])
    if row.tone and before ~= nil and row[3] ~= before and s[path] == before then M.set(tg, path, row[3]) end
  end
  sounds[tg] = sounds[tg] or {}
  sounds[tg][was] = x
  -- (what the file had for this one while another played is no more what plays)
  for _, e in ipairs(s.kept or {}) do
    if e.path[1] == "core" and type(e.raw) == "table" then
      e.raw = util.copy(e.raw)
      c.drop_kept(e.raw)
    end
  end
  if sounds[tg][c] then put_sound(tg, sounds[tg][c], true)
  else
    s.bank, s.voice_kept = 1, nil
    M.voice_drop(tg)
    M.voice_select(tg, 1)
  end
  M.display_changed()
  return true
end

-- As a performance is loaded: what was on the others is of the one before, their settings are at their
-- defaults, and the voice comes next
function M.load_synth(tg, name)
  sounds[tg] = nil
  local ok, why = cores.put(tg, cores.by[name] or cores.first)
  local own = perf.schemas[cores.of(tg)].by_path
  for path in pairs(tgs[tg]) do
    local row = perf.by_path[path]
    if row and not own[path] then
      if path == "compressor.enabled" then set_compressor(tg, row[3])
      elseif M.params[path] then M.param(tg, path, perf.to_number(row, row[3])) else tgs[tg][path] = row[3] end
    end
  end
  M.voice_drop(tg)                      -- (nor is what was there to be heard)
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
  if gains and gains[note] == 0 then return true end    -- (outside its limits, or filtered out)
  one_key[0], one_key[1], one_key[2] = tg, note, velocity
  one_key[3] = gains and gains[note] * 32767 + 0.5 or 32767
  md_tg_keys(one_key, 1, 0)
  keep(tg, 0x90, note, velocity)
  return true
end

function M.silence(tg)
  if not state(tg) then return no_tg(tg) end
  native.md_tg_control(tg, M.Control.panic, 0)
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
  s.bank, heard[tg].bank = bank, nil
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
  local bank = heard[tg].bank + (offset or 0)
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

-- The output's fade (a performance load's): set_fade moves it to target (0 to 1) over ms; faded() is true
-- while it is below 1 or on its way down. notes: the TGs fade, and what the effects make of them rings on; back
-- to 1 they go both. fade_over(): the one that was asked for last has come to 0. (md_fade_get is the gain that the last chunk ended at: with no
-- chunk since a fade out was asked for, it is still 1, and a load that went by it alone left the output
-- silent)
local fade_target, of_notes = 1, false
function M.set_fade(target, ms, notes)
  fade_target = target
  if target >= 1 then
    native.md_fade_set(1, ms)
    if of_notes or native.md_notes_fade_get() < 1 then native.md_notes_fade_set(1, ms) end
    of_notes = false
    return
  end
  of_notes = notes and true or false
  if of_notes then native.md_notes_fade_set(target, ms) else native.md_fade_set(target, ms) end
end
function M.faded() return fade_target < 1 or native.md_fade_get() < 1 or native.md_notes_fade_get() < 1 end
function M.fade_over() return (of_notes and native.md_notes_fade_get or native.md_fade_get)() <= 0 end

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
function M.boot(cfg)
  M.set_master_volume(cfg.sound.master_volume)
  require("fx").start(cfg)
  if native.restarted then
    for tg = 1, native.md_tg_max() do
      M.set_all(tg, {})
      tgs[tg].kept = nil
      if tg <= active then native.md_tg_reset_controllers(tg) end
    end
  end
  for tg = 1, active do
    local s = tgs[tg]
    M.voice_select(tg, s.voice)
    if perf.schemas[cores.of(tg)].by_path["compressor.enabled"] then set_compressor(tg, s["compressor.enabled"]) end
    core_voice.boot(tg, s)
  end
end

-- How loud a TG has each note and each velocity: M.note_gains[tg] and
-- M.velocity_gains[tg], 128 gains from 0 (not played) to 1, for midi.lua: its limits or range
-- with their fades, a script's own (M.layer_gain), and the note filter. nil: all are 1
M.note_gains, M.velocity_gains = {}, {}
local own_gains = { note = {}, velocity = {} }  -- [tg] = { gains, owner, replaced }

local Row = perf.by_path

local function layer_gains(own, low, high, width, curve, row, every, offset)
  own = own and own.gains
  return (layers.gains(function(v)
    if v < row.min then return 1 end            -- (velocity 0: a key up)
    if every and v % every ~= offset then return 0 end
    return layers.range(v, low, high, width, curve, row.min, row.max) * (own and own[v] or 1)
  end))
end

-- What some of the settings do together, once they are set or moved: Apply[Group[path]](tg, heard[tg])
local Apply = {}
local Group = {
  note_low = "note", note_high = "note", note_shift = "shift",
  ["note_fade.width"] = "note", ["note_fade.curve"] = "note",
  velocity_low = "velocity", velocity_high = "velocity",
  ["velocity_fade.width"] = "velocity", ["velocity_fade.curve"] = "velocity",
  ["note_filter.every"] = "note", ["note_filter.offset"] = "note",
}

-- The note limits and their fade; and the note filter (as the DX7II's odd/even notes,
-- to share the notes of a channel among TGs for more polyphony): the TG plays only the notes
-- whose number mod every is offset. every 1: all notes
function Apply.note(tg, s)
  local set, every = tgs[tg], s["note_filter.every"]
  set["note_filter.offset"] = math.min(set["note_filter.offset"], set["note_filter.every"] - 1)
  M.note_gains[tg] = layer_gains(own_gains.note[tg], s.note_low, s.note_high, s["note_fade.width"], s["note_fade.curve"],
                                 Row.note_low, every, math.min(s["note_filter.offset"], every - 1))
end

-- (the engine's note limits are for the browser's, which has not the above)
function Apply.shift(tg, s) native.md_tg_note_limits(tg, 0, 127, s.note_shift) end

-- The velocity range: the TG plays only the note ons whose velocity (as
-- played, before the response curve) is from low to high, for velocity
-- layers and splits; every note off
function Apply.velocity(tg, s)
  M.velocity_gains[tg] = layer_gains(own_gains.velocity[tg], s.velocity_low, s.velocity_high,
                                     s["velocity_fade.width"], s["velocity_fade.curve"], Row.velocity_low)
end

function M.layer_gain(tg, what, fn)
  local s, own = tgs[tg], own_gains[what]
  if not s then return nil, ("TG%s: not a TG"):format(tostring(tg)) end
  if not own then return nil, ("%s: not note or velocity"):format(tostring(what)) end
  local owner = hooks.owner_now()
  local entry = util.unstack(own[tg], owner)
  if fn then
    local gains, why = layers.gains(fn)
    if why then return nil, ("synth.layer_gain: TG%d: %s"):format(tg, why) end
    entry = { gains = gains, owner = owner, replaced = entry }
  end
  own[tg] = entry
  Apply[what](tg, heard[tg])
  return true
end

hooks.on_release("synth layers", function(owner)
  for what, own in pairs(own_gains) do
    for tg, entry in pairs(own) do
      own[tg] = util.unstack(entry, owner)
      if own[tg] ~= entry then Apply[what](tg, heard[tg]) end
    end
  end
end)

---------------------------------------------------------------------------
-- The TG settings by their path in a performance file (perf.tg_schema), in
-- the file's form: M.set, M.get, and performance.lua's load and save.
--
-- What setting one does: Set[path] = fn(tg, value, path), which keeps it itself and gives
-- nil and why if it was not set; else it is kept, and Apply[Group[path]] run. The
-- TG's synth comes first, with its own (cores.lua: settings[path] = { set =, get = }, or
-- { apply = }).
-- A setting's range is perffile.lua's; the engine parameter's is
-- what the engine takes, and the setting's must be in it (checked here,
-- once).

do
  local info = ffi.new("md_param_info")
  for i, core in ipairs(cores.list) do
    for _, row in ipairs(perf.schemas[core]) do
      local p = M.params[row[1]]
      if p then
        native.md_tg_param_info(i, p.id, info)
        local lo, hi = row.min or 0, row.max or (row.choices and #row.choices - 1) or 1
        local def = perf.to_number(row, row[3])
        assert(info.min == lo and hi == info.max and def == info.def,
          ("%s: %s: range %s..%s, default %s; the engine's %d..%d, %d (core/tgparam.h; the core's GetTGDefault)")
          :format(core.Name, row[1], tostring(lo), tostring(hi), tostring(def), info.min, info.max, info.def))
      end
    end
  end
end

-- The TG's own tuning (tuning.lua): one whose file cannot be read stays as it is in the file, and is said (why, in
-- the Problems)
M.TuningMs = 4000
local function set_tuning(tg, text)
  tgs[tg].tuning = text
  local ok, why = tuning.set_own(tg, text)
  if ok then return end
  fault.warn("performance", ("TG%d: %s: the setting tuning.scale is used"):format(tg, why))
  display.message("TG" .. tg, "Bad scale", (text:gsub("%.scl", "")), M.TuningMs, true)
end

local Set = {                   -- (M's are looked up when called: a script may wrap them)
  synth = function(tg, v) return M.play_synth(tg, v) end,
  bank = function(tg, v) return M.bank_select(tg, v) end,
  voice = function(tg, v) M.voice_select(tg, v) end,
  channel = set_channel,
  device = set_devices,
  tuning = set_tuning,
  delay_ms = function(tg, v) setters.delay(tg, v * 100) end,
  ["compressor.enabled"] = set_compressor,
}
assert(Row.delay_ms.max * 100 == M.params.delay.max, "perffile.lua: delay_ms: its max is not the engine's (core/tgparam.h)")
for name, set in pairs(setters) do
  local row = Row[name]
  if row and not Set[name] then Set[name] = function(tg, v) set(tg, perf.to_number(row, v)) end end
end
for _, source in ipairs(response.Sources) do
  Set["response." .. source] = function(tg, v, path)
    local ok, err = response.apply(tg, source, v)
    if not ok then
      fault.warn("performance", ("TG%d response.%s: %s: linear"):format(tg, source, err))
      v = "linear"
      response.apply(tg, source, v)
    end
    tgs[tg][path] = response.copy(v)
  end
end

for _, core in ipairs(cores.list) do
  for _, row in ipairs(perf.schemas[core]) do
    local path = row[1]
    assert(core.settings[path] or Set[path] or Group[path], "performance setting that nothing sets: " .. path)
  end
end

local function change(tg, path, v)
  local own = cores.of(tg).settings[path]
  local set = own and own.set or Set[path]
  if set then return set(tg, v, path) end
  tgs[tg][path], heard[tg][path] = v, nil
  if own then
    own.apply(tg)
    changed()
  else Apply[Group[path]](tg, heard[tg]) end
end

-- A setting that no curve can move (targets.lua) moved for now: heard, and seen by no getter, menu or
-- file; v nil: as it is set again. Setting it ends that too: what goes on moving it moves it again.
-- And as it is heard now
function M.move(tg, path, v)
  heard[tg][path] = v
  local own = cores.of(tg).settings[path]
  local apply = own and own.apply or Apply[Group[path]]
  if apply then apply(tg, heard[tg]) end        -- (bank: asked for when a voice is)
end
function M.applied(tg, path) return heard[tg][path] end

-- All of a TG's settings: values as perffile.parse has a TG, a setting that is not there at its
-- default. In the order of its synth's schema, those that work together at once. One that is not
-- set is told, and the rest go on: refused(path, why), if given
function M.set_all(tg, values, refused)
  local s, schema = tgs[tg], perf.schemas[cores.of(tg)]
  local function value(row)
    local v = perf.lookup(values, row[1])
    if v == nil then return row[3] end
    return v
  end
  for _, row in ipairs(schema) do
    if Group[row[1]] then s[row[1]], heard[tg][row[1]] = value(row), nil end
  end
  local done = {}
  for _, row in ipairs(schema) do
    local path = row[1]
    local group = Group[path]
    if not group or not done[group] then
      if group then done[group] = true end
      local _, _, why = fault.call("synth: " .. path, change, tg, path, value(row))
      if why and refused then refused(path, why) end
    end
  end
end

function M.set(tg, path, v)
  local core = cores.of(tg)
  local row = perf.schemas[core].by_path[path]
  if not row then
    if not perf.by_path[path] then return nil, tostring(path) .. " is not a TG setting" end
    return nil, ("TG%s plays %s, which has no %s"):format(tostring(tg), core.Label, path)
  end
  local value = perf.check(row, v)
  if value == nil then return nil, ("%s: %s is not a value of it"):format(path, tostring(v)) end
  if not state(tg) then return nil, ("TG%s is not playing"):format(tostring(tg)) end
  trace.write("synth", "tg_set tg=%d %s=%s", tg, path,
        type(value) == "table" and "{...}" or tostring(value))
  local _, why = change(tg, path, value)
  if why then return nil, why end
  return true
end

function M.get(tg, path)
  local core, s = cores.of(tg), tgs[tg]
  if not s or not perf.schemas[core].by_path[path] then return nil end
  if path == "synth" then return core.Name end
  local own = core.settings[path]
  if own and own.get then return own.get(tg) end
  local v = s[path]
  if type(v) == "table" then return response.copy(v) end
  return v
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
