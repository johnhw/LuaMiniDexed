-- Test of algorithms 33-128, a script's own (lua/algorithms.lua). Run with
-- the console command "test algorithms".
--
-- The compiler against the DX7's 32 (FmCore's table, OP6 first): each
-- decompiled and compiled again gives its own bytes (4 and 6, loops
-- through several operators, without the loop's end mark: OP6's feedback
-- alone, as the msfa and opl engines play them); definitions that do not fit are refused, with why;
-- algorithm 33 defined as a copy of 5 renders as 5, sample for sample, on
-- every engine, and undefined as 1; a packed bank keeps the fallback; a
-- shape no DX7 algorithm has (three pairs, one modulator on two pairs)
-- plays. The extended mode: the DX7's 32 played by it render as
-- themselves; a loop through three operators plays, on every engine, its
-- level its own; shapes only it plays; two loops, and operators on
-- themselves, on every engine; its refusals. A lone operator's feedback
-- in a table plays as its number. A script's definitions go with it, and
-- what they replaced is back. Leaves 33-128 undefined.

local ffi = require "ffi"
local bit = require "bit"
local N = require "native"
local alg = require "algorithms"
local hooks = require "hooks"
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
  check(not alg.define(32, { out = { 1, 2, 3, 4, 5, 6 } }) and not alg.define(129, { out = { 1, 2, 3, 4, 5, 6 } }),
        "only 33-128")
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
  -- the last slot, 128: in the engine's table and in the extended mode's
  check(alg.define(128, shape) and render(128, 0) == h34, "128, the last: plays as 34 does")
  local ext = {}
  for k, v in pairs(shape) do ext[k] = v end
  ext.extended = true
  check(alg.define(128, ext) and render(128, 0) ~= render(1, 0), "128 in the extended mode: plays")
  alg.clear(128)
  check(render(128, 0) == render(1, 0), "128 cleared: as algorithm 1")

  -- a packed bank keeps the fallback; a single voice keeps 33-128
  voice[voices.Algorithm] = 33
  local packed = voices.pack(voice)
  check(packed:byte(111) == 21, "packed: algorithm 34 as its fallback, 22")
  local patch = require "patch"
  local t = patch.to_table(voice)
  check(t.algorithm == 34 and patch.from_table(t)[voices.Algorithm] == 33, "a voice table: 34")
  check(voices.field_max(voices.VoiceField.algorithm) == 127, "the voice byte: up to 127")

  -- the extended mode: the DX7's 32 played by it render as themselves
  -- (msfa), sample for sample
  local ext_same = 0
  for n, flags in ipairs(Classic) do
    local d = alg.decompile(flags)
    d.extended = true
    if alg.define(35, d) and alg.defined[35].extended and render(35, 0) == render(n, 0) then
      ext_same = ext_same + 1
    else
      log(("extended %d: not as itself"):format(n))
    end
  end
  check(ext_same == 32, ("the DX7's 32 in the extended mode, as themselves (%d)"):format(ext_same))

  -- a loop through OP6, OP5, OP4 (algorithm 4's shape): plays, on every
  -- engine; not as 4's one-operator feedback; its level its own
  local loop = { name = "loop 4-6", mod = { [1] = { 2 }, [2] = { 3 }, [4] = { 5 }, [5] = { 6 } },
                 out = { 1, 4 }, feedback = { from = 4, to = 6 }, dx7 = 4 }
  check(alg.define(36, loop) and alg.defined[36].extended, "36: a loop through three operators")
  local l36 = render(36, 0)
  check(l36 ~= render(4, 0) and l36 ~= render(1, 0), "36 plays, as itself")
  loop.feedback.level = 0
  check(alg.define(36, loop) and render(36, 0) ~= l36, "36 at level 0: another sound")
  for engine = 1, 2 do
    check(render(36, engine) ~= render(1, engine), ("engine %d: 36 plays"):format(engine))
  end
  -- shapes only the extended mode plays: an operator heard and modulating,
  -- modulators numbered below their carriers, three sums
  check(alg.define(37, { mod = { [1] = { 4 }, [2] = { 5, 1 }, [3] = { 6 } }, out = { 1, 2, 3 }, feedback = 6 })
        and alg.defined[37].extended, "37: OP1 heard and modulating OP2, three pairs")
  check(alg.define(38, { mod = { [6] = { 1 }, [5] = { 2 } }, out = { 3, 4, 5, 6 } }) and alg.defined[38].extended,
        "38: OP1 on OP6, OP2 on OP5")
  check(render(37, 0) ~= render(38, 0) and render(37, 0) ~= render(1, 0), "37 and 38 play")
  check(not alg.defined[33].extended, "a definition that fits stays as it was (33)")
  -- several loops: two of three (and each alone: not as both), operators
  -- on themselves, on every engine
  local two = { mod = { [1] = { 2 }, [2] = { 3 }, [4] = { 5 }, [5] = { 6 } }, out = { 1, 4 },
                feedback = { { from = 1, to = 3 }, { from = 4, to = 6, level = 5 } } }
  check(alg.define(40, two) and alg.defined[40].extended, "40: two loops through three operators")
  local l40 = render(40, 0)
  two.feedback[2].level = 0
  check(alg.define(40, two) and render(40, 0) ~= l40, "40, its second loop at 0: another sound")
  check(alg.define(41, { mod = { [1] = { 2 }, [3] = { 4 } }, out = { 1, 3, 5, 6 }, feedback = { 2, 4, 6 } })
        and alg.defined[41].extended, "41: three operators on themselves")
  check(render(41, 0) ~= render(1, 0) and render(40, 0) ~= render(41, 0), "40 and 41 play")
  for engine = 1, 2 do
    check(render(41, engine) ~= render(1, engine), ("engine %d: 41 plays"):format(engine))
  end
  local ExtBad = {
    { { mod = { [1] = { 2 }, [2] = { 1 } }, out = { 1, 3, 4, 5, 6 } }, "the operators modulate each other in a ring" },
    { { mod = { [1] = { 2 } }, out = { 1, 3, 4, 5, 6 }, feedback = { from = 2, to = 1 } }, "feedback from OP2 to OP1: OP1 does not lead" },
    { { mod = { [1] = { 2 }, [3] = { 2 } }, out = { 1, 3, 4, 5, 6 }, feedback = { from = 1, to = 2 } }, "feedback from OP1 to OP2: OP2 must modulate one" },
    { { mod = { [1] = { 2 }, [2] = { 3 } }, out = { 1, 4, 5, 6 }, feedback = { { from = 1, to = 3 }, 2 } }, "OP2 is in two feedback loops" },
  }
  for _, b in ipairs(ExtBad) do
    local ok, err = alg.define(39, b[1])
    check(not ok and err and err:find(b[2], 1, true) ~= nil, "extended refused: " .. b[2])
    if ok or not err then log("  got: " .. tostring(err)) end
  end
  check(N.md_algorithm_set_ext(39, ffi.new("uint8_t[1]", { 0 }), 1) == 0
        and N.md_algorithm_set_ext(32, ffi.new("uint8_t[19]", { 1, 1, 0, 0, 8, 1, 0, 0, 1, 2, 3, 4, 5 }), 19) == 0
        and N.md_algorithm_set_ext(39, ffi.new("uint8_t[19]", { 1, 1, 0, 0, 8, 1, 0, 0, 1, 2, 3, 4, 5 }), 19) == 0,
        "the engine refuses programs that are not valid, and 1-32")

  -- one operator onto itself, in a table with nothing else: as its number
  for i, fb in ipairs { { 6 }, { from = 6, to = 6 }, { { from = 6, to = 6 } } } do
    d5.feedback = fb
    check(alg.define(42, d5) and not alg.defined[42].extended and render(42, 1) == render(5, 1),
          ("feedback on OP6 alone, written as a table (%d): as 6"):format(i))
  end
  d5.feedback = { from = 6, to = 6, level = 3 }
  check(alg.define(42, d5) and alg.defined[42].extended, "with a level of its own: extended")

  -- a script's go when it does, in any order; what one replaced is back
  local function as(owner, n, def) return select(2, hooks.as(owner, alg.define, n, def)) end
  d5.feedback = 6
  check(as("t_a", 43, d5) and as("t_b", 43, loop) and as("t_b", 43, shape) and render(43, 0) == h34,
        "43: one script's, then another's, twice")
  hooks.release("t_b")
  check(alg.name(43) == "copy of 5" and render(43, 0) == render(5, 0), "the second unloaded: the first's is back")
  as("t_b", 43, loop)
  hooks.release("t_a")
  check(alg.name(43) == "loop 4-6" and render(43, 0) == render(36, 0), "the first unloaded: the second's stays")
  hooks.release("t_b")
  check(not alg.defined[43] and render(43, 0) == render(1, 0), "both unloaded: as algorithm 1")
  check(alg.defined[34] and render(34, 0) == h34, "MiniDexed's own (34) stays")

  for n = alg.First, alg.Last do alg.clear(n) end
  check(next(alg.defined) == nil, "cleared")
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
