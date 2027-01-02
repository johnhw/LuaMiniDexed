-- Test of performance.tails: a chord in a long reverb, and a performance with no note in it loaded after that. Run with the
-- console command "test tails".
--
--   off        nothing is heard once the next one is there
--   on         the reverb rings on through the load, and goes over to the next one's: with the same
--              reverb it dies away by itself, with none it is gone
--   notes      none goes on in either, and the next note is as loud as before
--
-- It listens to the output's peak. Puts the performance back as it was.

local N = require "native"
local S = require "synth"
local performance = require "performance"

local M = {}

local function us() return tonumber(N.md_clock_us()) end

function M.run(log)
  local check = require("tests.check").new(log)
  local modmatrix = require "modmatrix"
  local function passes(ms, done)
    local limit = us() + ms * 1000
    repeat
      N.md_watchdog_kick()
      modmatrix.run()
      performance.tick()
      if done and done() then return true end
    until us() > limit
    return not done
  end
  local function peak(ms)
    N.md_audio_peak(1, 1)
    passes(ms)
    return tonumber(N.md_audio_peak(1, 1))
  end
  local function dB(x) return 20 * math.log10(math.max(x, 1e-9)) end
  local function one(level, echoes)
    return { effects = { reverb = { size = 0.95, level = level }, delay = { level = echoes, feedback = 0.8 } },
      tg = { { channel = 1, reverb_send = 99, delay_send = 99, volume = 100 } } }
  end
  local was, tails, fade = performance.capture(), performance.tails, performance.fade_ms
  performance.fade_ms = 20

  -- a chord, and the next one loaded: the output's peak before, just after the load, and two seconds later
  local function change(on, level, echoes)
    performance.tails = on
    check("loaded", performance.apply_table(one(echoes and 0 or 0.6, echoes or 0)) and passes(10000, function() return not performance.busy() end), true)
    for _, key in ipairs { 48, 55, 64 } do S.note_on(1, key, 110) end
    passes(600)
    local before = dB(peak(100))
    check("the next one", performance.apply_table(one(level, echoes or 0)) and passes(10000, function() return not performance.busy() end), true)
    passes(30)
    local after = dB(peak(100))
    check("no note goes on", S.voice_count(1), 0)
    passes(1500)                -- (a big reverb: 1 dB in 0.8 s was a near thing, once missed on a Pi)
    local later = dB(peak(100))
    N.md_fx_clear()             -- (the note alone: what rings on may be as loud as it is)
    S.note_on(1, 60, 110)
    passes(50)
    local note = dB(peak(300))
    S.note_off(1, 60)
    log(("tails %s, reverb %g, echoes %g: %.0f dB, then %.0f, later %.0f; a note %.0f"):format(tostring(on), level, echoes or 0, before, after, later, note))
    return before, after, later, note
  end
  local ok, err = pcall(function()
    local before, after, _, note = change(false, 0.6)
    check("off: silent after the load", after < before - 45, true)
    local before2, after2, later2, note2 = change(true, 0.6)
    check("on: the reverb rings on", after2 > before2 - 30, true)
    check("and dies away", later2 < after2 - 1, true)
    check("the next note is as loud", math.abs(note2 - note) < 3, true)
    local before4, after4 = change(true, 0, 1)
    check("on: the echoes go on", after4 > before4 - 30, true)
    local _, after3, later3 = change(true, 0)
    check("to one with no reverb: gone", later3 < after3 - 20 or later3 < -80, true)
  end)
  performance.tails, performance.fade_ms = tails, fade
  S.silence(1)
  performance.apply_table(was)
  passes(10000, function() return not performance.busy() end)
  assert(ok, err)
  return check.done()
end

return M
