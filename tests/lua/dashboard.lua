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
--   9. The recorder on it, in each state (record.status answered by the
--      test): the square, the mode, the time, the bar; the file, without its
--      volume and "recordings/"; and the oversampling in the Stats.
--  10. A keyboard that repeats its report does not light its square.
-- The hash covers each check's name and whether it passed.

local native = require "native"
local config = require "config"
local scripts = require "scripts"
local screen = require "screen"
local panels = require "panels"
local fault = require "fault"
local hooks = require "hooks"
local screentest = require "tests.screentest"

local M = {}

local Slot = "screen.dashboard"

function M.run(log)
  if not screentest.available(log) then return false end
  local checks = require("tests.check").new(log)
  local check = checks.ok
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

  -- 9. the recorder, and the oversampling
  local record = require "record"
  local status, now = record.status, nil
  record.status = function() return now end
  -- a row of a panel with these words in it
  local function row_with(name, words)
    local pane = panels.get(name) and panels.get(name).text_pane
    for r = 0, pane and pane.h - 1 or -1 do
      local text = pane:read(0, r, pane.w)
      if text:find(words, 1, true) then return text end
    end
  end
  local File = "SD:/recordings/tiger/acre-ruby/0002.wav"
  for _, c in ipairs {
    { "off", "off", 0, 0, 0, "Off", "", "off" },
    { "ready", "once", 0, 600, 0, "Once", "0:00/10:00", "ready", "idle" },
    { "recording", "once", 205, 600, 205, "Once", "3:25/10:00", "recording" },
    { "a loop's first round", "loop", 59, 600, 59, "Loop \236", "0:59/10:00", "recording", "recording" },
    { "a loop going round", "loop", 600, 600, 4000, "Loop \236", "last 10:00", "recording", "recording" },
    { "full", "once", 600, 600, 600, "Once", "10:00/10:00", "memory full" },
    { "held", "once", 95, 600, 95, "Once", "1:35/10:00", "not saved" },
    { "saving", "loop", 600, 600, 4000, "Loop \236", "last 10:00", "SAVING 45%" },
    { "preparing", "once", 95, 600, 95, "Once", "1:35/10:00", "preparing 30%", "saving" },
    { "saved", "once", 95, 600, 95, "Once", "1:35/10:00", "saved" },
  } do
    now = { state = c[9] or c[1], mode = c[2], seconds = c[3], max_seconds = c[4], recorded = c[5],
            next_file = File }
    if now.state == "saving" then
      now.saving = { done = c[1] == "saving" and 45 or 0, total = 100, file = File:gsub("0002", "0001"),
                     preparing = c[1] == "preparing" and 0.3 or nil }
    end
    config.set(Slot, "")
    config.set(Slot, "hdmilayout")
    panels.update(30)
    local line, bar = row_with("audio", "Rec\254") or "", row_with("audio", c[8]) or ""
    check(line:find(c[6], 1, true) and line:find(c[7], 1, true) and bar:find("[", 1, true),
          "the recorder, " .. c[1])
    if line == "" or bar == "" then log(("%s: %q %q"):format(c[1], line, bar)) end
    local file = row_with("configuration", "Recording") or ""
    check(file:find(c[1] == "off" and " off" or now.saving and " tiger/acre-ruby/0001.wav"
                    or " tiger/acre-ruby/0002.wav", 1, true), "its file, " .. c[1])
  end
  record.status = status
  check(row_with("stats", "Over    1x"),
        "the oversampling: 1x")

  -- 10. the Audio panel's KBD square: keys, not a keyboard's repeats of the
  -- same report
  local ffi = require "ffi"
  local report = ffi.new("uint8_t[8]")
  local function square(label)
    panels.update(1)
    local pane = panels.get("audio").text_pane
    for r = 0, pane.h - 1 do
      local text, colours = pane:read(0, r, pane.w)
      local at = text:find(label, 1, true)
      if at then return colours[at + 3] end
    end
  end
  local function keyed(key)
    report[2] = key
    hooks.run("keys", report, 7, "t_ukbd")
    return square "KBD"
  end
  panels.update(30)
  keyed(0)
  panels.update(30)
  local unlit = keyed(0)
  check(unlit == keyed(0), "the same report again: unlit")
  check(keyed(4) ~= unlit, "a key: lit")
  panels.update(30)
  check(keyed(4) == unlit, "held, the report repeated: unlit")
  check(keyed(0) ~= unlit, "let go: lit")
  panels.update(30)
  local midi = require "midi"
  check(square "BLE" == unlit, "Bluetooth, nothing played: unlit")
  midi.counts.device.ble = (midi.counts.device.ble or 0) + 1    -- (as one that came in)
  check(square "BLE" ~= unlit and square "USB" == unlit, "a message by Bluetooth: its own is lit")
  config.set(Slot, "")

  config.set(Slot, before)
  return checks.done()
end

return M
