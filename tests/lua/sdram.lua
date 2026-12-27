-- Test of the card in RAM (boot.sdram: lua/sdram.lua, support/ramcard.h) from Lua: what does not fit, what is
-- left out, files read and written once the card is let go, and a sync. (Power cuts, cards that fail and other cards:
-- host test fatfs. The modes that are read-only: tests/run-readonly.sh.) Run with the console command "test sdram".
--
-- The card is in RAM from then on, until a restart; its files are as they were.

local N = require "native"
local sdram = require "sdram"
local card = require "card"
local config = require "config"
local fault = require "fault"
local jobs = require "jobs"
local lfs = require "lfs"
local menu = require "menu"
local sched = require "sched"

local M = {}

local function put(path, text)
  local f = assert(io.open(path, "wb"))
  local ok = f:write(text)
  return f:close() and ok
end
local function get(path)
  local f, why = io.open(path, "rb")
  if not f then return nil, why end
  local text = f:read("*a")
  f:close()
  return text
end
local function until_true(fn)
  local limit = sched.now() + 60e6
  while not fn() and sched.now() < limit do
    N.md_watchdog_pass()
    sched.run()
    jobs.tick()
  end
  return fn()
end
local function synced()
  local ended, result, why
  local asked = sdram.sync(function(ok, w) ended, result, why = true, ok, w end)
  return asked and until_true(function() return ended end) and result, why
end

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok
  local cfg = { boot = { sdram = true } }

  for path, left in pairs { ["SD:/kernel8-rpi4.img"] = true, ["SD:/Start4.elf"] = true, ["SD:/overlays/x.dtbo"] = true,
      ["SD:/recordings/tiger/0001.wav"] = true, ["SD:/performance.lua"] = false, ["SD:/firmware/LICENCE"] = false,
      ["SD:/lua/kernel8.img"] = false, ["SD:/sysex/voice/000001_A.syx"] = false } do
    check(sdram.left(path) == left, path .. ": left out or not")
  end
  check(config.default("boot.sdram") == false and sdram.status().state == "off", "off, unless it is asked for")
  check(synced(), "a sync with the card in use: nothing to do")

  -- It does not fit
  local keep, problems = sdram.KeepFree, fault.problem_count
  sdram.KeepFree = 1
  sdram.start(cfg)
  until_true(function() return fault.problem_count > problems end)
  sdram.KeepFree = keep
  check(fault.problem_count == problems + 1 and sdram.status().state == "off", "what does not fit is a problem, and the card is used on")
  check(put("SD:/sdram-test.txt", "on the card") and get("SD:/sdram-test.txt") == "on the card", "a file, the card in use")

  -- It does
  local big = ("0123456789abcdef"):rep(20000)
  put("SD:/kernel-sdram-test.img", big)
  sdram.start(cfg)
  check(sdram.status().state == "off" or sdram.status().state == "loading", "it loads later")
  sched.run()
  check(put("SD:/sdram-test-2.txt", "as it loads"), "a file written as it loads")
  check(until_true(function() return sdram.status().state == "on" end), "loaded: " .. sdram.text())
  local writes = N.test.md_card_writes()
  check(card.in_ram() and not card.locked() and sdram.status().held > 100, "in RAM")
  check(get("SD:/sdram-test.txt") == "on the card" and get("SD:/sdram-test-2.txt") == "as it loads", "read from RAM")
  local text, why = get("SD:/kernel-sdram-test.img")
  check(text == nil and why == "not in RAM (boot.sdram): SD:/kernel-sdram-test.img", "a kernel is not read: " .. tostring(why))
  check(lfs.attributes("SD:/kernel-sdram-test.img", "size") == #big, "but it is in the listings")
  check(sdram.text() == "in RAM" or sdram.status().unwritten > 0, sdram.text())

  check(put("SD:/kernel-sdram-test.img", big .. "new") and get("SD:/kernel-sdram-test.img") == big .. "new", "a new kernel is")
  check(put("SD:/sdram-test.txt", "in RAM") and get("SD:/sdram-test.txt") == "in RAM", "a file written in RAM")
  check(sdram.status().unwritten > 300 and sdram.text():find("not on the card", 1, true), "it is said: " .. sdram.text())
  check(N.test.md_card_writes() == writes, "nothing went to the card")
  check(synced() and sdram.status().unwritten == 0 and sdram.text() == "in RAM", "a sync")
  check(select(3, menu.message_text()):find("MB") or select(3, menu.message_text()):find("KB"), "how much, on the display")

  local ended
  jobs.add { kind = "write", fn = function() return put("SD:/sdram-test.txt", "before the sync") end }
  require("actions").run("sync")
  jobs.add { kind = "after", fn = function() return true end, done = function() ended = sdram.status().unwritten end }
  until_true(function() return ended end)
  check(ended == 0, "a sync asked for after a save has it")

  for _, name in ipairs { "sdram-test.txt", "sdram-test-2.txt", "kernel-sdram-test.img" } do os.remove("SD:/" .. name) end
  check(synced(), "a last sync")
  menu.dismiss()
  return checks.done()
end

return M
