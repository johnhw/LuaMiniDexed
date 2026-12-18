-- Test of synth.set with values out of range or of the wrong type (a
-- script's, a performance file's). Run with the console command "test
-- synthset".
--
-- synth.set takes a TG setting as a performance file has it: a value that
-- is not one of it is refused (nil, error; C++ asserted on a channel out
-- of range: the kernel stopped); a number is kept to the setting's range.
-- TG 1's settings are put back after.

local synth = require "synth"
local hash = require "tests.hash"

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

  local old = {}
  for _, name in ipairs { "channel", "volume", "pan", "cutoff", "mono" } do old[name] = synth.get(1, name) end

  local ok, err = synth.set(1, "nonsense", 1)
  check(ok == nil and err == "nonsense is not a TG setting", "not a setting: refused")
  ok, err = synth.set(1, "volume", "loud")
  check(ok == nil and type(err) == "string", "a string: refused")
  ok = synth.set(1, "volume", 0 / 0)
  check(ok == nil, "NaN: refused")
  ok = synth.set(1, "volume", 80.5)
  check(ok == nil, "not whole: refused")
  check(synth.get(1, "volume") == old.volume, "refused: unchanged")
  synth.set(1, "volume", 1e30)
  check(synth.get(1, "volume") == 127, "huge: the maximum")
  synth.set(1, "volume", -1e30)
  check(synth.get(1, "volume") == 0, "very negative: the minimum")
  check(synth.set(1, "pan", true) == nil, "true for a number: refused")
  synth.set(1, "mono", true)
  check(synth.get(1, "mono") == true, "a switch: true")
  check(synth.set(1, "mono", 1) == nil, "1 for a switch: refused")
  check(synth.set(1, "channel", 99) == nil, "channel 99: refused")
  check(synth.set(1, "channel", 0) == nil, "channel 0: refused")
  synth.set(1, "channel", "omni")
  check(synth.channel(1) == "omni" and synth.get(1, "channel") == "omni", "channel omni")
  synth.set(1, "channel", 16)
  check(synth.get(1, "channel") == 16, "channel 16")
  ok, err = synth.set(99, "volume", 1)
  check(ok == nil and err == "TG99 is not playing", "no such TG: refused")
  check(synth.get(1, "no_such") == nil, "get: not a setting")
  check(synth.get(0, "volume") == nil, "get: no TG 0")

  for name, v in pairs(old) do synth.set(1, name, v) end
  check(synth.get(1, "channel") == old.channel and synth.get(1, "volume") == old.volume, "put back")

  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
