-- Test of fewer voices while playing (md_voices_set: cpuguard.lua's cap, the
-- adapter's SetVoices) and of a TG's own polyphony. Run with the console
-- command "test voiceguard".
--
-- TG 0 plays 6 notes and releases 3 of them, then the voices are capped
-- at 4: the 3 held notes stay, with the loudest released one; the others
-- stop (fading over a block). Then down to 2 of the held, and a new note
-- still plays. Then no cap again. Then TG 0's polyphony: 3 is 3 voices
-- (under the cap, 2), 0 is engine.polyphony. Leaves TG 0 silent.

local N = require "native"
local synth = require "synth"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

-- TG 0's notes playing: { [note] = "down" or "released" }, and how many
local function playing()
  local out, n = {}, 0
  for i = 1, N.md_tg_voices(1) do
    local v = synth.voice_info(1, i)
    if v and v.note >= 0 and v.sounding then
      out[v.note] = v.down and "down" or "released"
      n = n + 1
    end
  end
  return out, n
end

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

  -- (the CPU guard off meanwhile: on a Pi just started its own cap may be on)
  local guard = require "cpuguard"
  guard.stop()
  local full = N.md_tg_voices(1)                -- engine.polyphony
  if full < 8 then
    h:add("too few voices")
    log("hash " .. h:hex())
    return true
  end
  check(N.test.md_voices_get() == 64, "no cap")
  N.md_tg_control(1, 3, 0)              -- panic
  wait_ms(10)
  for note = 60, 65 do N.md_tg_keydown(1, note, 100) end
  wait_ms(20)
  for note = 60, 62 do N.md_tg_keyup(1, note) end  -- released, in their tails
  wait_ms(20)
  local p, n = playing()
  check(n == 6, "6 notes")

  N.md_voices_set(4)
  check(N.test.md_voices_get() == 4 and N.md_tg_voices(1) == 4, "4 voices")
  wait_ms(20)
  p, n = playing()
  check(n == 4 and p[63] == "down" and p[64] == "down" and p[65] == "down", "the held notes kept")
  local released = 0
  for note = 60, 62 do if p[note] then released = released + 1 end end
  check(released == 1, "one released note kept")

  N.md_voices_set(2)
  wait_ms(20)
  p, n = playing()
  check(n == 2, "2 voices: 2 notes")
  local held = 0
  for note = 63, 65 do if p[note] == "down" then held = held + 1 end end
  check(held == 2, "2 of the held notes kept")

  N.md_tg_keydown(1, 70, 100)
  wait_ms(20)
  p = playing()
  check(p[70] == "down", "a new note plays")

  N.md_voices_set(64)
  check(N.test.md_voices_get() == 64 and N.md_tg_voices(1) == full, "no cap again")
  N.md_tg_keydown(1, 72, 100)
  wait_ms(20)
  p, n = playing()
  check(p[72] == "down" and n >= 3, "more voices again")

  -- a TG's own polyphony
  N.md_tg_control(1, 3, 0)
  wait_ms(10)
  synth.set(1, "polyphony", 3)
  check(N.md_tg_voices(1) == 3 and synth.get(1, "polyphony") == 3, "polyphony 3")
  wait_ms(10)
  for note = 60, 65 do N.md_tg_keydown(1, note, 100) end
  wait_ms(20)
  p, n = playing()
  local seen = {}
  for note, how in pairs(p) do seen[#seen + 1] = note .. how end
  table.sort(seen)
  log("polyphony 3: " .. n .. " notes: " .. table.concat(seen, " "))
  check(n == 3 and p[65] == "down", "3 notes, the last among them")
  N.md_voices_set(2)
  check(N.md_tg_voices(1) == 2, "under the cap: 2")
  N.md_voices_set(64)
  check(N.md_tg_voices(1) == 3, "no cap: 3")
  synth.set(1, "polyphony", 0)
  check(N.md_tg_voices(1) == full, "polyphony 0: engine.polyphony")
  check(N.md_tg_voices(2) == full, "TG 2 as it was")

  N.md_tg_control(1, 3, 0)
  local config = require "config"
  if config.current then guard.configure(config.current) end
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
