-- Test of algorithms 33-64, a script's own (lua/algorithms.lua). Run with
-- the console command "test algorithms".
--
-- The compiler against the DX7's 32 (FmCore's table, OP6 first): each
-- decompiled and compiled again gives its own bytes (4 and 6, loops
-- through several operators, without the loop's end mark: OP6's feedback
-- alone, as the msfa and opl engines play them); definitions that do not fit are refused, with why;
-- algorithm 33 defined as a copy of 5 renders as 5, sample for sample, on
-- every engine, and undefined as 1; a packed bank keeps the fallback; a
-- shape no DX7 algorithm has (three pairs, one modulator on two pairs)
-- plays. Leaves 33-64 undefined.

local ffi = require "ffi"
local bit = require "bit"
local N = require "native"
local alg = require "algorithms"
local voices = require "voices"
local hash = require "tests.hash"

local M = {}

local Classic = {
  { 0xc1, 0x11, 0x11, 0x14, 0x01, 0x14 }, { 0x01, 0x11, 0x11, 0x14, 0xc1, 0x14 },
  { 0xc1, 0x11, 0x14, 0x01, 0x11, 0x14 }, { 0xc1, 0x11, 0x94, 0x01, 0x11, 0x14 },
  { 0xc1, 0x14, 0x01, 0x14, 0x01, 0x14 }, { 0xc1, 0x94, 0x01, 0x14, 0x01, 0x14 },
  { 0xc1, 0x11, 0x05, 0x14, 0x01, 0x14 }, { 0x01, 0x11, 0xc5, 0x14, 0x01, 0x14 },
  { 0x01, 0x11, 0x05, 0x14, 0xc1, 0x14 }, { 0x01, 0x05, 0x14, 0xc1, 0x11, 0x14 },
  { 0xc1, 0x05, 0x14, 0x01, 0x11, 0x14 }, { 0x01, 0x05, 0x05, 0x14, 0xc1, 0x14 },
  { 0xc1, 0x05, 0x05, 0x14, 0x01, 0x14 }, { 0xc1, 0x05, 0x11, 0x14, 0x01, 0x14 },
  { 0x01, 0x05, 0x11, 0x14, 0xc1, 0x14 }, { 0xc1, 0x11, 0x02, 0x25, 0x05, 0x14 },
  { 0x01, 0x11, 0x02, 0x25, 0xc5, 0x14 }, { 0x01, 0x11, 0x11, 0xc5, 0x05, 0x14 },
  { 0xc1, 0x14, 0x14, 0x01, 0x11, 0x14 }, { 0x01, 0x05, 0x14, 0xc1, 0x14, 0x14 },
  { 0x01, 0x14, 0x14, 0xc1, 0x14, 0x14 }, { 0xc1, 0x14, 0x14, 0x14, 0x01, 0x14 },
  { 0xc1, 0x14, 0x14, 0x01, 0x14, 0x04 }, { 0xc1, 0x14, 0x14, 0x14, 0x04, 0x04 },
  { 0xc1, 0x14, 0x14, 0x04, 0x04, 0x04 }, { 0xc1, 0x05, 0x14, 0x01, 0x14, 0x04 },
  { 0x01, 0x05, 0x14, 0xc1, 0x14, 0x04 }, { 0x04, 0xc1, 0x11, 0x14, 0x01, 0x14 },
  { 0xc1, 0x14, 0x01, 0x14, 0x04, 0x04 }, { 0x04, 0xc1, 0x11, 0x14, 0x04, 0x04 },
  { 0xc1, 0x14, 0x04, 0x04, 0x04, 0x04 }, { 0xc4, 0x04, 0x04, 0x04, 0x04, 0x04 },
}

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

  -- the DX7's 32 through the compiler
  local same = 0
  for n, flags in ipairs(Classic) do
    local back, err = alg.compile(alg.decompile(flags))
    local want = {}
    for i, f in ipairs(flags) do want[i] = bit.band(f, 0xC0) == 0x80 and f - 0x80 or f end
    if back and table.concat(back, ",") == table.concat(want, ",") then
      same = same + 1
    else
      log(("algorithm %d: %s"):format(n, back and table.concat(back, ",") or err))
    end
  end
  check(same == 32, ("the DX7's algorithms compile to their own bytes (%d; 4 and 6 without the loop's mark)"):format(same))

  -- refusals
  local Bad = {
    { { mod = { [1] = { 2 } }, out = { 1 } }, "OP3 is neither" },
    { { mod = { [2] = { 1 } }, out = { 2, 3, 4, 5, 6 } }, "OP1 modulates OP2" },
    { { mod = { [1] = { 1 } }, out = { 1, 2, 3, 4, 5, 6 } }, "OP1 modulates itself" },
    { { mod = { [1] = { 2 } }, out = { 1, 2, 3, 4, 5, 6 } }, "OP2 is heard and modulates" },
    { { mod = { [1] = { 2 } }, out = { 1, 3, 4, 5, 6 }, feedback = 1 }, "feedback on OP1" },
    { { mod = { [1] = { 4 }, [2] = { 4, 5 } }, out = { 1, 2, 3, 6 } }, "OP4 modulates operators with different" },
    { { mod = { [1] = { 4 }, [2] = { 5 }, [3] = { 6 } }, out = { 1, 2, 3 } }, "more than two sums" },
    { { mod = {}, out = {} }, "out: no operator" },
    { { mod = { [7] = { 1 } }, out = { 1 } }, "mod[7]" },
  }
  for _, b in ipairs(Bad) do
    local r, err = alg.compile(b[1])
    check(r == nil and err and err:find(b[2], 1, true) == 1, "refused: " .. b[2])
    if r or not err or err:find(b[2], 1, true) ~= 1 then log("  got: " .. tostring(err)) end
  end
  check(not alg.define(32, { out = { 1, 2, 3, 4, 5, 6 } }) and not alg.define(65, { out = { 1, 2, 3, 4, 5, 6 } }),
        "only 33-64")
  check(N.md_algorithm_set(33, ffi.new("uint8_t[6]", { 3, 4, 4, 4, 4, 4 })) == 0
        and N.md_algorithm_set(33, ffi.new("uint8_t[6]", { 0x41, 4, 4, 4, 4, 4 })) == 0
        and N.md_algorithm_set(33, ffi.new("uint8_t[6]", { 0xc4, 0xc4, 4, 4, 4, 4 })) == 0
        and N.md_algorithm_set(33, ffi.new("uint8_t[6]", { 1, 1, 1, 1, 1, 1 })) == 0
        and N.md_algorithm_set(32, ffi.new("uint8_t[6]", { 4, 4, 4, 4, 4, 4 })) == 0,
        "the engine refuses flags that are not valid, and 1-32")

  -- a copy of 5 renders as 5; undefined, as 1
  local rate = require("config").current.sound.sample_rate
  local voice = ffi.new("uint8_t[156]")
  local rom = require "voices_rom"
  local hex = rom[1]
  local i = 0
  for b in hex:gmatch("%x%x") do voice[i] = tonumber(b, 16); i = i + 1 end
  voice[155] = 63
  local function render(a, engine)
    voice[voices.Algorithm] = a - 1
    local out = ffi.new("uint32_t[1]")
    N.test.md_test_synth_bench(voice, 4, engine, 40, rate, out)
    return out[0]
  end
  local d5 = alg.decompile(Classic[5])
  d5.name, d5.dx7 = "copy of 5", 5
  check(alg.define(33, d5), "33: a copy of 5")
  check(alg.name(33) == "copy of 5" and alg.fallback(33) == 5 and alg.fallback(40) == 1, "its name and fallback")
  for engine = 0, 2 do
    check(render(33, engine) == render(5, engine), ("engine %d: 33 renders as 5"):format(engine))
  end
  check(render(34, 0) == render(1, 0), "34, undefined: as 1")

  -- a shape no DX7 algorithm has: OP6 on two stacks, OP2 heard alone
  local shape = { name = "fan", mod = { [1] = { 5, 6 }, [3] = { 5, 6 }, [4] = { 5, 6 } }, out = { 1, 2, 3, 4 },
                  feedback = 6, dx7 = 22 }
  check(alg.define(34, shape), "34: OP5 and OP6 on OP1, OP3 and OP4")
  local h34 = render(34, 0)
  check(h34 ~= render(1, 0) and h34 ~= render(22, 0), "34 plays, as itself")
  check(table.concat(alg.compile(alg.decompile(alg.defined[34].flags)), ",") == table.concat(alg.defined[34].flags, ","),
        "34 decompiles to itself")

  -- a packed bank keeps the fallback; a single voice keeps 33-64
  voice[voices.Algorithm] = 33
  local packed = voices.pack(voice)
  check(packed:byte(111) == 21, "packed: algorithm 34 as its fallback, 22")
  local patch = require "patch"
  local t = patch.to_table(voice)
  check(t.algorithm == 34 and patch.from_table(t)[voices.Algorithm] == 33, "a voice table: 34")
  check(voices.field_max(voices.VoiceField.algorithm) == 63, "the voice byte: up to 63")

  for n = alg.First, alg.Last do alg.clear(n) end
  check(next(alg.defined) == nil, "cleared")
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
