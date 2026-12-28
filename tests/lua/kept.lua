-- Test that a save keeps what a file has that is not understood here (lua/kept.lua),
-- on the synthesizer: "test kept". (The file forms alone: tests/host/kept.)
--
--   A performance's file with settings, a wave, a voice, a bank, a response and effects of
--   a newer version or of a script that is not loaded: loaded and saved, the same
--   file; what is set since is the user's; another voice has nothing of the one
--   before, and an undo brings it back; a checkpoint and the JSON have it all. A voice stored
--   into a bank, and the bank's other voices. What was learnt for a target that is not
--   there. Leaves the synthesizer and the card as it found them.

local N = require "native"
local S = require "synth"
local checkpoint = require "checkpoint"
local datafile = require "datafile"
local fx = require "fx"
local learn = require "learn"
local lfs = require "lfs"
local menu = require "menu"
local perf = require "perffile"
local performance = require "performance"
local util = require "util"
local voices = require "voices"

local M = {}

local Path = "SD:/kept-test.lua"
local File = [[
return {
  tg = {
    { channel = 1, bank = 77, voice = 5, volume = 150, sparkle = 5, filter = { mode = "comb", drive = 20, formant = 3 } },
    { channel = 2, voice_data = { name = "NEW", algorithm = 5, glow = 2,
        ops = { { level = 90, wave = "my_wave", amount = 20 }, {}, { fold = 3 }, {}, {}, {} } } },
    { channel = 3, voice_data = { name = "REFUSED", lfo = { wave = "wobble" } }, response = { velocity = "nocurve" } },
  },
  effects = { reverb = { size = 3, shimmer = 0.5, type = "spring" }, vocoder = { bands = 8 } },
  tempo = 900,
  glitter = { 1, 2 },
  gamepad = { a = 5 },
}
]]

local function settle()
  local limit = N.md_clock_us() + 8000000
  while performance.busy() and N.md_clock_us() < limit do
    N.md_watchdog_kick()
    performance.tick()
  end
  return not performance.busy()
end

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok
  local function load()
    local where = util.copy(performance.where())
    where.path = Path
    performance.apply_table(assert(perf.run(File, Path)), where)
    return settle()
  end
  local function save()
    performance.save_as(false)
    settle()
    return assert(perf.run(datafile.read(Path), Path))
  end

  settle()
  local cp, was = checkpoint.take(), util.copy(performance.where())
  local learnt = datafile.read(learn.File)
  local given = perf.run(File, Path)

  check(load(), "a newer version's file is loaded")
  check(S.get(1, "volume") == 127 and S.get(1, "filter.mode") == "classic" and S.get(1, "bank") == 1
        and S.voice_name(2):match("^NEW") ~= nil and fx.get("reverb", "size") == 1, "it plays as well as it can", S.voice_name(2))
  local out = save()
  for tg = 1, 3 do
    check(util.same(out.tg[tg], given.tg[tg]), "saved, TG" .. tg .. " is as the file had it", datafile.serialize(out.tg[tg]))
  end
  check(util.same(out.effects, given.effects), "and the effects", datafile.serialize(out.effects or {}))
  check(out.tempo == 900 and util.same(out.glitter, given.glitter) and util.same(out.gamepad, given.gamepad), "and the performance's own")

  -- what is set since
  S.set(1, "volume", 90)
  S.set(1, "filter.mode", "svf")
  S.set(3, "response.velocity", "soft")
  fx.set("reverb", "size", 0.4)
  S.voice_set(2, "op1.level", 80)
  out = save()
  check(out.tg[1].volume == 90 and out.tg[1].filter.mode == "svf" and out.tg[3].response.velocity == "soft"
        and math.abs(out.effects.reverb.size - 0.4) < 1e-6, "what was set since is saved")
  check(out.tg[1].sparkle == 5 and out.tg[1].filter.formant == 3 and out.effects.reverb.type == "spring", "the rest is still kept")
  local v = out.tg[2].voice_data
  check(v.ops[1].level == 80 and v.ops[1].wave == "my_wave" and v.glow == 2 and v.ops[3].fold == 3, "a voice edited keeps the rest of it")
  check(S.set_voice_name(2, "BASS"), "renamed")
  v = save().tg[2].voice_data
  check(type(v) == "table" and v.name == "BASS" and v.glow == 2 and v.ops[1].wave == "my_wave", "a short name: still a table, and the rest kept")
  check(S.set_wave(2, 1, "W5"), "a wave chosen")
  v = save().tg[2].voice_data
  check(v.ops[1].wave == "W5" and v.ops[1].amount == nil and v.glow == 2, "in place of the one that is not there")

  -- another voice, and undone
  load()
  menu.undo_clear()
  menu.go("/TG2/Voice")
  menu.event("up")
  v = save().tg[2].voice_data
  check(v.glow == nil and (v.ops == nil or v.ops[3].fold == nil), "another voice has nothing of it")
  menu.undo()
  v = save().tg[2].voice_data
  check(v.glow == 2 and v.ops[1].wave == "my_wave", "undone: all of it is back", v.glow)
  menu.event("home")
  S.voice_select(3, 4)
  out = save()
  check(type(out.tg[3].voice_data) == "table" and out.tg[3].voice_data.name ~= "REFUSED", "a voice chosen in place of the one refused is saved")

  -- a checkpoint, and the JSON
  load()
  local kept = checkpoint.take()
  performance.apply_table({ tg = {} })
  settle()
  out = performance.capture()
  check(out.tg[1].sparkle == nil and out.effects == nil and out.glitter == nil, "another performance has nothing of it")
  checkpoint.restore(kept)
  settle()
  out = save()
  check(util.same(out.tg[1], given.tg[1]) and util.same(out.tg[3], given.tg[3]) and util.same(out.effects, given.effects), "a checkpoint has it")
  local json = perf.run(performance.export_text(), "x.json")
  check(json.tg[1].sparkle == 5 and json.tg[2].voice_data.ops[1].wave == "my_wave" and json.glitter[2] == 2, "the JSON has it")

  -- a voice stored into a bank, whose other voices have what is not understood
  local dir, Dir = voices.Dir, "SD:/kept-test"
  lfs.mkdir(Dir)
  voices.Dir = Dir
  local side = Dir .. "/000005_user.ops.lua"
  local banks = voices.load(Dir)
  voices.store(banks, 5, 1, S.voice_bytes(1), { [1] = { eg_shift = 24 } })
  datafile.write(side, 'return { [1] = { [1] = { wave = "my_wave", teeth = 3 } }, [2] = { [1] = { fold = 7 } }, [40] = "x" }')
  banks = voices.load(Dir)
  check(voices.store(banks, 5, 7, S.voice_bytes(1), { [2] = { wave = "W5" } }), "a voice stored")
  local t = datafile.run(datafile.read(side), side, {})
  check(t[1][1].wave == "my_wave" and t[1][1].teeth == 3 and t[2][1].fold == 7 and t[40] == "x" and t[7][2].wave == "W5",
        "the bank's others are as they were", datafile.serialize(t))
  for name in lfs.entries(Dir) do os.remove(Dir .. "/" .. name) end
  lfs.rmdir(Dir)
  voices.Dir = dir

  -- what was learnt
  local written = require "tests.written"
  datafile.write(learn.File, 'return { { channel = 1, cc = 20, path = "tg1.sparkle", name = "Sparkle" }, '
        .. '{ channel = 1, cc = 21, path = "tg1.cutoff", name = "Cutoff", mode = "pickup" }, '
        .. '{ channel = 2, cc = 22, path = "tg1.pan", min = 10, device = "umidi1", curve = { 1, 2 } } }')
  learn.start()
  check(learn.count() == 2, "a CC for a target that is not there moves nothing", learn.count())
  learn.forget(1, 99)                   -- (which saves)
  written()
  t = datafile.run(datafile.read(learn.File), learn.File, {})
  check(#t == 3 and t[1].path == "tg1.sparkle" and t[2].mode == "pickup", "it stays in the file", datafile.serialize(t))
  check(t[3].path == "tg1.pan" and t[3].min == 10 and t[3].device == "umidi1" and t[3].curve[2] == 2,
        "and what a CC that moves something has besides", datafile.serialize(t))
  learn.forget(1, 20)
  written()
  t = datafile.run(datafile.read(learn.File), learn.File, {})
  check(#t == 2 and t[1].cc == 21 and t[2].min == 10, "until it is forgotten")
  local target, shown = learn.current(), learn.shown()
  learn.target({ path = "tg1.volume", name = "Volume" })
  learn.arm()
  learn.cc(2, 22, 64)
  learn.settle()
  written()
  t = datafile.run(datafile.read(learn.File), learn.File, {})
  check(#t == 2 and t[2].path == "tg1.volume" and t[2].min == nil and t[2].device == nil, "or learnt again", datafile.serialize(t))
  learn.target(target)
  if not shown then learn.hidden() end
  if learnt then datafile.write(learn.File, learnt) else os.remove(learn.File) end
  learn.start()

  os.remove(Path)
  cp.where = was
  checkpoint.restore(cp)
  check(settle(), "as it was")
  return checks.done()
end

return M
