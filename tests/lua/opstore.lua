-- Test of the operators' extension in Lua (notes/waves.md, step
-- 4): voice tables (patch.lua), the voice paths (synth.voice_get/set),
-- performances (the ops setting, a voice table's extension), checkpoints,
-- and the nearest DX7 frequency kept in the voice. Run with the console
-- command "test opstore".
--
-- Leaves TG 1 and 2 with the voices they had, without an extension.

local ffi = require "ffi"
local N = require "native"
local synth = require "synth"
local patch = require "patch"
local perf = require "perffile"
local performance = require "performance"
local checkpoint = require "checkpoint"
local tx81z = require "tx81z"
local voices = require "voices"
local waves = require "waves"
local hash = require "tests.hash"

local M = {}

local function settle()
  local limit = N.md_clock_us() + 5000000
  while performance.busy() and N.md_clock_us() < limit do
    N.md_watchdog_kick()
    performance.tick()
  end
  return not performance.busy()
end

local ExtSize = voices.ExtSize

-- A TG's extension as text ("" if none)
local function ext_text(tg)
  local ext, any = synth.voice_ext(tg)
  if not any then return "" end
  local out = {}
  for i = 0, 6 * ExtSize - 1 do out[#out + 1] = tostring(ext[i]) end
  return table.concat(out, " ")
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

  settle()
  local saved = { synth.tg_state(1).bank, synth.tg_state(1).voice }
  local saved2 = { synth.tg_state(2).bank, synth.tg_state(2).voice }

  -- A voice table with an extension
  local t = patch.get(1)
  t.name = "EXT TEST"
  t.ops[1].wave = "W5"
  t.ops[1].eg_shift = 24
  t.ops[2].tx81z = { mode = "ratio", coarse = 11, fine = 0 }    -- 2 x 1.570: 3.14
  t.ops[3].tx81z = { mode = "fixed", coarse = 8, fine = 4, range = 2 }  -- (32 + 4) x 4 Hz
  t.ops[4].amount_velocity = 3
  local v, ext = patch.from_table(t)
  check(v ~= nil and ext ~= nil, "from_table: a voice and its extension")
  check(ext[0] == 4 and ext[8] == 2, "OP1: W5, EG shift 24 dB")
  check(ext[ExtSize + 4] == 1 and ext[ExtSize + 5] == 11, "OP2: TX81Z ratio")
  check(ext[2 * ExtSize + 4] == 2 and ext[2 * ExtSize + 7] == 2, "OP3: TX81Z fixed")
  -- the nearest DX7 frequency in the bytes (OP6 first: OP2 at 4 * 21)
  check(v[4 * 21 + 17] == 0 and v[4 * 21 + 18] == 2 and v[4 * 21 + 19] == 57,
        "OP2's DX7 bytes: 2 x 1.57, the nearest to 3.140")
  check(v[3 * 21 + 17] == 1 and v[3 * 21 + 18] == 2 and v[3 * 21 + 19] == 16,
        "OP3's DX7 bytes: fixed 144.5 Hz, the nearest to 144")
  local back = patch.to_table(v, ext)
  check(back.ops[1].wave == "W5" and back.ops[1].eg_shift == 24 and back.ops[4].amount_velocity == 3
        and back.ops[2].tx81z.mode == "ratio" and back.ops[2].tx81z.coarse == 11
        and back.ops[3].tx81z.range == 2 and back.ops[5].wave == nil and back.ops[6].tx81z == nil,
        "to_table: the extension's fields, only where set")
  local v2, ext2 = patch.from_table(back)
  check(v2 and ffi.string(v2, 156) == ffi.string(v, 156)
        and ffi.string(ext2, 6 * ExtSize) == ffi.string(ext, 6 * ExtSize), "a round trip")
  local plain, none = patch.from_table(patch.to_table(v))
  check(plain and none == nil, "without its extension: a DX7 voice")

  for _, case in ipairs {
    { { ops = { { wave = true } } }, "ops[1].wave" },
    { { ops = { nil, { eg_shift = 30 } } }, "ops[2].eg_shift" },
    { { ops = { { tx81z = { coarse = 64 } } } }, "ops[1].tx81z.coarse" },
    { { ops = { { tx81z = { mode = "both" } } } }, "ops[1].tx81z.mode" },
    { { ops = { { tx81z = { fin = 2 } } } }, "ops[1].tx81z.fin" },
    { { ops = { { amount_velocity = 8 } } }, "ops[1].amount_velocity" },
  } do
    local r, e = patch.from_table(case[1])
    check(r == nil and e and e:find(case[2], 1, true) == 1, "error: " .. case[2])
  end
  -- a wave no wave has (a script's not loaded): the sine, the rest kept
  local _, uext = patch.from_table { ops = { { wave = "nosuch", teeth = 3, eg_shift = 24 }, { wave = 120 } } }
  check(uext and uext[voices.ExtWave] == 0 and uext[voices.ExtEgShift] == 2
        and uext[ExtSize + voices.ExtWave] == 0, "a wave no wave has: the sine, the rest kept")

  -- Into a TG, and back
  check(patch.set(1, t), "set")
  local got = patch.get(1)
  check(got.name == "EXT TEST" and got.ops[1].wave == "W5" and got.ops[3].tx81z.coarse == 8,
        "get: as set")
  local e1 = ext_text(1)
  check(e1 ~= "", "the TG has the extension")

  -- The voice paths
  check(synth.voice_get(1, "op1.wave") == 4 and synth.voice_get(1, "op1.eg_shift") == 2,
        "voice_get: the extension's")
  synth.voice_set(1, "op5.wave", 7)
  synth.voice_set(1, "op5.tx81z.mode", 1)
  synth.voice_set(1, "op5.tx81z.coarse", 63)            -- 15 x 1.731: 25.95
  check(synth.voice_get(1, "op5.wave") == 7 and synth.voice_get(1, "op5.tx81z.coarse") == 63,
        "voice_set: the extension's")
  check(synth.voice_get(1, "op5.mode") == 0 and synth.voice_get(1, "op5.coarse") == 22
        and synth.voice_get(1, "op5.fine") == 18, "voice_set: the DX7's nearest frequency (25.96 for 25.97)")
  synth.voice_set(1, "op5.eg_shift", 9)
  check(synth.voice_get(1, "op5.eg_shift") == 3, "voice_set: held to the range")
  local level = synth.voice_get(1, "op1.level")
  synth.voice_set(1, "op1.level", 300)          -- (not 300 % 256 = 44)
  local high = synth.voice_get(1, "op1.level")
  synth.voice_set(1, "op1.level", -1)
  check(high == 99 and synth.voice_get(1, "op1.level") == 0, "voice_set: held to the range, not wrapped")
  synth.voice_set(1, "op1.level", level)
  check(voices.field_max(voices.OpField["wave"]) == waves.max_id(), "the waves' range")
  -- a new wave: its parameters' defaults; bytes past a wave's ranges
  -- are held to them in a table
  synth.set_wave(1, 6, "even", { amount = 99 })
  synth.voice_set(1, "op6.wave", waves.find("res").id)
  local _, prm = synth.wave(1, 6)
  check(prm.centre == 4 and prm.width == 20, "voice_set: a new wave's defaults")
  synth.voice_set(1, "op6.p1", 99)
  local o6 = patch.op_ext_to_table(synth.voice_ext(1) + 5 * ExtSize)
  check(o6.centre == waves.MaxHarmonics and patch.ops_to_ext { [6] = o6 } ~= nil,
        "a table: held to the wave's ranges")
  synth.voice_set(1, "op6.wave", 0)

  -- Every TX81Z ratio and fixed frequency has a DX7 one near it
  local worst_ratio, worst_hz = 0, 0
  for c = 0, 63 do
    for f = 0, 15 do
      local r = tx81z.frequency(tx81z.System.ratio, c, f)
      local _, dc, df = tx81z.nearest_dx7(0, r)
      local dx = (dc == 0 and 0.5 or dc) * (1 + df / 100)
      worst_ratio = math.max(worst_ratio, math.abs(math.log(dx / r)))
      for range = 0, 7 do
        local hz = tx81z.frequency(tx81z.System.fixed, c, f, range)
        if hz <= 9772 then              -- (the DX7's highest)
          local _, fc, ff = tx81z.nearest_dx7(1, hz)
          worst_hz = math.max(worst_hz, math.abs(math.log(10 ^ (fc + ff / 100) / hz)))
        end
      end
    end
  end
  log(("nearest DX7: ratios within %.2f%%, fixed within %.2f%%"):format(
    (math.exp(worst_ratio) - 1) * 100, (math.exp(worst_hz) - 1) * 100))
  check(worst_ratio < math.log(1.0051) and worst_hz < math.log(1.0116),
        "nearest DX7: within half a step")

  -- A voice change resets it; a load with none too
  synth.voice_select(1, saved[2])
  check(ext_text(1) == "", "a program change: no extension")
  patch.set(1, t)
  synth.voice_load(1, (patch.from_table(t)))
  check(ext_text(1) == "", "a DX7 voice load: none")

  -- Performances: the TG's ops
  patch.set(1, t)
  local cap = performance.capture()
  local ops = cap.tg[1].ops
  check(type(ops) == "table" and ops[1].wave == "W5" and ops[3].tx81z.mode == "fixed"
        and ops[5] == nil and ops[6] == nil, "capture: the TG's ops")
  check(cap.tg[2].ops == nil or next(cap.tg[2].ops) == nil, "capture: a TG without")
  local text = perf.serialize(cap, N.md_tg_count())
  if text then
    local root = require("datafile").run(text, "perf", {})
    local p, _, warnings = perf.parse(root, N.md_tg_count())
    check(#warnings == 0 and p.tg[1].ops[1].wave == "W5", "a performance file: read back")
  end
  synth.voice_select(1, saved[2])
  check(ext_text(1) == "", "cleared")
  performance.apply_table(cap)
  check(settle(), "apply: done")
  check(ext_text(1) == e1, "apply: the extension back")

  -- perf.parse: a voice table's extension becomes ops; ops checked
  local p, _, warnings = perf.parse({ tg = {
    { voice_data = t },
    { ops = { [2] = { wave = "W3" }, [7] = { wave = "W2" } } },
    { ops = { [1] = { level = 3 } } },
    { voice_data = t, ops = { [6] = { wave = "W2" } } },
  } }, 4)
  check(p.tg[1].voice_data ~= "" and p.tg[1].ops[1].wave == "W5" and p.tg[1].ops[3].tx81z.range == 2,
        "parse: a voice table's extension as ops")
  check(next(p.tg[2].ops) == nil and next(p.tg[3].ops) == nil, "parse: bad ops are the default")
  check(p.tg[4].ops[6].wave == "W2" and p.tg[4].ops[1] == nil, "parse: ops over the voice table's")
  local w = table.concat(warnings, "; ")
  check(#warnings == 3 and w:find("tg[2].ops", 1, true) and w:find("tg[3].ops", 1, true)
        and w:find("tg[4].voice_data", 1, true), "parse: warned: " .. w)

  -- Checkpoints keep it
  patch.set(2, t)
  local cp = checkpoint.take()
  synth.voice_select(2, saved2[2])
  check(ext_text(2) == "", "checkpoint: cleared")
  check(checkpoint.restore(cp) and settle(), "checkpoint: restored")
  check(ext_text(2) == e1, "checkpoint: the extension back")

  -- Unison copies it with the voice (synth.voice_load with an extension)
  local voice = ffi.new("uint8_t[156]")
  N.md_tg_voice_get(1, voice)
  synth.voice_load(2, voice, (synth.voice_ext(1)))
  check(ext_text(2) == ext_text(1), "a whole voice copied")

  synth.bank_select(1, saved[1]); synth.voice_select(1, saved[2])
  synth.bank_select(2, saved2[1]); synth.voice_select(2, saved2[2])
  check(ext_text(1) == "" and ext_text(2) == "", "left without")
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
