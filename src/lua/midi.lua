-- midi.lua: MIDI handling: the TX816 and master volume SysEx, the
-- performance select channel, the CC map (midi.cc: a TG's settings, an
-- effect's, MIDI buttons), the per-TG channel messages and voice SysEx, for
-- every device. Every transport arrives as messages: C++ joins the packets
-- of a USB SysEx and parses the byte streams of serial and UDP MIDI
-- (CMIDIParser, as MIDI 1.0 says). The PC keyboard arrives as raw key
-- reports, which pckeyboard.lua turns into notes. Channels are 1-16 here
-- and in the hooks (channels.lua).
--
-- MIDI thru stays in C++ (it runs as the message arrives, in the IRQ for
-- USB); its routes (config.platform.ThruRoutes) are set here (midi.set_thru: from the settings, the
-- menu or a performance). The PC keyboard's notes go back through C++
-- (md_midi_inject), for its trace and thru, and so come back here.
--   midi.configure(cfg)            settings from minidexed.lua (config.lua)
--   midi.latency                   note latency statistics, see below
--   midi.send(device, data, n [, cable])   send a message (hook midi.out):
--                                  true, or nil and why ("dropped", "no device")
--   midi.play(status, d1, d2 [, delay_ms])   handle a message as if
--                                  received, without the hooks (for scripts
--                                  that make notes): its bytes, as MIDI has
--                                  them (channel 1's note on is 0x90)
--   midi.note_on(ch, note, velocity [, delay_ms]), midi.note_off(ch, note
--                                  [, delay_ms]), midi.control(ch, cc,
--                                  value)   the same, the channel 1-16, a velocity or value
--                                  held to 0-127: true, or nil and why
--                                  A script's notes still on, and pedals down, are let go when
--                                  it is unloaded or something of it fails, those of
--                                  midi.input and synth.note_on too
--   midi.input(device, status, d1, d2), midi.input(device, bytes)   a message as if it came in
--                                  from device, with the hooks (below). A fifth argument, after d2: the input
--                                  it was first played on, for what plays again (a looper): a TG that hears
--                                  only that input hears it too. The hooks have it in m.from
--   midi.hearing(ch, msg)          the TGs that a note on channel ch reaches, in order, from where a hook's
--                                  msg came: by their channels and inputs (msg.skip is not looked at)
--   midi.release(device)           what came in by midi.input(device, ...), not from a script, and is
--                                  still held, let go: for a bridge that has lost its other end (osc.lua)
--   midi.release_own()             what the script calling it holds (its notes still on and pedals down, by
--                                  midi.play, note_on, input or synth.note_on), let go now, as at its
--                                  unload: true, or nil and why (not called as a script). A looper's stop
--                                  or an arpeggio's end needs no list of its own of what sounds
--   midi.panic()                   the panic: every TG silent, its controllers and the matrix's at
--                                  rest, the effects' tails gone, and what makes notes told (the
--                                  midi.panic hooks: an arpeggio, a file being played). A
--                                  midi.panic handler may call it: they are not run again then
--   midi.program(tg, n)            what a program change does to a TG: synth.program_change, or
--                                  what the menus put in its place (menu/programs.lua: it says so, and undo has it)
--   midi.send_program(tg)          a TG's bank and program out (midi.program_out)
--   midi.send_voice(tg, device [, cable])   a TG's voice out: its DX7
--                                  dump, then its extension's if it has
--                                  one; returns as midi.send (the DX7 dump's)
--   midi.version_bytes(build)      the version in the Identity Reply (below)
--   midi.length(status)            the bytes of a message with this status
--                                  (3 if it has no fixed length)
--   midi.set_thru(route, from, to) MIDI thru route 1 to config.platform.ThruRoutes
--                                  ("" or nil: off). What the route sent to is let go
--                                  first, on every channel: CC 64 at 0, All Notes Off
--   midi.thru[route]               { from, to } as set now
--   midi.thru_settings[route]      ... and as the settings have them
--   midi.counts                    what came in, for status lights:
--                                  .channel[1-16], .device[name], .sysex
--                                  (counters that only go up; below)
--   midi.device_count(prefix)      the messages from the devices whose
--                                  names start with prefix ("umidi": every
--                                  USB device; "": all)
--
-- Panic messages are handled before any script sees them, so that they
-- always work: All Sound Off (CC 120), Reset All Controllers (CC 121) and
-- All Notes Off (CC 123) on their channel, and System Reset (FF) for every
-- TG. All Sound Off (on a channel that a TG hears) and System Reset clear the
-- effects' tails too; All Notes Off lets them ring. System Reset also unmutes, puts the master volume back to its
-- setting (sound.master_volume), cancels every timed task (sched.lua, tempo.lua),
-- stops every curve (curves.lua), puts the modulation back to the performance's
-- (modmatrix.lua) and the tuning to the settings' (tuning.lua), and
-- puts the scripts back as at boot (scripts.reset): M.ResetSteps, a list
-- modules may add to. Those that ended notes then run the midi.panic hook
-- (for scripts to clear their own state, such as held notes): not Reset All
-- Controllers, nor an All Notes Off that midi.ignore_all_notes_off ignores.
-- The other hooks do not see these messages.
--
-- Scripts see and change the messages through the hooks midi.in, the
-- per-type midi.note_on, midi.cc, ... and midi.after (hooks.lua). A change
-- that leaves no message is undone and reported (repair, below).

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local events = require "events"
local pckeyboard = require "pckeyboard"
local performance = require "performance"
local hooks = require "hooks"
local ui = require "ui"
local learn = require "learn"
local display = require "display"
local tuning = require "tuning"
local S = require "synth"
local cores = require "cores"
local config = require "config"
local scriptdata = require "scriptdata"
local util = require "util"
local channels = require "channels"
local targets = require "targets"
local fault = require "fault"
local held = require "held"
local scripts = require "scripts"
local upload = require "upload"
local jobs = require "jobs"
local tempo = require "tempo"
local layers = require "layers"
local modmatrix = require "modmatrix"
local nrpn = require "nrpn"
local log = util.logger("midi")

local band, bor, rshift, lshift = bit.band, bit.bor, bit.rshift, bit.lshift
local floor = math.floor
local tg_channel = S.channel
local set_pitch_bend = S.setter("pitch_bend")
local play_delay = 0    -- us: midi.play's delay, while it plays
local velocity_curves = require("response").velocity    -- [tg]: 128 velocities, or nil
local md_tg_count, md_clock_us = native.md_tg_count, native.md_clock_us

local M = {}

-- Message types (status >> 4)
local NoteOff, NoteOn, ControlChange, ProgramChange = 0x8, 0x9, 0xB, 0xC
local KeyAftertouch, ChannelAftertouch, PitchBend = 0xA, 0xD, 0xE
local SysEx, SysExEnd = 0xF0, 0xF7
local SongPosition = 0xF2
local TimingClock, ActiveSensing, SystemReset = 0xF8, 0xFE, 0xFF  -- (0xF8 up: real time)

local Omni, Disabled = channels.Omni, channels.Disabled
local EvKeys, EvLost = ffi.C.MD_EV_KEYS, ffi.C.MD_EV_LOST       -- md_event.kind (luaapi.h)
local MaxSysEx = native.constants.MaxSysEx   -- (a DX7 bank dump)

-- The performance controls' ids (md_tg_control: targets.lua)
local C = targets.Control
local md_tg_control = native.md_tg_control

---------------------------------------------------------------------------
-- Settings

local settings = {}             -- (M.configure: midi's settings it reads)
M.settings = settings

-- MIDI thru: { from, to } device names per route ("": off); what the
-- routes do not pass on (1: the clock, 2: active sensing; md_midi_thru)
M.thru_ignore = 0
M.thru, M.thru_settings = {}, {}
for route = 1, config.platform.ThruRoutes do M.thru[route], M.thru_settings[route] = { "", "" }, { "", "" } end

-- A device whose route goes: the note offs and pedal ups of what is down there would no longer reach it, so
-- its pedals are let go, and its notes, on every channel (those another route holds there too)
local quiet_msg = ffi.new("uint8_t[3]")
local function quiet(device)
  for ch = 0, 15 do
    quiet_msg[0], quiet_msg[1], quiet_msg[2] = 0xB0 + ch, 64, 0
    native.md_midi_send(device, quiet_msg, 3, 0)
    quiet_msg[1] = 123
    native.md_midi_send(device, quiet_msg, 3, 0)
  end
end

function M.set_thru(route, from, to)
  if not M.thru[route] then
    return nil, ("route %s: 1-%d"):format(tostring(route), config.platform.ThruRoutes)
  end
  from, to = from or "", to or ""
  if from == "" or to == "" then from, to = "", "" end
  local was = M.thru[route]
  M.thru[route] = { from, to }
  native.md_midi_thru(route, from, to, M.thru_ignore)
  if was[2] ~= "" and (was[1] ~= from or was[2] ~= to) then quiet(was[2]) end
  return true
end

-- The MIDI settings of a configuration (config.lua) table, in the parts
-- that change on their own: a route a performance or a script set stays when
-- another setting changes
local function configure_thru(cfg)
  for route = 1, config.platform.ThruRoutes do
    local t = cfg.midi.thru[route]
    M.thru_settings[route] = { t and t.from or "", t and t.to or "" }
    M.set_thru(route, M.thru_settings[route][1], M.thru_settings[route][2])
  end
end
local function configure_thru_ignore(cfg)
  M.thru_ignore = (cfg.midi.thru_ignore_clock and 1 or 0)
          + (cfg.midi.thru_ignore_active_sensing and 2 or 0)
  for route, t in ipairs(M.thru) do M.set_thru(route, t[1], t[2]) end
end
local function configure_rest(cfg)
  settings.rx_program_change = cfg.midi.program_change
  settings.program_out = cfg.midi.program_out
  settings.ignore_all_notes_off = cfg.midi.ignore_all_notes_off
  settings.notes_off_by_device = cfg.midi.notes_off_by_device
  M.devices_changed()
  native.md_midi_ignore_all_notes_off(settings.ignore_all_notes_off and 1 or 0)
  settings.dump = cfg.debug.midi_dump
  M.set_cc(cfg.midi.cc)
  -- the MIDI LED, and the Pi's own green one: C++'s MIDI handler flashes them
  native.md_act_led_midi(cfg.midi_led.board and 1 or 0)
  native.md_midi_led(cfg.midi_led.pin or 0, cfg.midi_led.flash, cfg.midi_led.active_low and 1 or 0)
end
function M.configure(cfg)
  configure_thru_ignore(cfg)
  configure_thru(cfg)
  configure_rest(cfg)
  nrpn.configure(cfg)
end

---------------------------------------------------------------------------
-- Latency statistics of note on/off, in microseconds: from when the
-- message arrived (the IRQ, as stamped in the event queue) to when Lua
-- takes it, just before its hooks and its key down or up (a slow hook does
-- not show here: fault.slow says those). bins[i] counts latencies below M.BinLimits[i]; the last
-- bin is everything above.

M.BinLimits = { 100, 250, 500, 1000, 2000, 5000, 10000, 20000, 50000, 100000 }
local latency = { count = 0, sum = 0, max = 0, bins = {} }
M.latency = latency

function M.reset_latency()
  latency.count, latency.sum, latency.max = 0, 0, 0
  for i = 1, #M.BinLimits + 1 do latency.bins[i] = 0 end
end
M.reset_latency()

local function record(time)
  -- event times are 32-bit microseconds
  local us = (tonumber(md_clock_us()) - time) % 4294967296
  latency.count = latency.count + 1
  latency.sum = latency.sum + us
  if us > latency.max then latency.max = us end
  local limits, i = M.BinLimits, 1
  while i <= #limits and us >= limits[i] do i = i + 1 end
  latency.bins[i] = latency.bins[i] + 1
end

-- The latency below which fraction p of the notes were played (an upper
-- bound: the limit of the bin it falls in)
function M.percentile(p)
  local want, seen = p * latency.count, 0
  for i, n in ipairs(latency.bins) do
    seen = seen + n
    if seen >= want and n > 0 then
      return M.BinLimits[i] or latency.max
    end
  end
  return 0
end

function M.latency_report()
  local l = latency
  if l.count == 0 then return "no notes" end
  local parts = {}
  for i, n in ipairs(l.bins) do
    if n > 0 then
      local limit = M.BinLimits[i]
      parts[#parts + 1] = (limit and ("<%d"):format(limit) or ">") .. ":" .. n
    end
  end
  return ("%d notes, mean %.0f us, p99 <%d us, max %d us; %s"):format(l.count,
    l.sum / l.count, M.percentile(0.99), l.max, table.concat(parts, " "))
end

---------------------------------------------------------------------------
-- Per-TG channel messages

-- The channel mode messages (CCs 124-127), always. The panics (120, 121,
-- 123) are C++'s (CMiniDexed::Panic): each device takes them as they
-- arrive (at once, whatever Lua is doing), then again as Lua plays them
-- in order; midi.play passes them there.
M.ChannelMode = {
  [124] = function(tg, v, tgch, ch)     -- omni off: back to the previous channel
    if tgch == Omni then
      local prev = S.prev_channel(tg)
      S.set(tg, "channel", prev ~= Disabled and prev or ch)
    end
  end,
  [125] = function(tg) S.set(tg, "channel", Omni) end,
  [126] = function(tg) S.set(tg, "mono", true) end,
  [127] = function(tg) S.set(tg, "mono", false) end,
}

-- The CC map (midi.cc: { [cc] = target }): M.on_cc[cc] =
-- function(tg, value, tg_channel, channel) for the TGs on the CC's
-- channel, M.cc_any[cc] = function(value) on any channel a TG listens to.
-- The actions and buttons ("action:NAME", { click = ... }) are ui.lua's.
-- A script's setting may ask for a CC (its row's cc, scriptdata.lua): it has it where the map has nothing of its own.
-- A pedal's CC that is no longer its: the pedals are let go, as the TGs would
-- not see it come up.
local pedal_cc = {}             -- [cc] = its target, for the pedals' CCs
local any_pedals = {}           -- the pedals on any channel a TG listens to: their targets' TGs
local cc_map                    -- midi.cc, as set last
function M.set_cc(map)
  cc_map = map
  local was = pedal_cc
  pedal_cc, any_pedals = {}, {}
  local cc, any = {}, {}
  for n, f in pairs(M.ChannelMode) do cc[n] = f end
  local function per_tg(t, set)
    return function(tg, v, tgch, ch)
      local on = targets.at(t, tg)
      if not on then return end         -- (its synth has none)
      set(tg, v, tgch, ch)
      targets.moved(on, tg)
    end
  end
  -- Several synths: a CC that they have a use for, each its own, and the user none (it is as it
  -- comes; or not there, and the DX7 has none for it, as in the cards of a kernel with it alone)
  local theirs, as_it_comes = {}, config.default("midi.cc")
  local scripts = scriptdata.ccs()
  if next(scripts) then
    map = util.copy(map)
    for n, path in pairs(scripts) do
      if map[n] == nil or map[n] == as_it_comes[n] then map[n] = path end
    end
  end
  local dx7 = cores.by.dexed and cores.by.dexed.CC or {}
  for n in pairs(cores.several and cores.CC or {}) do
    if map[n] == as_it_comes[n] or map[n] == nil and not dx7[n] then
      theirs[n] = true
      local names = {}
      for _, core in ipairs(cores.list) do names[core] = core.CC[n] end
      local t = targets.of_cores(names)
      cc[n] = per_tg(t, targets.cc(t))
    end
  end
  for n, name in pairs(map) do
    if not theirs[n] and type(name) == "string" and not name:match("^action:") then
      local t = targets.find(name)
      local set = t and targets.cc(t)
      for _, p in ipairs(targets.Pedals) do
        if t and t.name == p then pedal_cc[n] = name end
      end
      if not set then
        fault.warn("midi.cc", ("[%d] = %q is not a TG setting, an effect's or an action")
          :format(n, name))
      elseif t.tg or not t.per_tg then  -- (TG N's, every TG's, an effect's, a setting's)
        if pedal_cc[n] then any_pedals[#any_pedals + 1] = t.tg end
        any[n] = function(v)
          set(v)
          targets.moved(t, t.tg)
        end
      else
        cc[n] = per_tg(t, set)
      end
    end
  end
  M.on_cc, M.cc_any = cc, any
  for n, name in pairs(was) do
    if pedal_cc[n] ~= name then
      for tg = 1, md_tg_count() do S.release_pedals(tg) end
      break
    end
  end
end
M.set_cc(config.default("midi.cc"))
function scriptdata.on_ccs() M.set_cc(cc_map) end

-- A TG that changes its channel or its inputs (synth.release_notes): the last there may have been, so
-- those pedals would not be seen to come up
function M.tg_moved()
  for _, which in ipairs(any_pedals) do
    for tg = 1, md_tg_count() do
      if which == "all" or which == tg then S.release_pedals(tg) end
    end
  end
end

---------------------------------------------------------------------------
-- SysEx

local program_msg = ffi.new("uint8_t[3]")

-- Sends a message out of a device, unless a midi.out hook drops it.
-- data: a uint8_t pointer, or a Lua string. Returns true if sent, else
-- nil and "dropped" (a hook) or "no device".
local send_buf = ffi.new("uint8_t[?]", MaxSysEx)
function M.send(device, data, n, cable)
  if type(data) == "string" then
    n = math.min(n or #data, MaxSysEx)
    ffi.copy(send_buf, data, n)
    data = send_buf
  end
  cable = cable or 0
  if hooks.lists["midi.out"] and hooks.run("midi.out", device, data, n, cable) then
    return nil, "dropped"
  end
  if native.md_midi_send(device, data, n, cable) == 0 then return nil, "no device" end
  return true
end
local send = M.send

-- A TG's bank (CC 0 and 32) and program out of the midi.program_out
-- device, on its channel (the menus call it when they change a voice, so
-- that a DAW or a controller can follow)
function M.send_program(tg)
  local device = settings.program_out
  local ch = tg_channel(tg)
  if not device or device == "" then return nil, "no device (midi.program_out)" end
  if type(ch) ~= "number" then return nil, ("TG%s: no channel of its own"):format(tostring(tg)) end
  local bank = S.get(tg, "bank") - 1            -- (MIDI bank select from 0)
  program_msg[0], program_msg[1], program_msg[2] = 0xB0 + ch - 1, 0, rshift(bank, 7)
  send(device, program_msg, 3)
  program_msg[1], program_msg[2] = 32, band(bank, 127)
  send(device, program_msg, 3)
  program_msg[0], program_msg[1] = 0xC0 + ch - 1, S.get(tg, "voice") - 1
  return send(device, program_msg, 2)
end

-- The synth core's SysEx: M.send_voice(tg, device, cable) sends a TG's voice out (as
-- M.send returns), and tg_sysex(data, n, device, cable) takes a message for the TGs
-- (on the channel in it, as the core's gear has it).
local core_sysex = cores.sysex(M, S)
local tg_sysex = core_sysex.take

-- Script upload over SysEx (upload.lua): F0 7D 4D 44 cmd ..., all but the
-- commands the core has taken, which go to the TGs even with lua.script_sysex off
local function is_script_sysex(data, n)
  return upload.is_ours(data, n) and not core_sysex.commands[data[4]]
end

---------------------------------------------------------------------------
-- Messages

local matches = channels.matches        -- (selector, channel)

M.program = S.program_change

-- The CCs that the performance select channel (performance.select_channel)
-- takes for the synth, not the TGs: [cc] = fn(value). The performance
-- bank and the master volume, not also the TGs' voice bank and volume.
M.SelectChannelCCs = {
  [0] = function(v) performance.bank_msb(v) end,
  [32] = function(v) performance.bank_lsb(v) end,
  [7] = function(v) S.set_master_volume(v) end,
}

-- Synth-wide handling, before the TGs. Returns true if the message was
-- used up (no TG gets it). from: what its input has chosen (nrpn.from), a CC's
local function global(kind, ch, data, n, from, device)
  local d1, d2 = data[1], data[2]
  local perf = performance.select_channel()
  if kind == ControlChange then
    if n < 3 then return false end
    -- a CC learnt (learn.lua) moves its parameter, and no TG gets it
    if learn.cc(ch, d1, d2, from, device) then return true end
    local fn = M.SelectChannelCCs[d1]
    if fn and matches(perf, ch) then
      fn(d2)
      return true
    end
    -- a MIDI button's CC presses the button, and no TG gets it
    if ui.midi_button(ch, kind, d1, d2) then return true end
  elseif kind == NoteOn or kind == NoteOff then
    if n >= 3 and ui.midi_button(ch, kind, d1, d2) then return true end
    if kind == NoteOn and learn.armed() then learn.no_knob(ch) end
  elseif kind == PitchBend then
    if learn.armed() then learn.no_knob(ch) end
  elseif kind == ProgramChange then
    -- on the select channel a performance; on the others, voices
    if settings.rx_program_change and matches(perf, ch) then
      performance.program(d1)
      return true
    end
  end
  return false
end

-- A note's keys, gathered over the TGs that play it and sent together
-- (md_tg_keys): they start in the same chunk, so the oscillators of TGs
-- playing one note stay in step (a unison, the TG setting phase "sync").
-- { TG, note, velocity (0: key up), gain (32767: 1) } each.
local md_tg_keys = native.md_tg_keys
local MaxKeys = native.md_tg_max()
local keys = ffi.new("int16_t[?]", 4 * MaxKeys)
local nkeys = 0
local function add_key(tg, note, velocity, gain)
  if nkeys < MaxKeys then
    local i = 4 * nkeys
    keys[i], keys[i + 1], keys[i + 2], keys[i + 3] = tg, note, velocity, gain * 32767 + 0.5
    nkeys = nkeys + 1
  end
end
local function send_keys()
  if nkeys > 0 then
    local n = nkeys
    nkeys = 0
    md_tg_keys(keys, n, play_delay)
  end
end

-- A channel message for one TG (a note's key: add_key). Returns "system"
-- for a CC that is not a TG's: it may be one for any channel (M.cc_any).
local note_gains, velocity_gains = S.note_gains, S.velocity_gains       -- (which notes, and how loud: synth.lua)
local skipped = nil            -- (a hook's msg.skip: the TGs that do not get the note at hand)
local function tg_message(tg, tgch, kind, ch, data, n)
  local d1, d2 = data[1], data[2]
  if kind == NoteOn or kind == NoteOff then
    if n < 3 or skipped and skipped[tg] then return end
    if kind == NoteOff or d2 == 0 then  -- (every key up: the engine knows
      add_key(tg, d1, 0, 1)             -- if it is down)
    elseif d2 <= 127 then
      local by_velocity, by_note = velocity_gains[tg], note_gains[tg]
      local gain = (by_velocity and by_velocity[d2] or 1) * (by_note and by_note[d1] or 1)
      if gain < layers.Least then return end   -- (not its note, or faded to nothing: no voice taken)
      local curve = velocity_curves[tg]
      if curve then d2 = curve[d2] end
      add_key(tg, d1, d2, gain)         -- (a curve's 0: a key up, as the engine takes it)
    end
  elseif kind == ControlChange then
    if n < 3 then return end
    local set = M.on_cc[d1]
    if not set then return "system" end
    set(tg, d2, tgch, ch)
  elseif kind == ChannelAftertouch then
    md_tg_control(tg, C.aftertouch, d1)
    md_tg_control(tg, C.refresh, 0)
  elseif kind == KeyAftertouch then
    if n >= 3 then native.md_tg_note_pressure(tg, d1, d2) end
  elseif kind == ProgramChange then
    if settings.rx_program_change then M.program(tg, d1) end
  elseif kind == PitchBend then
    if n < 3 then return end
    set_pitch_bend(tg, bor(d1, lshift(d2, 7)) - 0x2000)
  end
end

-- The version as the Identity Reply has it, four bytes of 7 bits: 1, 6, 1, 0
-- for the release lua-1.6.1. The last is 1 for a build that is not a release:
-- the first three are the release's before it, or 0 if none is known. build:
-- as buildinfo (tools/buildinfo.py), or nil
function M.version_bytes(build)
  build = build or {}
  local tag = build.tag or ""
  local version = { 0, 0, 0, (tag ~= "" and build.describe == tag) and 0 or 1 }
  local i = 0
  for number in (tag:match("%d[%d%.]*") or ""):gmatch("%d+") do
    i = i + 1
    if i > 3 then break end
    version[i] = math.min(tonumber(number), 127)
  end
  return version
end

-- F0 7E dd 06 02, the maker (7D: non-commercial), the family ("MD", as
-- upload.Header), the member (none), the version, F7
local identity
do
  local built, build = pcall(require, "buildinfo")      -- (made at build time)
  local v, h = M.version_bytes(built and build or nil), upload.Header
  identity = ffi.new("uint8_t[15]", { SysEx, 0x7E, 0, 0x06, 0x02, h[2], h[3], h[4], 0, 0,
                                      v[1], v[2], v[3], v[4], SysExEnd })
end

-- The synth-wide SysEx messages, tried in order before the TGs' (voice and
-- parameter) SysEx. A message matches an entry if it has the length (n, or
-- at least min) and each byte given in bytes (index from 0: a value, or a
-- list of values); fn(data, n, device, cable) then returns true if it used
-- the message up (no other entry and no TG gets it). Scripts may add entries
-- (M.add_sysex: they go when the script is unloaded), and the core has its own,
-- the first.
M.sysex = {
  { name = "master_volume", n = 8,      -- F0 7F 7F 04 01 ll hh F7 (device control)
    bytes = { [1] = 0x7F, [2] = 0x7F, [3] = 0x04, [4] = 0x01, [7] = SysExEnd },
    fn = function(data)
    local v = bor(band(data[5], 0x7F), lshift(band(data[6], 0x7F), 7))
    S.set_master_volume(v * 127 / 16383)
    return true
    end },
  { name = "identity", n = 6,           -- F0 7E dd 06 01 F7: what are you? For any device
    bytes = { [1] = 0x7E, [3] = 0x06, [4] = 0x01, [5] = SysExEnd },     -- ID, as the tuning's
    fn = function(data, _, device, cable)       -- (a reply, 06 02, is not answered)
    identity[2] = data[2]
    M.send(device, identity, ffi.sizeof(identity), cable)
    return true
    end },
  { name = "tuning", min = 8,           -- MIDI Tuning Standard: every TG (tuning.lua)
    bytes = { [1] = { 0x7E, 0x7F }, [3] = 0x08 },
    fn = tuning.mts },
}

for i, e in ipairs(core_sysex.entries) do table.insert(M.sysex, i, e) end

function M.add_sysex(entry, at)
  assert(type(entry) == "table" and type(entry.bytes) == "table" and type(entry.fn) == "function",
         "midi.add_sysex: { bytes = { [index] = value }, fn = function }")
  assert(type(entry.n or 0) == "number" and type(entry.min or 0) == "number",
         "midi.add_sysex: n and min are numbers")
  for i in pairs(entry.bytes) do
    assert(type(i) == "number", "midi.add_sysex: bytes has an index that is not a number")
  end
  entry.owner = hooks.owner_now()
  table.insert(M.sysex, at or #M.sysex + 1, entry)
end
-- A script's handler on a MIDI point gone (failed, or unloaded): every
-- TG's notes end, so that none it changed on the way in stays held
hooks.removed = function(points)
  for point in pairs(points) do
    if point:sub(1, 5) == "midi." and point ~= "midi.panic" then
      for tg = 1, native.md_tg_count() do md_tg_control(tg, C.notes_off, 0) end
      modmatrix.keys_up()               -- (its keys may be ones that the handler made)
      return
    end
  end
end

hooks.on_release("midi.sysex", function(owner)
  for i = #M.sysex, 1, -1 do
    if M.sysex[i].owner ~= nil and M.sysex[i].owner == owner then table.remove(M.sysex, i) end
  end
end)

local function sysex_matches(e, data, n)
  if n ~= (e.n or n) or n < (e.min or 0) then return false end
  for i, want in pairs(e.bytes) do
    local b = data[i]
    if type(want) == "table" then
      local any = false
      for _, w in ipairs(want) do any = any or b == w end
      if not any then return false end
    elseif b ~= want then
      return false
    end
  end
  return true
end

-- Routing by device: [tg] = { [device name] = true }, or nil (any device).
-- Messages played by scripts ("script") and the panic CCs reach every TG.
local tg_devices = S.devices
local origin = nil              -- the input that the message at hand was first played on, if it plays again (M.input's from)
local PanicCC = { [120] = true, [121] = true, [123] = true }

-- midi.tg_device(tg, text): the TG takes channel messages only from these
-- devices ("umidi1" or "umidi1,ttyS1"); nil or "": from any (its setting device).
-- True, or nil and why
function M.tg_device(tg, text) return S.set(tg, "device", tostring(text or "")) end
function M.tg_device_text(tg) return S.get(tg, "device") or "" end

-- A panic message to the TGs (CMiniDexed::Panic, which has the same rule of which TG hears it), and the
-- effects' tails with it, but for All Notes Off
--
-- midi.notes_off_by_device: an All Notes Off is not for a TG that hears other inputs only, or none (its channel is
-- off: a script's drone). C++ then leaves to this what is for those (own_notes_off)
local function own_notes_off()
  for tg = 1, md_tg_count() do
    local apart = settings.notes_off_by_device and (tg_devices[tg] or tg_channel(tg) == Disabled)
    native.md_tg_notes_off_apart(tg, apart and 1 or 0)
  end
end
M.devices_changed = own_notes_off       -- (synth.lua's)
local function silence(data, n, device)
  native.md_midi_panic(data, n)
  if n == 3 and data[1] == 123 and settings.notes_off_by_device and not settings.ignore_all_notes_off then
    for tg = 1, md_tg_count() do
      local only, own = tg_devices[tg], tg_channel(tg)
      if (only or own == Disabled) and (own == band(data[0], 15) + 1 or own == Omni or own == Disabled)
         and (device == nil or device == "script" or only and only[device]) then
        native.md_tg_control(tg, targets.Control.notes_off, 0)
      end
    end
  end
  local ch = band(data[0], 15) + 1
  if n == 1 then held.forget() end
  if n > 1 and data[1] ~= 120 then return end
  for tg = 1, md_tg_count() do
    local own = tg_channel(tg)
    if n == 1 or own == ch or own == Omni or own == Disabled then return native.md_fx_clear() end
  end
end

-- The TGs that a note from a hook's msg would reach on channel ch, in order
function M.hearing(ch, msg)
  local list = {}
  for tg = 1, md_tg_count() do
    local own, only = tg_channel(tg), tg_devices[tg]
    if (own == ch or own == Omni)
       and (only == nil or msg.device == "script" or only[msg.device] or msg.from and only[msg.from]) then
      list[#list + 1] = tg
    end
  end
  return list
end

local function base(device, data, n, cable)
  local status = data[0]
  if status == SystemReset then return silence(data, 1) end
  if n < 2 then return end

  local kind, ch = rshift(status, 4), band(status, 15) + 1
  if kind == ControlChange and n >= 3 and PanicCC[data[1]] then -- (played: midi.play)
    return silence(data, 3, device)
  end

  if status == SysEx then
    for _, e in ipairs(M.sysex) do
      if sysex_matches(e, data, n) and e.fn(data, n, device, cable) then
        return
      end
    end
  end

  local from = kind == ControlChange and nrpn.from(device, cable) or nil
  if global(kind, ch, data, n, from, device) then return end

  if status == SysEx then
    return tg_sysex(data, n, device, cable)
  end

  local any_device, first = device == "script", origin or device
  local param, value
  if kind == ControlChange and n >= 3 and not M.on_cc[data[1]] and not M.cc_any[data[1]] then
    param, value = nrpn.cc(ch, data[1], data[2], from)  -- (an RPN's or an NRPN's: nrpn.lua)
    if param == true then return end
  end
  local checked = false
  nkeys = 0                             -- (none left by an error)
  for tg = 1, md_tg_count() do
    local tgch = tg_channel(tg)
    local only = tg_devices[tg]
    if (tgch == ch or tgch == Omni)
       and (only == nil or any_device or only[device] or only[first])
       and param then
      if param.any then return param.set(value) end
      param.set(tg, value)
    elseif (tgch == ch or tgch == Omni)
       and (only == nil or any_device or only[device] or only[first])
       and tg_message(tg, tgch, kind, ch, data, n) == "system"
       and not checked then
      -- The CCs for any channel work on the channels that
      -- TGs listen to (not on every channel, where other
      -- instruments may be). Once handled, no TG gets it.
      checked = true
      local sys = M.cc_any[data[1]]
      if sys then
        sys(data[2])
        return
      end
    end
  end
  send_keys()
end

-- The per-type hook points, by status >> 4 (SysEx and system: by status)
local TypePoints = {
  [NoteOff] = "midi.note_off", [NoteOn] = "midi.note_on",
  [KeyAftertouch] = "midi.poly_aftertouch", [ControlChange] = "midi.cc",
  [ProgramChange] = "midi.program", [ChannelAftertouch] = "midi.aftertouch",
  [PitchBend] = "midi.pitch_bend",
}
local hook_lists, run = hooks.lists, hooks.run
-- The message the hooks get, a table per depth: a hook that inputs a
-- message (midi.input) does not change the one the later hooks see
local msgs, msg_depth = {}, 0

-- Runs the per-type hooks: true if one used the message up, else the
-- point if hooks ran (nil if none)
local function typed(device, data, n, cable)
  local status = data[0]
  local point
  if status >= 0xF0 then
    point = status == SysEx and "midi.sysex" or "midi.system"
  else
    local kind = rshift(status, 4)
    if kind == NoteOn and n >= 3 and data[2] == 0 then kind = NoteOff end
    point = TypePoints[kind]
  end
  if not point or not hook_lists[point] then return nil end
  msg_depth = msg_depth + 1
  local msg = msgs[msg_depth]
  if not msg then
    msg = {}
    msgs[msg_depth] = msg
  end
  msg.device, msg.data, msg.n, msg.cable, msg.from = device, data, n, cable, origin
  msg.skip, msg.delay = nil, nil
  local r
  if status >= 0xF0 then
    r = run(point, msg)
  else
    local ch, d1, d2 = band(status, 15) + 1, data[1], data[2]
    if point == "midi.pitch_bend" then
      r = run(point, ch, bor(d1, lshift(d2, 7)) - 0x2000, msg)
    elseif point == "midi.program" or point == "midi.aftertouch" then
      r = run(point, ch, d1, msg)
    else
      r = run(point, ch, d1, d2, msg)
    end
  end
  msg_depth = msg_depth - 1             -- (run does not throw: hooks.lua catches)
  return r and true or point, msg
end

-- base, for a note of which a hook has said which TGs are not to have it (msg.skip), or how much later it
-- is to sound (msg.delay)
local function base_as(msg, device, data, n, cable)
  local outer_skip, outer_delay = skipped, play_delay
  skipped, play_delay = msg.skip, math.max(tonumber(msg.delay) or 0, 0) * 1000
  local ok, err = pcall(base, device, data, n, cable)
  skipped, play_delay = outer_skip, outer_delay
  if not ok then error(err, 0) end
end

-- The demo stopped (debug.demo), by any panic
local function stop_demo()
  local demo = package.loaded.demo
  if demo and demo.running() then demo.stop() end
end

-- The midi.panic hooks: one that panics in turn does not run them again
local panicking = false
local function tell_panic(...)
  if panicking or not hook_lists["midi.panic"] then return end
  panicking = true
  run("midi.panic", ...)
  panicking = false
end

local reset_buf = ffi.new("uint8_t[1]", 0xFF)
function M.panic()
  silence(reset_buf, 1)
  stop_demo()
  modmatrix.rest()
  nrpn.reset()
  tell_panic()
end

-- What System Reset puts back, in order, after the TGs: { name, fn }, and
-- "modules": each module's reset (hooks.on_release). Each
-- runs on its own (fault.call): one that fails does not stop the others.
-- A module (or SD:/lua/startup.lua) may add its own; a script uses the
-- midi.panic hook, which goes with the script.
M.ResetSteps = {
  { "globals", function() scripts.restore_globals() end },      -- (first: the rest reads them)
  { "unmute", function()                -- muted (actions.lua): heard again
    if S.muted() then S.mute(false) end
  end },
  { "fade", function()          -- a performance load's fade out, left by
    if S.faded() then S.set_fade(1, 0) end    -- one that failed: heard again
  end },
  { "master volume", function() -- moved (a CC 7, OSC, a script): the
    S.set_master_volume(config.get("sound.master_volume"))   -- setting (as this start had it: asleft.lua)
  end },
  "modules",            -- each module's reset (hooks.on_release): the
        -- scheduler's tasks, curves, routes, ...
  { "scripts", function() scripts.reset() end },     -- as at boot (after the
                  -- above: theirs start again)
}

-- A panic message from a device: the TGs were silenced as it arrived
-- (CMiniDexed::Panic); Lua's own state, then the midi.panic hooks
-- (status: FF, or the CC's status byte; cc: 120, 121, 123 or nil)
local function reset_steps()
  for _, step in ipairs(M.ResetSteps) do
    if step == "modules" then
      for _, r in ipairs(hooks.resets()) do fault.call("reset " .. r[1], r[2]) end
    else
      fault.call("reset " .. step[1], step[2])
    end
  end
end

-- System Resets closer together than this (ms): the TGs are silenced at
-- each (C++), but the steps (every script loaded again from the card) run
-- once, this long after the last (a stream of FF stalled the main loop)
M.ResetGapMs = 500
local last_reset, reset_waiting = nil, nil

-- The steps, ms from now; and once no other task (FTP) is in a transfer with the card, which they
-- read: it may pause for over a second in a write, and every note would wait there (jobs.lua)
local function steps_after(ms, asked)
  reset_waiting = require("sched").after(ms, function()
    reset_waiting = nil
    local now = tonumber(md_clock_us())
    if native.md_card_busy() ~= 0 and now - asked < jobs.CardWaitUs then return steps_after(10, asked) end
    last_reset = now
    reset_steps()
  end)
end

local function panic(device, data, n)
  local status = data[0]
  -- (a device's was applied as it arrived, before the messages ahead of
  -- it that Lua had not yet played: again here, in order, or a note on
  -- just before an All Notes Off, a DAW's stop, played after it and hung)
  silence(data, n, device)
  if status == SystemReset or data[1] ~= 121 then stop_demo() end   -- (not Reset All Controllers)
  -- (the modulation's own copies of the controllers C++ put to rest)
  if status == SystemReset or data[1] == 121 then
    local ch = status ~= SystemReset and band(status, 15) + 1 or nil
    modmatrix.rest(ch)
    nrpn.reset(ch, ch and device)
  end
  if status == SystemReset then
    local now = tonumber(md_clock_us())
    local soon = last_reset and now - last_reset < M.ResetGapMs * 1000
    last_reset = now
    if not soon and native.md_card_busy() == 0 then
      reset_steps()
    elseif not reset_waiting or reset_waiting.cancelled then   -- (a reset of the scheduler)
      steps_after(soon and M.ResetGapMs or 10, now)
    end
  end
  if status == SystemReset then
    tell_panic(nil, nil, device)
  elseif data[1] == 120 or (data[1] == 123 and not settings.ignore_all_notes_off) then
    tell_panic(band(status, 15) + 1, data[1], device)           -- (only if it ended notes)
  end
end

-- The data bytes a status byte takes: nil for SysEx (any), false for no
-- message (a data byte, or a status the MIDI spec leaves undefined)
local function data_bytes(status)
  if status < 0x80 then return false end
  if status < 0xF0 then
    local kind = rshift(status, 4)
    return (kind == ProgramChange or kind == ChannelAftertouch) and 1 or 2
  end
  if status == SysEx then return nil end
  if status == 0xF1 or status == 0xF3 then return 1 end
  if status == SongPosition then return 2 end
  if status == 0xF4 or status == 0xF5 or status == SysExEnd or status == 0xF9
     or status == 0xFD then
    return false
  end
  return 0
end

-- The length of a message of status given as numbers (midi.play,
-- midi.input): its data bytes and the status; 3 if it has no fixed length
local function length(status)
  local d = data_bytes(status)
  return d and d + 1 or 3
end
M.length = length

-- After a point's hooks: a message a hook changed into one that is not
-- (a data byte over 127, a status without its bytes) is put back as it
-- came and reported: a filter gone wrong is no reason for silence, nor for
-- note 200 reaching the TGs. (Changing a message into another is fine,
-- and returning true still uses it up.)
--
-- failed: a handler failed meanwhile (hooks.errors), and may have changed
-- the message first; its note off will not be changed. The message plays as
-- it came if no other handler is left to change that; else a note on is
-- not played (true: it would hang if the one that failed changed it).
-- list: the point's handlers as the message came (hooks makes a new list for a
-- change), named in the report: one that unloaded its script is gone after.
local function repair(point, data, n, o0, o1, o2, failed, list)
  if data[0] == o0 and (n < 2 or data[1] == o1) and (n < 3 or data[2] == o2) then
    return
  end
  if failed and (hook_lists["midi.in"] or hook_lists[point]) then
    if rshift(data[0], 4) == NoteOn and data[2] > 0 then return true end
  elseif failed then
    data[0] = o0
    if n > 1 then data[1] = o1 end
    if n > 2 then data[2] = o2 end
    return
  end
  local need = data_bytes(data[0])
  if need ~= false and n >= (need or 0) + 1
     and (need == nil or need < 1 or data[1] < 0x80)
     and (need == nil or need < 2 or data[2] < 0x80) then
    return
  end
  local owners = {}
  for _, e in ipairs(list or hook_lists[point] or {}) do owners[#owners + 1] = hooks.describe(e) end
  fault.report(point, ("a hook (%s) left %02X %02X %02X, not a message: played as it came")
         :format(table.concat(owners, ", "), data[0], n > 1 and data[1] or 0,
           n > 2 and data[2] or 0))
  data[0] = o0
  if n > 1 then data[1] = o1 end
  if n > 2 then data[2] = o2 end
end

local function message(device, data, n, cable)
  local status, msg = n >= 1 and data[0] or 0, nil
  if status == SystemReset or (n >= 3 and rshift(status, 4) == ControlChange
             and PanicCC[data[1]]) then
    return panic(device, data, n)
  end
  if is_script_sysex(data, n) then
    return upload.sysex(device, data, n, cable)
  end
  if n >= 1 and n <= 3 then             -- (SysEx: as the hooks leave it)
    local o0, o1, o2 = data[0], n > 1 and data[1] or 0, n > 2 and data[2] or 0
    local errors = hooks.errors
    local in_list = hook_lists["midi.in"]
    if in_list then
      if run("midi.in", device, data, n, cable) then return end
      if repair("midi.in", data, n, o0, o1, o2, hooks.errors ~= errors, in_list) then return end
    end
    local list = hook_lists[TypePoints[rshift(data[0], 4)]]     -- (as midi.in left it: typed's)
    local point
    point, msg = typed(device, data, n, cable)
    if point == true then return end
    if point and repair(point, data, n, o0, o1, o2, hooks.errors ~= errors, list) then return end
  else
    if hook_lists["midi.in"] and run("midi.in", device, data, n, cable) then return end
    if n >= 1 and typed(device, data, n, cable) == true then return end
  end
  if msg and (msg.skip or msg.delay) then base_as(msg, device, data, n, cable) else base(device, data, n, cable) end
  if hook_lists["midi.after"] then run("midi.after", device, data, n, cable) end
end

-- midi.play(status, d1, d2, delay_ms): the built-in handling of a message,
-- as if it came from device "script", without the hooks. With delay_ms, its
-- notes sound that much later, to 1.3 ms (a 64-frame block): finer than
-- sched, for strums, micro-delays and humanising. Other messages act at once.
-- fn(device, data, n) with a message of up to 3 bytes, in a buffer per depth:
-- a hook that plays or inputs a message while one is handled does not change
-- the one before
local bufs, depth = {}, 0
local function with_message(fn, device, status, d1, d2)
  local data = bufs[depth + 1]
  if not data then
    data = ffi.new("uint8_t[3]")
    bufs[depth + 1] = data
  end
  data[0], data[1], data[2] = status, d1 or 0, d2 or 0
  depth = depth + 1
  local ok, err = pcall(fn, device, data, length(status))
  depth = depth - 1
  if not ok then error(err, 0) end
end

-- What a script holds (held.lua): let go when it is unloaded, or something of its
-- fails, for the note offs were often tasks of the script's, and went with it.
local function keep(who, way, place, data)
  -- (an All Notes Off that the synthesizer ignores ends no notes)
  if data[1] == 123 and rshift(data[0], 4) == ControlChange and settings.ignore_all_notes_off then return end
  held.keep(who, way, place, data[0], data[1], data[2])
end

local notes_due = {}            -- owner -> when the last note it played late (delay_ms) starts (us)
local late = 0                  -- us: let_go's delay
local play_message
local function let_go_played(_, status, d1) play_message(late, status, d1, 0) end

local function play(device, data, n)
  base(device, data, n, 0)
  local owner = hooks.current
  if not owner or n ~= 3 then return end
  keep(owner, let_go_played, 0, data)
  if play_delay > 0 and rshift(data[0], 4) == NoteOn then
    notes_due[owner] = math.max(notes_due[owner] or 0, tonumber(md_clock_us()) + play_delay)
  end
end
function play_message(delay, status, d1, d2)
  local outer = play_delay
  play_delay = delay
  local ok, err = pcall(with_message, play, "script", status, d1, d2)
  play_delay = outer
  if not ok then error(err, 0) end
end
function M.play(status, d1, d2, delay_ms)
  play_message(delay_ms and delay_ms > 0 and floor(delay_ms * 1000 + 0.5) or 0, status, d1, d2)
end

local function let_go(who)
  -- (one played late not before it starts: it would then never end)
  local due = notes_due[who]
  notes_due[who] = nil
  late = due and math.max(due - tonumber(md_clock_us()) + 1000, 0) or 0
  local ok, err = hooks.as(false, held.release, who)
  if not ok then fault.report("midi: notes let go", err) end
end
hooks.on_release("midi notes", let_go)
do
  local failed = hooks.failed           -- (scripts.lua's)
  hooks.failed = function(owner, err)
    let_go(owner)
    return failed(owner, err)
  end
end

-- After the watchdog stopped a pass (main.interrupted): what play and the
-- hooks put back as they end
function M.recover()
  play_delay, depth, msg_depth, panicking, origin, skipped = 0, 0, 0, false, nil, nil
end

-- midi.play's messages by channel (1-16), as everywhere in Lua: n the note or the
-- CC, v its value, held to 0-127 (a velocity past it was lost, or a soft one)
local function by_channel(kind, what, ch, n, v, delay_ms)
  if type(ch) ~= "number" or ch < 1 or ch > 16 or ch ~= floor(ch) then
    return nil, ("channel %s: not 1-16"):format(tostring(ch))
  end
  if type(n) ~= "number" or not (n >= 0 and n <= 127) then
    return nil, ("%s %s: not 0-127"):format(what, tostring(n))
  end
  if type(v) ~= "number" or v ~= v then return nil, ("value %s: not a number"):format(tostring(v)) end
  M.play(kind + ch - 1, n, v < 0 and 0 or v > 127 and 127 or v, delay_ms)
  return true
end
function M.note_on(ch, note, velocity, delay_ms)
  return by_channel(0x90, "note", ch, note, velocity, delay_ms)
end
function M.note_off(ch, note, delay_ms)
  return by_channel(0x80, "note", ch, note, 0, delay_ms)
end
function M.control(ch, cc, value)
  return by_channel(0xB0, "CC", ch, cc, value)
end

-- debug.midi_dump: each message in the log (not the clock or active
-- sensing), SysEx 16 bytes a line
local function dump(data, n, cable)
  if n == 1 and (data[0] == TimingClock or data[0] == ActiveSensing) then return end
  local hex = util.hex
  if n <= 3 then
    log("MIDI%d: %s", cable, hex(data, n))
    return
  end
  log("MIDI%d: %d bytes", cable, n)
  for i = 0, n - 1, 16 do
    log("%04d: %s", i, hex(data, math.min(16, n - i), i))
  end
end

-- What came in from the devices, for status lights: counters that only
-- go up (a light compares with the count it last saw). midi.counts.channel[1-16]:
-- channel messages by channel; .device[name]: messages by device ("umidi1",
-- "ttyS1", ...); .sysex: SysEx messages. The clock and active sensing are
-- not counted (they would keep a light on); late messages are.
local counts = { channel = {}, device = {}, sysex = 0 }
for ch = 1, 16 do counts.channel[ch] = 0 end
M.counts = counts

-- midi.device_count(prefix): the messages from the devices whose names
-- start with prefix ("umidi": every USB device; "": all)
function M.device_count(prefix)
  local total = 0
  for name, count in pairs(counts.device) do
    if name:find(prefix, 1, true) == 1 then total = total + count end
  end
  return total
end

local function count(name, status)
  if status == TimingClock or status == ActiveSensing then return end
  counts.device[name] = (counts.device[name] or 0) + 1
  if status < 0xF0 then
    local ch = band(status, 15) + 1
    counts.channel[ch] = counts.channel[ch] + 1
  elseif status == SysEx then
    counts.sysex = counts.sysex + 1
  end
end

-- The recorder's copy of a message as it came (M.capture: recmidi.lua, while
-- recording). One that fails is taken off: the message plays all the same
local function captured(device, time, data, n)
  local capture = M.capture
  if capture and not fault.call("midi: recording", capture, device, time, data, n) then M.capture = nil end
end

local activity = display.activity
local tempo_in = tempo.midi_in
local function handle(event, data, n)
  if settings.dump then dump(data, n, event.cable) end
  local device = events.device_name(event.device)
  if n >= 1 then count(device, data[0]) end
  captured(device, event.time, data, n)
  if event.late ~= 0 then return end    -- Lua was busy: too late to play
  local status = data[0]
  if status >= TimingClock then                         -- clock, start, stop... (tempo.lua)
    tempo_in(status, event.time, nil, nil, device)
  elseif status == SongPosition and n >= 3 then
    tempo_in(status, event.time, data[1], data[2], device)
  end
  local kind = rshift(status, 4)
  if (kind == NoteOn or kind == NoteOff) and n >= 3 then
    record(event.time)
    activity("note")
  elseif kind == ControlChange then
    activity("cc")
  end
  message(device, data, n, event.cable)
end

-- midi.input(device, status, d1, d2 [, from]) or midi.input(device, bytes): a
-- message handled as if it came in from device ("virtual" if nil): the
-- panic handling, midi.in and the other hooks, then the built-in handling,
-- as for a MIDI input (midi.play skips the hooks). bytes: a string, for
-- SysEx. For bridges from other protocols, scripts whose notes other
-- scripts should see, and tests.
local inputs, input_names = {}, {}      -- [device] = { its place in input_names }: who holds what is no script's
local again = {}                        -- [from] = such a list, of what came with a from
local function let_go_input(place, status, d1)
  local name = input_names[place]
  M.input(name[1], status, d1, 0, name[2])
end

local function input(device, data, n)
  captured(device, native.md_clock_us() % 4294967296, data, n)
  message(device, data, n, 0)
  if n ~= 3 then return end
  local list = inputs
  if origin then
    list = again[origin] or {}
    again[origin] = list
  end
  local who = list[device]
  if not who then
    who = { #input_names + 1 }
    input_names[who[1]], list[device] = { device, origin }, who
  end
  keep(hooks.current or who, let_go_input, who[1], data)
end

function M.release(device)
  if inputs[device] then let_go(inputs[device]) end
  for _, list in pairs(again) do
    if list[device] then let_go(list[device]) end
  end
end

function M.release_own()
  local owner = hooks.current
  if not owner then return nil, "midi.release_own: not called as a script" end
  let_go(owner)
  return true
end
function M.input(device, status, d1, d2, from)
  device = device or "virtual"
  if from ~= origin and type(status) ~= "string" then
    local outer = origin
    origin = from
    local ok, err = pcall(with_message, input, device, status, d1, d2)
    origin = outer
    if not ok then error(err, 0) end
    return
  end
  if type(status) == "string" then
    local n = #status
    if n == 0 then return end
    local data = ffi.new("uint8_t[?]", math.max(n, 3))     -- (a short one's second byte is read, and is 0)
    ffi.copy(data, status, n)
    return input(device, data, n)
  end
  with_message(input, device, status, d1, d2)
end

-- Raw input (the PC keyboard's key reports): a parser per device, made on
-- its first input
local parsers = {}

-- A report with any key or modifier still down (not one with every key
-- up, nor the empty report some keyboards send when plugged in)
local function pressed(report, n)
  for i = 0, n - 1 do
    if report[i] ~= 0 then return true end
  end
  return false
end

-- A key report (report[0] the modifiers, report[1..6] the keys down: the
-- "keys" hook, hooks.lua) from a device, as a USB PC keyboard sends it:
-- the ui.input hook first (for a report with a key down), then the keys
-- hook, then pckeyboard.lua plays it (no key pressed while pckeyboard.Enabled
-- is false). Tests and scripts may call it too.
function M.keys(report, n, device)
  if hook_lists["ui.input"] and pressed(report, n) and run("ui.input", "keyboard", pckeyboard.anywhere(report, n)) then
    return
  end
  if hook_lists.keys and run("keys", report, n, device) then return end
  local p = parsers[device]
  if not p then
    p = pckeyboard.new(function(msg, len)
      native.md_midi_inject(device, msg, len, 0)
    end)
    parsers[device] = p
  end
  p(report, n)
end

-- Messages that end sound were lost (a queue was full: a flood, while the
-- main loop was held up): which notes they were is not known, so every one
-- is let go, and the scripts that keep notes of their own told
local function lost()
  log.warn("messages came in faster than they were played, note offs lost: every note let go")
  for tg = 1, md_tg_count() do
    S.release_pedals(tg)
    md_tg_control(tg, C.notes_off, 0)
  end
  tell_panic()
end

local function raw(event, data, n)
  if event.kind == EvKeys then M.keys(data, n, events.device_name(event.device))
  elseif event.kind == EvLost then lost() end
end

-- Every device's messages and raw input come here
function M.start(cfg)
  events.on("midi", handle)
  events.on("raw", raw)
  M.configure(cfg)
end

-- The settings this module applies at once when they change (config.set)
local on_change = config.on_change
on_change("midi.thru", configure_thru)
on_change({ "midi.thru_ignore_clock", "midi.thru_ignore_active_sensing" }, configure_thru_ignore)
on_change({ "midi.program_change", "midi.program_out", "midi.ignore_all_notes_off", "midi.notes_off_by_device", "debug.midi_dump", "midi_led",
      "midi.cc" }, configure_rest)      -- (midi.cc: the TGs' CCs; ui.lua: the MIDI buttons)

return M
