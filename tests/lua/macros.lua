-- Test of the standard macros (lua/modmatrix.lua, M.Standard) and of "brighter" and "longer", which every synth has
-- (lua/synthcore.lua, feel): at 0 the sound as it is, never in the voice or in a file, there again after another voice.

local ffi = require "ffi"
local matrix = require "modmatrix"
local native = require "native"
local performance = require "performance"
local pump = require "tests.pump"
local S = require "synth"
local targets = require "targets"

local M = {}

-- What the synths move for these, of those that this kernel has
local Paths = { "voice.filter.cutoff", "voice.env.rate4", "voice.env.release", "voice.release", "voice.width", "voice.osc1.width",
  "voice.osc1.release" }
for op = 1, 6 do
  Paths[#Paths + 1] = ("op%d.level"):format(op)
  Paths[#Paths + 1] = ("op%d.rate4"):format(op)
end

function M.run(log)
  local check = require("tests.check").new(log)
  local saved, voice = matrix.get(), S.voice_copy(1)
  local function run()                  -- (its interval, and a glide, gone by)
    for _ = 1, 3 do pump.wait(matrix.Interval + 2) matrix.run() end
  end
  local function moved(tg)              -- how many of the voice's parameters are heard elsewhere than set
    local n, first = 0, nil
    for _, path in ipairs(Paths) do
      local t = targets.find(("tg%d.%s"):format(tg, path))
      if t and t.kind == "voice" and math.abs(t.applied(tg) - t.get(tg)) > 0.4 then n, first = n + 1, first or path end
    end
    return n, first
  end

  matrix.set(nil)
  check("names: the standard ones", select(2, matrix.macro(1)) .. "," .. select(2, matrix.macro(2)), "Brighter,Longer")
  check("no name of its own", select(2, matrix.macro(8)), "")
  check("nothing in the file", matrix.get(), nil)
  check("nothing routed till one moves", #matrix.targets(), 0)
  run()
  check("the voice as it is", moved(1), 0)

  check("the synth has brighter and longer", targets.find("tg1.brighter") ~= nil and targets.find("tg1.longer") ~= nil, true)
  local bytes = ffi.new("uint8_t[156]")
  local function engine()               -- (the DX7's voice, as the engine has it)
    if S.voice_load then native.md_tg_voice_get(1, bytes) end
    return ffi.string(bytes, 145)
  end
  local as_set = engine()
  do
    matrix.set_macro(1, 127)
    run()
    check("macro 1: the voice is moved", moved(1) > 0, true)
    if S.voice_load then check("macro 1: in the engine", engine() ~= as_set, true) end
    matrix.set_macro(1, 0)
    run()
    check("and back", moved(1), 0)
    check("and back: in the engine", engine() == as_set, true)
    matrix.set_macro(2, 100)
    run()
    check("macro 2: the voice is moved", moved(1) > 0, true)
    S.voice_init(1)                     -- another voice: moved again
    run()
    check("another voice: it too", moved(1) > 0, true)
    matrix.set_macro(2, 0)
    run()
  end

  matrix.set_macro(5, 127)
  run()
  local function darker()
    for _, x in ipairs(matrix.targets()) do
      if x[1] == "cutoff@1" or x[1] == "cutoff" and x[2] == 1 then return x[3] < x[4] - 60 end
    end
  end
  check("macro 5: darker", darker(), true)
  local file = matrix.get()
  check("the file: the value alone", file and file.macros and file.macros[5].value, 127)
  check("the file: no name, no route", file and (file.macros[5].name or file.routes), nil)
  matrix.set(file)
  run()
  check("loaded again: as it was", darker(), true)

  -- One that has its own has none of these
  matrix.set({ macros = { { name = "Mine", value = 127 } }, routes = { { source = "macro1", target = "tg1.pan", depth = 20 } } })
  run()
  check("its own: the name", select(2, matrix.macro(1)), "Mine")
  check("its own: the others have none", select(2, matrix.macro(2)), "")
  check("its own: one target", #matrix.targets(), 1)

  -- One named goes on as it did, and through a file; a route of the performance's own from one: these are gone
  matrix.set(nil)
  matrix.set_macro(5, 127)
  matrix.set_macro_name(5, "Shade")
  matrix.set(matrix.get())
  run()
  check("named: does as before", (darker() and "darker " or "") .. select(2, matrix.macro(5)), "darker Shade")
  check("a route of its own", matrix.set_part("route", 1, { source = "macro3", target = "tg1.pan", depth = 10 }), true)
  run()
  check("and these are gone", (darker() and "darker " or "") .. select(2, matrix.macro(1)), "")
  file = matrix.get()
  check("the file has its own alone", #file.routes, 1)
  check("a route of an LFO is no macro's", (function()
    matrix.set(nil)
    matrix.set_part("route", 1, { source = "lfo1", target = "tg1.pan", depth = 10 })
    return #matrix.get().routes
  end)(), 1)

  matrix.set(saved)
  S.voice_paste(1, voice)
  return check.done()
end

return M
