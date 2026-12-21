-- Test of the dashboard setting (screen.dashboard: screenui.dashboard,
-- scripts.choose). Run with the console command "test dashboard".
--
--   1. The default is hdmilayout; the test card sets "" (the plain log
--      screen at boot): nothing loaded.
--   2. Set to hdmilayout: loaded from SD:/lua/library/, its panels shown.
--   3. A reset (scripts.reset) loads it again.
--   4. "": unloaded, the setting's layout back.
--   5. A name not on the card: a problem (fault.warn), the plain screen,
--      nothing loaded; then hdmilayout again replaces nothing it should not.
--   6. A script loaded another way is left alone by the setting.
--   7. One held by the setting and a performance (scripts.need) stays while
--      either names it; one unloaded by hand is loaded again by a reset.
--   8. Not loaded (quietly: no problem) in safe mode, nor while another
--      script's layout is shown (it is kept); the dashboard's own layout
--      does not stop another dashboard replacing it.
-- The hash covers each check's name and whether it passed.

local native = require "native"
local config = require "config"
local scripts = require "scripts"
local screen = require "screen"
local panels = require "panels"
local fault = require "fault"
local hash = require "tests.hash"
local screentest = require "tests.screentest"

local M = {}

local Slot = "screen.dashboard"

function M.run(log)
  if not screentest.available(log) then return false end
  local h = hash.new()
  local failed = 0
  local function check(ok, what)
    h:add(what .. (ok and " ok" or " failed"))
    if not ok then
      failed = failed + 1
      log("FAILED: " .. what)
    end
  end
  local function plain() return #screen.panes == 1 and screen.panes[1].name == "log" end
  local before = config.get(Slot)

  -- 1. the default, and the test card's
  check(config.default(Slot) == "hdmilayout", "the default: hdmilayout")
  check(before == "" and not scripts.is_loaded("hdmilayout") and scripts.held[Slot] == nil,
        "the test card's \"\": nothing loaded at boot")
  check(plain(), "the plain log screen")

  -- 2. hdmilayout
  config.set(Slot, "hdmilayout")
  local c = scripts.held[Slot]
  check(scripts.is_loaded("hdmilayout") and c and c.hdmilayout == scripts.LibraryDir .. "/hdmilayout.lua",
        "set: loaded from the library")
  check(panels.get("synth") ~= nil and panels.get("stats") ~= nil, "its panels shown")
  check(screen.layout_owner() == "hdmilayout", "its layout, by its owner")

  -- 3. a reset loads it again
  scripts.reset()
  check(scripts.is_loaded("hdmilayout") and scripts.held[Slot] ~= nil
        and panels.get("synth") ~= nil, "after a reset: loaded again")

  -- 4. none
  config.set(Slot, "")
  check(not scripts.is_loaded("hdmilayout") and scripts.held[Slot] == nil, "\"\": unloaded")
  check(panels.get("synth") == nil and plain(), "\"\": the setting's layout back")

  -- 5. one not on the card
  local count = fault.problem_count
  config.set(Slot, "t_nosuchdash")
  local p = fault.problems[#fault.problems]
  check(fault.problem_count == count + 1 and p and p.where == Slot
        and tostring(p.text):find("t_nosuchdash: not on the card", 1, true) ~= nil,
        "a missing script: a problem")
  check(not scripts.is_loaded("t_nosuchdash") and scripts.held[Slot] == nil and plain(),
        "a missing script: the plain screen")
  config.set(Slot, "hdmilayout")
  check(scripts.is_loaded("hdmilayout"), "then hdmilayout again")
  config.set(Slot, "")

  -- 6. loaded another way: the setting neither loads nor unloads it
  check(scripts.load("t_dash", "return {}", "test"), "a script loaded by hand")
  check(scripts.choose(Slot, "t_dash") and scripts.held[Slot] == nil,
        "chosen while loaded: left as it is")
  check(scripts.choose(Slot, "") and scripts.is_loaded("t_dash"), "\"\": still loaded")
  scripts.unload("t_dash")

  -- 7. held by the setting and a performance: there while either names it;
  -- unloaded by hand, a reset loads it again
  config.set(Slot, "hdmilayout")
  check(#scripts.need("hdmilayout") == 0 and scripts.held.performance ~= nil, "a performance's too")
  scripts.need("")
  check(scripts.is_loaded("hdmilayout"), "the performance's gone: still the setting's")
  scripts.unload("hdmilayout")
  scripts.reset()
  check(scripts.is_loaded("hdmilayout"), "unloaded by hand: a reset loads it again")
  scripts.need("hdmilayout")
  config.set(Slot, "")
  check(scripts.is_loaded("hdmilayout"), "the setting's gone: still the performance's")
  scripts.need("")
  check(not scripts.is_loaded("hdmilayout"), "neither's: unloaded")

  -- 8. quietly not loaded
  count = fault.problem_count
  native.safe = true
  config.set(Slot, "hdmilayout")
  native.safe = false
  check(not scripts.is_loaded("hdmilayout") and fault.problem_count == count,
        "safe mode: not loaded, no problem")
  config.set(Slot, "")
  local own = "require('screen').layout({ { name = 't', x = 0, y = 0, w = 20, h = 5 } })"
  check(scripts.load("t_layout", own, "test"), "a script's own layout")
  config.set(Slot, "hdmilayout")
  check(not scripts.is_loaded("hdmilayout") and screen.pane("t") ~= nil
        and fault.problem_count == count, "its layout kept, no problem")
  scripts.unload("t_layout")
  config.set(Slot, "")
  config.set(Slot, "hdmilayout")
  check(scripts.load("t_dash2", "return {}", "test"), "another dashboard")
  config.set(Slot, "t_dash2")
  check(not scripts.is_loaded("hdmilayout"), "replaces the one before")
  config.set(Slot, "")
  scripts.unload("t_dash2")

  config.set(Slot, before)
  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
