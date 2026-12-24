-- Test of algorithms 33-128, a script's own (lua/algorithms.lua). Run with
-- the console command "test algorithms".
--
-- The DX7's 32 defined as 35 render as themselves, sample for sample, on
-- the msfa engine, whose operators every engine plays a script's with;
-- definitions that are not valid are refused, with why; 33-128 undefined
-- are algorithm 1; a packed bank keeps the fallback. Shapes no DX7
-- algorithm has play: three pairs, an operator heard and modulating, any
-- numbering, a loop through three operators (its level its own), two
-- loops, operators on themselves, on every engine. A script's definitions
-- go with it, and what they replaced is back. Leaves 33-128 undefined.

local ffi = require "ffi"
local N = require "native"
local alg = require "algorithms"
local hooks = require "hooks"
local voices = require "voices"
local hash = require "tests.hash"
local dx7 = require "tests.dx7algs"

local M = {}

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

  -- refusals
  local Bad = {
    { { mod = { [1] = { 2 } }, out = { 1 } }, "OP3 is neither" },
    { { mod = { [1] = { 1 } }, out = { 1, 2, 3, 4, 5, 6 } }, "OP1 modulates itself" },
    { { mod = {}, out = {} }, "out: no operator" },
    { { mod = { [7] = { 1 } }, out = { 1 } }, "mod[7]" },
    { { mod = { [1] = { 2 }, [2] = { 1 } }, out = { 1, 3, 4, 5, 6 } }, "the operators modulate each other in a ring" },
    { { mod = { [1] = { 2 } }, out = { 1, 3, 4, 5, 6 }, feedback = { from = 2, to = 1 } }, "feedback from OP2 to OP1: OP1 does not lead" },
    { { mod = { [1] = { 2 }, [3] = { 2 } }, out = { 1, 3, 4, 5, 6 }, feedback = { from = 1, to = 2 } }, "feedback from OP1 to OP2: OP2 must modulate one" },
    { { mod = { [1] = { 2 }, [2] = { 3 } }, out = { 1, 4, 5, 6 }, feedback = { { from = 1, to = 3 }, 2 } }, "OP2 is in two feedback loops" },
  }
  for _, b in ipairs(Bad) do
    local r, err = alg.compile(b[1])
    check(r == nil and err and err:find(b[2], 1, true) == 1, "refused: " .. b[2])
    if r or not err or err:find(b[2], 1, true) ~= 1 then log("  got: " .. tostring(err)) end
  end
  check(not alg.define(32, { out = { 1, 2, 3, 4, 5, 6 } }) and not alg.define(129, { out = { 1, 2, 3, 4, 5, 6 } }),
        "only 33-128")
  check(N.md_algorithm_set(39, ffi.new("uint8_t[1]", { 0 }), 1) == 0
        and N.md_algorithm_set(32, ffi.new("uint8_t[19]", { 1, 1, 0, 0, 8, 1, 0, 0, 1, 2, 3, 4, 5 }), 19) == 0
        and N.md_algorithm_set(39, ffi.new("uint8_t[19]", { 1, 1, 0, 0, 8, 1, 0, 0, 1, 2, 3, 4, 5 }), 19) == 0
        and N.md_algorithm_set(32, nil, 0) == 0 and N.md_algorithm_set(39, nil, 0) == 1,
        "the engine refuses programs that are not valid, and 1-32")

  -- the DX7's 32 render as themselves; undefined, as 1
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
    N.test.md_test_synth_bench(voice, 4, engine, 40, rate, 1, out)
    return out[0]
  end
  local same = 0
  for n = 1, 32 do
    if alg.define(35, dx7[n]) and render(35, 0) == render(n, 0) then
      same = same + 1
    else
      log(("%d: not as itself"):format(n))
    end
  end
  check(same == 32, ("the DX7's 32 defined again, as themselves on msfa (%d)"):format(same))
  local d5 = dx7[5]
  d5.name, d5.dx7 = "copy of 5", 5
  check(alg.define(33, d5), "33: a copy of 5")
  check(alg.name(33) == "copy of 5" and alg.fallback(33) == 5 and alg.fallback(40) == 1, "its name and fallback")
  check(render(33, 0) == render(5, 0), "33 renders as 5")
  for engine = 0, 2 do
    check(render(34, engine) == render(1, engine), ("engine %d: 34, undefined: as 1"):format(engine))
  end

  -- a shape no DX7 algorithm has: OP6 on two stacks, OP2 heard alone
  local shape = { name = "fan", mod = { [1] = { 5, 6 }, [3] = { 5, 6 }, [4] = { 5, 6 } }, out = { 1, 2, 3, 4 },
                  feedback = 6, dx7 = 22 }
  check(alg.define(34, shape), "34: OP5 and OP6 on OP1, OP3 and OP4")
  local h34 = render(34, 0)
  check(h34 ~= render(1, 0) and h34 ~= render(22, 0), "34 plays, as itself")
  -- the last slot, 128
  check(alg.define(128, shape) and render(128, 0) == h34, "128, the last: plays as 34 does")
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

  -- a loop through OP6, OP5, OP4 (algorithm 4's shape): plays, on every
  -- engine; not as 4's one-operator feedback; its level its own
  local loop = { name = "loop 4-6", mod = { [1] = { 2 }, [2] = { 3 }, [4] = { 5 }, [5] = { 6 } },
                 out = { 1, 4 }, feedback = { from = 4, to = 6 }, dx7 = 4 }
  check(alg.define(36, loop), "36: a loop through three operators")
  local l36 = render(36, 0)
  check(l36 ~= render(4, 0) and l36 ~= render(1, 0), "36 plays, as itself")
  loop.feedback.level = 0
  check(alg.define(36, loop) and render(36, 0) ~= l36, "36 at level 0: another sound")
  for engine = 1, 2 do
    check(render(36, engine) ~= render(1, engine), ("engine %d: 36 plays"):format(engine))
  end
  -- an operator heard and modulating, modulators numbered below their
  -- carriers, three sums
  check(alg.define(37, { mod = { [1] = { 4 }, [2] = { 5, 1 }, [3] = { 6 } }, out = { 1, 2, 3 }, feedback = 6 }),
        "37: OP1 heard and modulating OP2, three pairs")
  check(alg.define(38, { mod = { [6] = { 1 }, [5] = { 2 } }, out = { 3, 4, 5, 6 } }),
        "38: OP1 on OP6, OP2 on OP5")
  check(render(37, 0) ~= render(38, 0) and render(37, 0) ~= render(1, 0), "37 and 38 play")
  -- several loops: two of three (and each alone: not as both), operators
  -- on themselves, on every engine
  local two = { mod = { [1] = { 2 }, [2] = { 3 }, [4] = { 5 }, [5] = { 6 } }, out = { 1, 4 },
                feedback = { { from = 1, to = 3 }, { from = 4, to = 6, level = 5 } } }
  check(alg.define(40, two), "40: two loops through three operators")
  local l40 = render(40, 0)
  two.feedback[2].level = 0
  check(alg.define(40, two) and render(40, 0) ~= l40, "40, its second loop at 0: another sound")
  check(alg.define(41, { mod = { [1] = { 2 }, [3] = { 4 } }, out = { 1, 3, 5, 6 }, feedback = { 2, 4, 6 } }),
        "41: three operators on themselves")
  check(render(41, 0) ~= render(1, 0) and render(40, 0) ~= render(41, 0), "40 and 41 play")
  for engine = 1, 2 do
    check(render(41, engine) ~= render(1, engine), ("engine %d: 41 plays"):format(engine))
  end
  -- a script's go when it does, in any order; what one replaced is back
  local function as(owner, n, def) return select(2, hooks.as(owner, alg.define, n, def)) end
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
