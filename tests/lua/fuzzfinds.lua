-- Test of the faults that the fuzzers found once they ran long in the host kernel
-- (tests/run-fuzz.sh --host, December 2026), each as it would have shown: run with
-- the console command "test fuzzfinds".
--
--   pin        the console's "pin nan 0" failed (table index is NaN); 1.5, -1 and 99
--              were taken as pins. Refused now, with a word, and ui.force the same
--   encoder    "encoder nan cw" failed the same way, and "encoder cw 999999999" turned
--              the encoder for minutes, the main loop held. Refused now, as menu's
--              COUNT is
--   unreadable a file that could not be read (tests/run-fuzz.sh --cardfail) gave nil to
--              scripts.load, which failed in load ("function expected"). Refused now,
--              with a word; and wifi.check_file tells "cannot be read" from "not there"
--   nan        an OSC float or double that is a NaN with a payload: LuaJIT took the bits for a
--              pointer, and tonumber or print of it crashed the kernel (fuzzapi seed 27299,
--              ASan: lj_ffh_tonumber). Read as Lua's own NaN now
--   blame      a note a script's hook broke (velocity 200), the script unloaded by
--              that hook: the report named the hooks left (others'), not it
--
-- (The third, a DX7 voice let go that was never set up, is seen only by the sanitizers in
-- what ASan fills: the medium tranche's host fuzz, notes, seed 7, is its test)

local config = require "config"
local console = require "console"
local scripts = require "scripts"
local wifi = require "pinsafe.wifi"
local fault = require "fault"
local native = require "native"
local ui = require "ui"

local M = {}

function M.run(log)
  local check = require("tests.check").new(log)

  -- A console command: did it fail (a fault counted against it)?
  local function failed(line)
    local where = "console " .. line:match("^%S+")
    local before = fault.counts[where] or 0
    console.execute(line)
    return (fault.counts[where] or 0) > before
  end

  for _, pin in ipairs { "nan", "inf", "-inf", "1.5", "-1", "99" } do
    check("pin " .. pin .. ": no failure", failed("pin " .. pin .. " 0"), false)
    check.ok(not ui.force(tonumber(pin), 0), "ui.force(" .. pin .. "): refused")
  end
  check("ui.force: a pin of the header", ui.force(config.MostPin, nil), true)
  check("ui.force: a pin that is not a number", select(2, ui.force("x", 0)) ~= nil, true)

  local ok, chunk, why = pcall(scripts.compile, "unread", nil)
  check("compile nil: no failure", ok, true)
  check.ok(chunk == nil and type(why) == "string", "compile nil: refused with a word")
  ok, chunk, why = pcall(scripts.load, "unread", nil)
  check("load nil: no failure", ok, true)
  check.ok(chunk == nil and type(why) == "string", "load nil: refused with a word")
  local problems = wifi.check_file(false).problems
  check.ok(#problems == 1 and problems[1][1]:find("cannot be read") ~= nil, "wifi: not read is not 'not there'")

  local osc = require "osc"
  -- (big-endian words: "/x", ",fd" then a float and a double, each a NaN with a payload)
  for _, case in ipairs {
    { "f", "\xFF\xFF\xFF\xFF" }, { "f", "\x7F\xA0\x00\x01" },
    { "d", "\xFF\xF9\xFF\x28\x00\x00\x00\x0A" }, { "d", "\x7F\xF0\x00\x00\x00\x00\x00\x01" },
  } do
    local msgs = osc.parse("/x\0\0," .. case[1] .. "\0\0" .. case[2])
    local v = msgs and msgs[1] and msgs[1].args[1]
    check.ok(type(v) == "number" and v ~= v and tonumber(v) ~= nil and tostring(v):find("nan") ~= nil,
      "nan: an OSC " .. case[1] .. " NaN with a payload is Lua's NaN")
  end
  local msgs = osc.parse("/x\0\0,fd\0\x3F\x80\x00\x00\x40\x00\x00\x00\x00\x00\x00\x00")
  check("nan: 1.0 and 2.0 as they were", msgs and msgs[1].args[1] == 1 and msgs[1].args[2] == 2, true)
  local inf = osc.parse("/x\0\0,d\0\0\x7F\xF0\x00\x00\x00\x00\x00\x00")
  check("nan: infinity as it was", inf and inf[1].args[1] == math.huge, true)

  scripts.load("fzblame", "local scripts = require 'scripts'\n"
    .. "require('hooks').on('midi.note_on', function(_, _, _, msg) msg.data[2] = 200 scripts.unload('fzblame') end)\n")
  require("midi").input("virtual", "\x90\x3C\x40")
  require("midi").input("virtual", "\x80\x3C\x00")
  check("blame: the script unloaded itself", scripts.is_loaded("fzblame"), false)
  check.ok(fault.last and tostring(fault.last.error):find("fzblame") ~= nil,
    "blame: the report names it: " .. tostring(fault.last and fault.last.error))

  check("encoder nan: no failure", failed("encoder nan cw"), false)
  check("encoder 0: no failure", failed("encoder 0 cw"), false)
  -- (the encoder's feed counted, not timed: the host kernel's clock goes on only when it is read)
  local test = native.test
  local feed, fed = test.md_test_control_encoder, 0
  test.md_test_control_encoder = function() fed = fed + 1 end
  local ok, broke = pcall(failed, "encoder cw 999999999")
  test.md_test_control_encoder = feed
  check("encoder, a count too big: no failure", ok and broke, false)
  check("encoder, a count too big: refused, nothing fed", fed, 0)

  return check.done()
end

return M
