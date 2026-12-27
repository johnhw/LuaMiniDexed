-- Test of per-note expression (lua/expression.lua, md_tg_note_gain,
-- md_tg_note_pitch; Synth_Dexed cores/dexed/patches/synth-dexed-notes.diff). Run with the
-- console command "test expression".
--
-- A note on TG 1: its own gain halves the TG's output (md_tg_peak) and
-- shows in its voice (synth.voice_info), as does its pitch; another key is
-- not touched; a new note on the voice starts with neither; poly
-- aftertouch through expression.poly_pressure. The hash covers each
-- check's name and result. Leaves TG 1 silent and poly pressure off.

local N = require "native"
local synth = require "synth"
local midi = require "midi"
local targets = require "targets"
local hooks = require "hooks"
local expression = require "expression"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

-- The loudest of TG 1's chunks over ms
local function peak(ms)
  local most, t = 0, N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do
    most = math.max(most, N.md_tg_peak(1))
  end
  return most
end

-- Until a chunk's peak is as is(p) says, or 0.5 s (on a busy computer QEMU's audio is some 50 ms behind)
local function heard(is)
  local t = N.md_clock_us()
  while not is(N.md_tg_peak(1)) and N.md_clock_us() - t < 500000 do N.md_watchdog_kick() end
  wait_ms(5)
end

local function voice_of(note)
  local i = 1
  while true do
    local v = synth.voice_info(1, i)
    if not v then return nil end
    if v.down and v.note == note then return v end
    i = i + 1
  end
end

local function near(a, b, tolerance) return math.abs(a - b) <= tolerance end

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(cond, what)
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end

  N.md_tg_control(1, targets.Control.panic, 0)
  wait_ms(30)
  -- an earlier test's notes may still be dying away (the effects too)
  local quiet, limit = peak(10) < 1e-4, N.md_clock_us() + 500000
  while not quiet and N.md_clock_us() < limit do
    N.md_watchdog_kick()
    quiet = peak(10) < 1e-4
  end
  check(quiet, "silent")

  N.md_tg_keydown(1, 60, 100)
  N.md_tg_keydown(1, 67, 100)
  wait_ms(200)
  local v = voice_of(60)
  check(v ~= nil and v.gain == 1 and v.pitch == 0, "a new note: no gain or pitch of its own")

  -- the output with both notes at gain 1, then both at 0.5, then 1 again
  local p1 = peak(40)
  expression.note_gain(1, 60, 0.5)
  expression.note_gain(1, 67, 0.5)
  heard(function(p) return p < 0.75 * p1 end)
  local p2 = peak(40)
  expression.note_gain(1, 60, 1)
  expression.note_gain(1, 67, 1)
  heard(function(p) return p > 0.75 * p1 end)
  local p3 = peak(40)
  local ratio = p2 / ((p1 + p3) / 2)
  check(p1 > 0 and ratio > 0.4 and ratio < 0.6, "gain 0.5 halves the output")
  if not (ratio > 0.4 and ratio < 0.6) then log(("peaks %.4f %.4f %.4f"):format(p1, p2, p3)) end

  expression.note_gain(1, 60, 0.25)
  expression.note_pitch(1, 60, 1.5)
  v = voice_of(60)
  local other = voice_of(67)
  check(v and near(v.gain, 0.25, 1e-6) and near(v.pitch, 1.5, 1e-3), "its voice shows them")
  check(other and other.gain == 1 and other.pitch == 0, "another key is not touched")
  expression.note_pitch(1, 60, -100)
  v = voice_of(60)
  check(v and near(v.pitch, -48, 1e-3), "pitch within 4 octaves")

  -- a new note on the key starts afresh
  N.md_tg_keyup(1, 60)
  N.md_tg_control(1, targets.Control.panic, 0)
  wait_ms(10)
  N.md_tg_keydown(1, 60, 100)
  wait_ms(10)
  v = voice_of(60)
  check(v and v.gain == 1 and v.pitch == 0, "the next note on the key starts afresh")

  -- expression.tgs, and poly aftertouch through its hook
  local ch = synth.channel(1)
  if ch == "omni" then ch = 1 end
  if type(ch) == "number" then
    local found = false
    for _, tg in ipairs(expression.tgs(ch)) do found = found or tg == 1 end
    check(found, "expression.tgs: TG 1 on its channel")
    expression.poly_pressure(6)
    hooks.run("midi.poly_aftertouch", ch, 60, 127)
    v = voice_of(60)
    check(v and near(v.gain, 10 ^ (6 / 20), 1e-3), "poly pressure: +6 dB at full")
    hooks.run("midi.poly_aftertouch", ch, 60, 0)
    v = voice_of(60)
    check(v and near(v.gain, 1, 1e-6), "poly pressure: none at 0")
    expression.poly_pressure(nil)
    hooks.run("midi.poly_aftertouch", ch, 60, 127)
    v = voice_of(60)
    check(v and near(v.gain, 1, 1e-6), "poly pressure off")
  else
    h:add("TG 1 has no channel")
  end

  N.md_tg_control(1, targets.Control.panic, 0)
  wait_ms(10)
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
