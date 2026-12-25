-- The programs extalg-test.cpp plays, from lua/algorithms.lua's compiler:
-- each of the DX7's 32 (tests/lua/dx7algs.lua), and shapes of others. A
-- line each: a name, then the bytes (md_algorithm_set's).
-- Usage: luajit extalg-gen.lua SRC TESTS_LUA
local src, tests = arg[1], arg[2]
package.path = src .. "/lua/?.lua;" .. src .. "/cores/dexed/lua/?.lua;" .. package.path
package.preload.native = function() return { md_algorithm_set = function() return 1 end } end
local alg = require "algorithms"

local function emit(name, def)
  print(name .. " " .. table.concat(assert(alg.compile(def)), " "))
end

local dx7 = dofile(tests .. "/dx7algs.lua")
for n = 1, 32 do emit("dx7-" .. n, dx7[n]) end

-- algorithm 4's shape with its loop through OP6, OP5, OP4 (at the voice's
-- level, and at 0: none)
emit("loop3", { mod = { [1] = { 2 }, [2] = { 3 }, [4] = { 5 }, [5] = { 6 } }, out = { 1, 4 },
                feedback = { from = 4, to = 6 } })
emit("loop3-off", { mod = { [1] = { 2 }, [2] = { 3 }, [4] = { 5 }, [5] = { 6 } }, out = { 1, 4 },
                    feedback = { from = 4, to = 6, level = 0 } })
-- three pairs (three sums held), OP1 heard and modulating OP2 too, the
-- operators numbered any way
emit("pairs", { mod = { [1] = { 4 }, [2] = { 5, 1 }, [3] = { 6 } }, out = { 1, 2, 3 }, feedback = 6 })
emit("upward", { mod = { [6] = { 1 }, [5] = { 2 } }, out = { 3, 4, 5, 6 },
                 feedback = { from = 1, to = 1, level = 6 } })

-- several loops: two of three (each alone, the other at 0, as that one
-- by itself), two operators on themselves (and off: as none), all six
local chains = { [1] = { 2 }, [2] = { 3 }, [4] = { 5 }, [5] = { 6 } }
emit("two3", { mod = chains, out = { 1, 4 }, feedback = { { from = 1, to = 3 }, { from = 4, to = 6, level = 5 } } })
emit("two3-a", { mod = chains, out = { 1, 4 }, feedback = { { from = 1, to = 3 }, { from = 4, to = 6, level = 0 } } })
emit("one3-a", { mod = chains, out = { 1, 4 }, feedback = { from = 1, to = 3 } })
emit("two3-b", { mod = chains, out = { 1, 4 }, feedback = { { from = 1, to = 3, level = 0 }, { from = 4, to = 6 } } })
emit("one3-b", { mod = chains, out = { 1, 4 }, feedback = { from = 4, to = 6 } })
emit("two3-off", { mod = chains, out = { 1, 4 },
                   feedback = { { from = 1, to = 3, level = 0 }, { from = 4, to = 6, level = 0 } } })
local stacks = { [1] = { 2 }, [3] = { 4 } }
emit("selfs", { mod = stacks, out = { 1, 3, 5, 6 }, feedback = { 2, 4, { from = 6, to = 6, level = 4 } } })
emit("selfs-off", { mod = stacks, out = { 1, 3, 5, 6 },
                    feedback = { { from = 2, to = 2, level = 0 }, { from = 4, to = 4, level = 0 } } })
emit("selfs-none", { mod = stacks, out = { 1, 3, 5, 6 } })
emit("six", { out = { 1, 2, 3, 4, 5, 6 }, feedback = { 1, 2, 3, 4, 5, 6 } })

-- what the compiler refuses
local function refused(def, want)
  local p, err = alg.compile(def)
  io.stderr:write(("refused %-40s %s\n"):format(want, tostring(err)))
  assert(not p and err:find(want, 1, true), "not refused: " .. want .. " (" .. tostring(err) .. ")")
end
refused({ mod = { [1] = { 2 }, [2] = { 1 } }, out = { 1, 3, 4, 5, 6 } }, "ring")
refused({ mod = { [1] = { 2, 3 }, [2] = { 3 } }, out = { 1 } }, "neither heard")
refused({ mod = { [1] = { 2 }, [3] = { 2 } }, out = { 1, 3, 4, 5, 6 }, feedback = { from = 1, to = 2 } },
        "must modulate one operator only")
refused({ mod = { [1] = { 2 } }, out = { 1, 3, 4, 5, 6 }, feedback = { from = 2, to = 1 } }, "does not lead")
refused({ mod = { [1] = { 2 } }, out = { 1, 3, 4, 5, 6 }, feedback = { from = 1, to = 2, level = 9 } }, "level")
refused({ mod = chains, out = { 1, 4 }, feedback = { { from = 1, to = 3 }, { from = 2, to = 2 } } },
        "in two feedback loops")
refused({ mod = chains, out = { 1, 4 }, feedback = "x" }, "a list of them")
