-- Test of the responses (lua/response.lua; Synth_Dexed
-- cores/dexed/patches/synth-dexed-curves.diff). Run with the console command "test
-- response".
--
-- The shapes and the tables (and errors); velocity through TG 0's
-- response (the note as applied, md_test_tg_applied); the mod wheel's
-- response in the engine (md_test_tg_modulation), and back to linear. The
-- hash covers each check's name and result. Leaves TG 0 linear and silent.

local ffi = require "ffi"
local N = require "native"
local synth = require "synth"
local midi = require "midi"
local targets = require "targets"
local response = require "response"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

local applied = ffi.new("uint32_t[64]")
-- The velocity of TG 0's last key down applied, or nil
local function last_velocity()
  local total = N.test.md_test_tg_applied(1, applied, 64)
  local n = math.min(total, 32)
  for i = n - 1, 0, -1 do
    local e = applied[2 * i]
    if bit.rshift(e, 16) == 0 then return bit.band(e, 255) end
  end
end
-- The same, once it is v or after 200 ms (a key down is applied at the
-- next block: in QEMU up to about 10 ms later)
local function velocity_once(v)
  local t = N.md_clock_us()
  while last_velocity() ~= v and N.md_clock_us() - t < 200000 do end
  return last_velocity()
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

  -- shapes
  check(response.table("linear") == nil and response.table(nil) == nil, "linear: no table")
  local soft, hard, s = response.table("soft"), response.table("hard"), response.table("s-curve")
  check(soft[0] == 0 and soft[127] == 127 and soft[64] > 64, "soft: more at the low end")
  check(hard[0] == 0 and hard[127] == 127 and hard[64] < 64, "hard: more at the high end")
  check(s[32] < 32 and s[96] > 96 and s[0] == 0 and s[127] == 127, "s-curve")
  local p = response.table({ { 0, 0 }, { 64, 100 }, { 127, 127 } })
  check(p[0] == 0 and p[32] == 50 and p[64] == 100 and p[127] == 127, "points")
  local q = response.table({ { 10, 20 }, { 100, 90 } })
  check(q[0] == 20 and q[10] == 20 and q[100] == 90 and q[127] == 90, "points: flat outside")
  local pw = response.table({ power = 2 })
  check(pw[64] == math.floor(127 * (64 / 127) ^ 2 + 0.5), "power")
  local bad = 0
  for _, v in ipairs { "loud", "", { power = "x" }, { power = -1 }, { { 1, 2 } },
           { { 50, 0 }, { 40, 127 } }, { { 0, 0 }, { 200, 127 } }, 7,
           { { 0, 0 }, { 127, 127 }, interp = "smooth" }, { power = 2, { 0, 0 } } } do
    local t, err = response.table(v)
    if t == nil and err then bad = bad + 1 end
  end
  check(bad == 10, "not responses: errors")
  check(not response.set(1, "pitch", "soft"), "not a source")
  local c = response.table({ { 0, 0 }, { 64, 100 }, { 127, 127 }, interp = "cubic" })
  check(c[0] == 0 and c[64] == 100 and c[127] == 127 and c[32] > 50, "cubic: through the points, smooth")
  local st = response.table({ { 0, 10 }, { 64, 100 }, interp = "step" })
  check(st[0] == 10 and st[63] == 10 and st[64] == 100 and st[127] == 100, "step")
  check(response.define("test-gentle", { { 0, 10 }, { 127, 127 } }) and response.table("test-gentle")[0] == 10
        and response.Shapes[#response.Shapes] == "test-gentle", "define")
  check(not response.define("test-bad", { { 0, 10 } }), "define: two points or more")
  local foot = { { 0, 0 }, { 64, 127 }, interp = "cubic" }
  local ok = response.set(1, "foot_control", foot)
  foot[2][2] = 1                                -- the caller's table: not kept
  local got = response.get(1, "foot_control")
  check(ok and got.interp == "cubic" and got[2][1] == 64 and got[2][2] == 127, "a table, copied")
  response.set(1, "foot_control", "linear")
  response.Named["test-gentle"] = nil
  table.remove(response.Shapes)

  -- velocity, in Lua, per TG
  local ch = synth.channel(1)
  if ch == "omni" then ch = 1 end
  if type(ch) == "number" then
    ch = ch - 1                 -- (in the status byte)
    N.md_tg_control(1, targets.Control.panic, 0)
    check(response.set(1, "velocity", { { 0, 0 }, { 127, 64 } }), "velocity set")
    check(response.get(1, "velocity")[2][2] == 64, "velocity get")
    midi.play(0x90 + ch, 60, 100)
    check(velocity_once(50) == 50, "velocity 100 plays 50")
    midi.play(0x90 + ch, 61, 1)
    check(velocity_once(1) == 1, "velocity 1 still plays")
    midi.play(0x80 + ch, 60, 0)
    midi.play(0x80 + ch, 61, 0)
    response.set(1, "velocity", "linear")
    midi.play(0x90 + ch, 62, 100)
    check(velocity_once(100) == 100 and response.get(1, "velocity") == "linear", "linear again")
    midi.play(0x80 + ch, 62, 0)
  else
    h:add("TG 1 has no channel")
  end

  -- the mod wheel, in the engine: to pitch, range 99
  local Switches = { "mod_wheel.pitch", "mod_wheel.amplitude", "mod_wheel.eg_bias" }
  local range, switches = synth.get(1, "mod_wheel.range"), {}
  for i, path in ipairs(Switches) do switches[i] = synth.get(1, path) end
  synth.set(1, "mod_wheel.range", 99)
  for i, path in ipairs(Switches) do synth.set(1, path, i == 1) end     -- to pitch only
  N.md_tg_control(1, targets.Control.mod_wheel, 127)
  N.md_tg_control(1, targets.Control.refresh, 0)
  wait_ms(10)
  local function pitch_mod() return bit.rshift(N.test.md_test_tg_modulation(1), 16) end
  local full = pitch_mod()
  check(full == 125, "wheel full: 125")
  response.set(1, "mod_wheel", { { 0, 0 }, { 127, 64 } })
  wait_ms(10)
  check(pitch_mod() == 63, "through its response: 63")
  response.set(1, "mod_wheel", "linear")
  wait_ms(10)
  check(pitch_mod() == full, "linear again")
  N.md_tg_control(1, targets.Control.mod_wheel, 0)
  N.md_tg_control(1, targets.Control.refresh, 0)
  synth.set(1, "mod_wheel.range", range)
  for i, path in ipairs(Switches) do synth.set(1, path, switches[i]) end

  N.md_tg_control(1, targets.Control.panic, 0)
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
