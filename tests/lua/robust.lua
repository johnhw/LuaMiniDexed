-- Test of the features a user with no serial console or compiler relies
-- on: velocity layers (velocity_low, velocity_high), the operators on kept
-- in a performance (ops_on, a voice table's on fields), voices saved as
-- voice tables (patch.text), action lists, and the problems list
-- (fault.problems, the menu's Problems). Run with the console command
-- "test robust". Each check logs a line only if it fails; the hash covers
-- every check's name and result. The times taken are logged, not hashed.
-- Leaves TG 1 as it was (its voice reloaded), the output unmuted.

local ffi = require "ffi"
local N = require "native"
local S = require "synth"
local midi = require "midi"
local patch = require "patch"
local perffile = require "perffile"
local performance = require "performance"
local actions = require "actions"
local fault = require "fault"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

function M.run(log)
  local h = hash.new()
  local count, failed = 0, 0
  local function check(name, got, want)
    count = count + 1
    if got ~= want then
      failed = failed + 1
      log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
    h:add(name):add(tostring(got))
  end

  local saved = {}
  for _, k in ipairs { "channel", "velocity_low", "velocity_high", "bank", "voice" } do
    saved[k] = S.get(1, k)
  end

  -- Velocity layers: TG 1 alone on channel 16
  for t = 2, S.tg_count() do
    if S.channel(t) == 16 then saved["ch" .. t] = 16; S.set(t, "channel", "off") end
  end
  S.set(1, "channel", 16)
  local function down()
    wait_ms(20)
    return select(2, S.voice_count(1))
  end
  local function strike(v)
    midi.input(nil, 0x9F, 60, v)
    local d = down()
    midi.input(nil, 0x8F, 60, 0)
    wait_ms(5)
    return d
  end
  S.set(1, "velocity_low", 100)
  check("layer: soft note not played", strike(50), 0)
  check("layer: hard note played", strike(110), 1)
  check("layer: edge played", strike(100), 1)
  S.set(1, "velocity_low", 1)
  S.set(1, "velocity_high", 99)
  check("layer: hard note not played", strike(110), 0)
  check("layer: soft note played", strike(99), 1)
  -- a note off always gets through, whatever the range now
  midi.input(nil, 0x9F, 62, 60)
  check("layer: held", down(), 1)
  S.set(1, "velocity_high", 10)
  midi.input(nil, 0x9F, 62, 0)  -- (a note on of velocity 0 is a note off)
  check("layer: released past the range", down(), 0)
  S.set(1, "velocity_low", 200)
  check("layer: low held to 127", S.get(1, "velocity_low"), 127)
  S.set(1, "velocity_high", -5)
  check("layer: high held to 1", S.get(1, "velocity_high"), 1)
  S.set(1, "velocity_low", saved.velocity_low)
  S.set(1, "velocity_high", saved.velocity_high)
  N.md_tg_control(1, 3, 0)              -- (panic)

  -- The operators on: the menu's (a voice parameter), kept by a save
  S.set(1, "bank", 1)
  S.set(1, "voice", 1)
  check("ops_on: all", S.get(1, "ops_on"), 63)
  S.voice_set(1, "op3.on", 0)
  check("ops_on: OP3 off", S.get(1, "ops_on"), 63 - 8)
  local t = patch.get(1)
  check("patch.get: OP3 off", t.ops[3].on, false)
  check("patch.get: OP1 on", t.ops[1].on, true)
  local t0 = fault.clock()
  local root = performance.capture()
  log(("capture: %d us"):format(fault.clock() - t0))
  check("capture: hex", type(root.tg[1].voice_data), "string")
  check("capture: ops_on", root.tg[1].ops_on, 55)
  -- as a save writes it
  local text = perffile.serialize(perffile.parse(root, 1), 1)
  local tg1 = perffile.run(text, "robust").tg[1]
  check("saved: a voice table", type(tg1.voice_data), "table")
  check("saved: OP3 off in it", type(tg1.voice_data) == "table" and tg1.voice_data.ops[3].on, false)
  check("saved: OP1 not written", type(tg1.voice_data) == "table" and tg1.voice_data.ops[1].on, nil)
  check("saved: no ops_on line", tg1.ops_on, nil)
  local p = perffile.parse({ tg = { tg1 } }, 1)
  check("read back: ops_on", p.tg[1].ops_on, 55)
  S.set(1, "voice", 2)
  check("a voice load: all on", S.get(1, "ops_on"), 63)
  -- a voice table's on fields, set by a performance
  S.set(1, "voice_data", p.tg[1].voice_data)
  S.set(1, "ops_on", p.tg[1].ops_on)
  check("applied: OP3 off", S.voice_get(1, "op3.on"), 0)
  check("applied: OP2 on", S.voice_get(1, "op2.on"), 1)
  S.set(1, "ops_on", 63)

  -- Every voice of bank 1 as a voice table, read back the same
  local buf = ffi.new("uint8_t[156]")
  local tables, longest = 0, 0
  for v = 1, 32 do
    S.set(1, "voice", v)
    N.md_tg_voice_get(1, buf)
    buf[155] = 63
    local t1 = fault.clock()
    local text = patch.text(buf, nil, "\t\t\t")
    longest = math.max(longest, fault.clock() - t1)
    if text then tables = tables + 1 end
  end
  check("bank 1: voice tables", tables, 32)
  log(("patch.text: at most %d us"):format(longest))

  -- Action lists
  N.md_mute(0)
  check("list: runs", actions.run({ "mute", "mute" }), true)
  check("list: each in turn", N.md_mute(-1), 0)
  local ok, missing = actions.run({ "mute", "no_such", "mute", "also_not" })
  check("list: missing", tostring(ok) .. " " .. tostring(missing), "nil no action no_such")
  check("list: the rest ran", N.md_mute(-1), 0)
  check("list: empty", actions.run({}), true)
  N.md_mute(0)

  -- The problems list: kept, capped, the first kept
  local keep, problems, n0 = fault.KeepProblems, fault.problems, fault.problem_count
  fault.problems = {}
  fault.KeepProblems = 4
  for i = 1, 10 do fault.warn("robust", "problem " .. i .. "\nsecond line") end
  check("problems: capped", #fault.problems, 4)
  check("problems: the first kept", fault.problems[1].text, "problem 1")
  check("problems: the latest", fault.problems[4].text, "problem 10")
  check("problems: counted", fault.problem_count - n0, 10)
  fault.KeepProblems = 0
  fault.warn("robust", "none kept")
  check("problems: none kept", #fault.problems, 0)
  fault.problems, fault.KeepProblems = problems, keep

  -- A bank change with a performance asked for meanwhile, and the
  -- first performance asked for with no bank change: the requests end
  -- (busy held the menus and the console for good)
  local function settle()               -- (a load fades out first: up to 5 s)
    local t0 = N.md_clock_us()
    while N.md_clock_us() - t0 < 5e6 do
      if not performance.busy() then return true end
      performance.tick()
      N.md_watchdog_kick()
    end
    return false
  end
  check("requests: idle", settle(), true)
  performance.bank_select(1)
  performance.first()
  performance.select(2)
  check("requests: bank and select end", settle(), true)
  check("requests: the select wins", performance.current(), 2)
  performance.first()
  check("requests: first alone", performance.busy(), false)
  performance.bank_select(1)
  performance.first()
  check("requests: bank, then the first", settle(), true)
  check("requests: the first loaded", performance.current(), 1)

  -- Restore TG 1
  S.set(1, "bank", saved.bank)
  S.set(1, "voice", saved.voice)
  S.set(1, "channel", saved.channel)
  for t = 2, S.tg_count() do
    if saved["ch" .. t] then S.set(t, "channel", saved["ch" .. t]) end
  end
  N.md_tg_control(1, 3, 0)

  log(("robust: %d checks, %d failed"):format(count, failed))
  log(("test robust: hash %s"):format(h:hex()))
  return failed == 0
end

return M
