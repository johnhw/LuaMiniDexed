-- Test of the DX7's voice as its store keeps it (src/cores/dexed/lua/dx7store.lua): the
-- description (core.lua) says what the engine and INIT VOICE have, and whatever changes a
-- voice, what Lua has of it is what the engine plays. "test dx7store".

local ffi = require "ffi"
local N = require "native"
local S = require "synth"
local core = require("cores").first
local corespec = require "corespec"
local dx7 = require "dx7store"
local patch = require "patch"
local targets = require "targets"
local voices = require "voices"
local waves = require "waves"
local hash = require "tests.hash"

local M = {}
local ExtSize, AllExt = voices.ExtSize, 6 * voices.ExtSize

function M.run(log)
  local h, failed = hash.new(), 0
  local function check(ok, what, more)
    h:add(what)
    if not ok then
      failed = failed + 1
      log(("FAILED %s: %s"):format(what, tostring(more)))
    end
  end
  local saved, saved_ext = S.voice_bytes(1), (S.voice_ext(1))

  -- What the engine has of TG 1's voice against what Lua has: the first place that differs
  local engine, ext, op_ext = ffi.new("uint8_t[?]", voices.VoiceSize), ffi.new("uint8_t[?]", AllExt), ffi.new("uint8_t[?]", ExtSize)
  local function differs(mine, mine_ext)
    N.md_tg_voice_get(1, engine)
    mine, mine_ext = mine or S.voice_bytes(1), mine_ext or (S.voice_ext(1))
    for i = 0, voices.VoiceSize - 1 do
      if engine[i] ~= mine[i] then return ("byte %d: %d, the engine %d"):format(i, mine[i], engine[i]) end
    end
    for op = 1, 6 do
      N.md_tg_op_ext_get(1, op, op_ext)
      for i = 0, ExtSize - 1 do
        local x = mine_ext[(op - 1) * ExtSize + i]
        if op_ext[i] ~= x then return ("OP%d's extension, %d: %d, the engine %d"):format(op, i, x, op_ext[i]) end
      end
    end
  end

  -- The description: its defaults are INIT VOICE's, its ranges the engine's
  local params, by = corespec.params(core.spec.voice)
  local init, bad = dx7.fresh(), nil
  local count, bytes = 0, {}
  for _, p in ipairs(params) do
    count = count + 1
    if dx7.get(init, p.path) ~= p.default then bad = bad or ("%s: %s"):format(p.path, tostring(dx7.get(init, p.path))) end
  end
  check(not bad, "each default is INIT VOICE's", bad)
  for _, p in ipairs(params) do
    local op = p.n or 0
    local f = op > 0 and voices.OpField[p.row[1]] or voices.VoiceField[p.path]
    local most = f.ext and N.md_op_ext_max(f[2]) or voices.field_max(f)
    local mine = p.row.min and p.row.max - p.row.min or p.row.choices and #p.row.choices - 1 or 1
    if p.row[2] ~= "string" and most ~= mine then bad = bad or ("%s: %d, the engine's %d"):format(p.path, mine, most) end
    bytes[(f.ext and "ext" or "") .. (f.ext and math.max(op, 1) or op) .. "." .. f[2]] = true
  end
  check(not bad, "each range is the engine's", bad)
  local places = 0
  for _ in pairs(bytes) do places = places + 1 end
  check(count == 6 * (#voices.OpFields + #voices.ExtFields) + #voices.VoiceFields + #voices.VoiceExtFields and places == count,
    "every field of a voice, each in a place of its own", count .. " " .. places)

  -- Each parameter at its ends, through its target
  S.voice_load(1, voices.InitVoice)
  check(not differs(), "INIT VOICE loaded", differs())
  for _, p in ipairs(params) do
    local t, why = targets.find("tg1." .. (p.n and "" or "voice.") .. p.path)
    if not t then bad = bad or why
    else
      for _, v in ipairs { t.max, t.min } do
        t.set(1, v)
        if t.get(1) ~= v then bad = bad or ("%s: %d is %s"):format(p.path, v, tostring(t.get(1))) end
        local d = differs()
        if d then bad = bad or ("%s = %d: %s"):format(p.path, v, d) end
      end
    end
    N.md_watchdog_kick()
  end
  check(not bad, "every parameter, set to its ends: the engine has it", bad)

  -- A value by its name; one that is none
  check(targets.find("op2.wave").set(1, "W5") and S.voice_get(1, "op2.wave") == 4, "a wave by its name")
  check(targets.find("op2.wave").set(1, "no_such") == nil, "one that is not there: refused")
  check(targets.find("voice.lfo.wave").set(1, "sine") and S.voice_get(1, "lfo.wave") == 4, "a choice by its name")
  check(targets.find("op1.eg_shift").set(1, 2) and patch.get(1).ops[1].eg_shift == 24, "a choice of numbers, by its place")
  check(targets.find("voice.op1.level") ~= nil and targets.find("op7.level") == nil, "the operators' names")

  -- Anything done to it, in any order: a random walk, the same each time
  local seed = 7
  local function r(lo, hi)
    seed = (seed * 16807) % 2147483647
    return lo + seed % (hi - lo + 1)
  end
  local junk, junk_ext = ffi.new("uint8_t[?]", voices.VoiceSize), ffi.new("uint8_t[?]", AllExt)
  local function fill()
    for i = 0, voices.VoiceSize - 1 do junk[i] = r(0, 255) end
    for i = 0, AllExt - 1 do junk_ext[i] = r(0, 3) == 0 and r(0, 255) or 0 end
  end
  local copy = S.voice_copy(1)
  local dump = ffi.new("uint8_t[?]", voices.VoiceDumpSize)
  local steps = {
    { "voice_load", function() fill() S.voice_load(1, junk, r(0, 1) == 1 and junk_ext or nil) end },
    { "voice_update", function() fill() S.voice_update(1, junk, junk_ext) end },
    { "voice_set", function() local p = params[r(1, #params)] S.voice_set(1, p.path, r(-5, 200)) end },
    { "a target", function() local p = params[r(1, #params)] targets.find("voice." .. p.path).set(1, r(-30, 140)) end },
    { "set_wave", function() S.set_wave(1, r(1, 6), waves.List[r(1, #waves.List)].name, { amount = r(0, 99) }) end },
    { "op_mask", function() S.op_mask(1, r(0, 63)) end },
    { "op_ext", function() fill() S.op_ext(1, r(1, 6), junk_ext) end },
    { "a SysEx byte", function() S.sysex_voice_data(1, r(0, 154), r(0, 127)) end },
    { "an extension's", function() S.sysex_ext_param(1, r(1, 6), r(0, ExtSize - 1), r(0, 127)) end },
    { "a dump", function() S.voice_dump(1, dump) S.sysex_voice_load(1, dump) end },
    { "a bank's voice", function() S.load_bank_voice(1, 1, r(1, 32)) end },
    { "a name", function() S.set_voice_name(1, ("x"):rep(r(0, 12))) end },
    { "a copy", function() copy = S.voice_copy(1) end },
    { "put back", function() S.voice_paste(1, copy) end },
    { "an operator put back", function() S.voice_paste(1, copy, "op" .. r(1, 6)) end },
    { "through a table", function() patch.set(1, patch.get(1)) end },
    { "random", function() S.voice_random(1) end },
  }
  S.note_on(1, 60, 100)
  for i = 1, 1500 do
    local step = steps[r(1, #steps)]
    step[2]()
    local d = differs()
    if d then bad = ("step %d, %s: %s"):format(i, step[1], d) break end
    if i % 50 == 0 then N.md_watchdog_kick() end
  end
  check(not bad, "whatever is done to a voice: the engine has the same", bad)

  -- The same with parameters moved for now, as the matrix moves them (synth.voice_move): the engine
  -- has the voice with those in it, and Lua's voice has them not
  local by_name = { waves = true }
  local function as_heard()
    local v = dx7.of_bytes(S.voice_bytes(1), (S.voice_ext(1)), true)
    v.bytes[voices.OpsOn] = S.get(1, "ops_on")
    for _, p in ipairs(params) do
      local x = S.voice_applied(1, p.path)
      if not by_name[p.row.list] and x ~= S.voice_number(1, p.path) then
        if p.row[2] == "choice" then x = p.row.choices[x + 1] elseif p.row[2] == "bool" then x = x == 1 end
        dx7.set(v, p.path, x)
      end
    end
    v.bytes[voices.OpsOn] = 0
    return v.bytes, v.ext
  end
  local movable = {}
  local own = { mode = true, coarse = true, fine = true }       -- (on the TX81Z's frequencies the nearest to those: not heard)
  for _, p in ipairs(params) do
    if not by_name[p.row.list] and not own[p.row[1]] then movable[#movable + 1] = p end
  end
  local function move(p)
    local t = targets.find("voice." .. p.path)
    local get = t.get(1)
    t.move(1, r(0, 2) > 0 and r(t.min, t.max) or nil)
    if t.get(1) ~= get then bad = bad or p.path .. ": a move in the setting" end
  end
  bad = nil
  for i = 1, 1500 do
    for _ = 1, r(0, 2) do move(movable[r(1, #movable)]) end
    local step = steps[r(1, #steps)]
    step[2]()
    local d = differs(as_heard())
    if d then bad = ("step %d, %s: %s"):format(i, step[1], d) end
    if bad then break end
    if i % 50 == 0 then N.md_watchdog_kick() end
  end
  check(not bad, "and with some of it moved for now", bad)
  for _, p in ipairs(movable) do targets.find("voice." .. p.path).move(1, nil) end
  check(not differs(), "and no more moved", differs())
  S.silence(1)

  -- A copy put back is the same, all of it
  S.voice_load(1, junk, junk_ext)
  S.op_mask(1, 21)
  local was = S.voice_hash(1)
  copy = S.voice_copy(1)
  S.voice_init(1)
  check(S.voice_name(1) == voices.DefaultVoiceName and S.get(1, "ops_on") == voices.AllOps, "a new voice", S.voice_name(1))
  S.voice_paste(1, copy)
  check(S.voice_hash(1) == was and S.get(1, "ops_on") == 21, "a copy put back")

  S.voice_load(1, saved, saved_ext)
  log(("dx7store: %d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
