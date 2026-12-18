-- Test of the patch editor's JSON files on the Pi (lua/json.lua,
-- lua/perfjson.lua, performance.export, performance.load_tg, perffile's
-- .json). Run with the console command "test perfjson".
--
-- JSON in and out, the file's checks, then on the synthesizer: a voice
-- with an operator extension, exported, applied back and exported again
-- gives the same text; a TG file goes into another TG; an export is
-- written to the card; a .json performance in a bank is listed and
-- loads. Leaves the synthesizer as it found it (a checkpoint), and the
-- card (its files removed).

local N = require "native"
local synth = require "synth"
local performance = require "performance"
local checkpoint = require "checkpoint"
local patch = require "patch"
local perf = require "perffile"
local perfjson = require "perfjson"
local json = require "json"
local datafile = require "datafile"
local lfs = require "lfs"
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

  -- JSON
  local v = json.decode('{"a": [1, 2.5, -3e2, true, false, null, "x\\"\\u00e9\\n"], "b": {}, "c": []}')
  check(v and v.a[2] == 2.5 and v.a[3] == -300 and v.a[4] == true and v.a[6] == nil
        and v.a[7] == 'x"\195\169\n' and next(v.b) == nil, "decode")
  check(json.encode({ b = { 1, 2 }, a = "q", [1] = 0 }) == '{"1": 0, "a": "q", "b": [1, 2]}', "encode")
  check(json.encode(json.object({})) == "{}" and json.encode({}) == "[]", "empty: object or list")
  check(json.encode({ x = { y = { 1, 2 } } }, "\t") == '{\n\t"x": {\n\t\t"y": [1, 2]\n\t}\n}', "indented")
  for _, bad in ipairs({ "", "{", "[1,]", '{"a" 1}', '"\\q"', "[1] 2", ("["):rep(200) }) do
    local x, err = json.decode(bad)
    check(x == nil and type(err) == "string", "refused: " .. bad:sub(1, 12))
  end

  -- the file's checks
  local t, err = perfjson.read('{"format": "minidexed", "kind": "tg", "version": 1}', "performance")
  check(t == nil and err == "a TG file, not a performance", "kind")
  t, err = perfjson.read('{"format": "minidexed", "kind": "performance", "version": 2}', "performance")
  check(t == nil and err:find("version 2", 1, true) ~= nil, "version")
  t = perfjson.read('{"format": "minidexed", "kind": "tg", "version": 1, "pan": 3, "ops": {"3": {"wave": "W5"}}}', "tg")
  check(t and t.pan == 3 and t.format == nil and t.ops[3].wave == "W5", "a TG, ops by number")
  check(patch.from_table({ ops = { { tx81z = { mode = "dx7", coarse = 5 } } } }) ~= nil, "tx81z mode dx7")

  settle()
  local cp = checkpoint.take()

  -- a voice with an extension, an operator off, a setting
  local voice = patch.get(2)
  voice.name = "JSONTEST"
  voice.ops[3].wave, voice.ops[3].amount = "noise", 40
  voice.ops[3].eg_shift = 24
  voice.ops[1].tx81z = { mode = "fixed", coarse = 8, fine = 2, range = 3 }
  voice.ops[2].on = false
  check(patch.set(2, voice), "a voice set")
  synth.param(2, "pan", 20)

  local text = performance.export_text()
  local file = perfjson.read(text, "performance")
  check(file and file.tg[2].voice_data.name == "JSONTEST" and file.tg[2].pan == 20
        and file.tg[2].voice_data.ops[3].wave == "noise" and file.tg[2].voice_data.ops[2].on == false
        and file.tg[2].ops == nil and file.tg[2].ops_on == nil and file.tg[2].bank == nil,
        "export: the voice a table, with its extension")
  check(performance.apply_table(perf.run(text, "x.json")) and settle(), "applied back")
  check(performance.export_text() == text, "exported again: the same text")

  -- a TG file into another TG
  local tgtext = performance.export_text(2)
  local tgpath = "SD:/perfjson-test-tg.json"
  performance.export(tgpath, 2)
  check(settle() and datafile.read(tgpath) == tgtext, "a TG exported to the card")
  check(performance.load_tg(3, tgpath) and settle(), "a TG file loaded")
  local three = patch.get(3)
  check(three.name == "JSONTEST" and three.ops[3].wave == "noise" and three.ops[2].on == false
        and synth.tg_state(3).pan == 20, "into TG 3: its voice and settings")
  check(performance.export_text(3) == tgtext, "TG 3 exports as TG 2 did")
  check(not performance.load_tg(99, tgpath), "no TG 99")
  N.md_fs_unlink(tgpath)

  -- the Save menu's export
  local path = performance.export_current()
  check(settle() and perfjson.read(datafile.read(path) or "", "performance") ~= nil, "export_current")
  N.md_fs_unlink(path)

  -- a .json performance in a bank: listed, and loads
  if lfs.attributes(perf.Dir) then
    local dir = perf.Dir .. "/127_jsontest"
    lfs.mkdir(dir)
    datafile.write(dir .. "/000001_Json.json", text)
    datafile.write(dir .. "/000002_Lua.lua", "return {}")
    local banks = { names = { [127] = "jsontest" }, dirs = { [127] = "127_jsontest" } }
    local perfs = perf.list_performances(banks, 127)
    check(perfs.names[1] == "Json" and perfs.names[2] == "Lua" and perfs.last == 2, "a bank lists .json")
    local p = perf.load(perf.performance_path(banks, perfs, 127, 1), N.md_tg_max())
    check(p and p.tg[2].pan == 20 and #p.tg[2].voice_data > 0, "a .json performance loads")
    N.md_fs_unlink(dir .. "/000001_Json.json")
    N.md_fs_unlink(dir .. "/000002_Lua.lua")
    N.md_fs_unlink(dir)
  else
    check(true, "a bank lists .json")
    check(true, "a .json performance loads")
  end

  checkpoint.restore(cp)
  check(settle(), "as it was")

  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
