-- nouse.lua: what can do nothing now is not in the menus, and what a restart would lose (notes/ui-graph.md, Recommendations).
--
--   1. Performance > USB Drive only with a drive that has sounds; MIDI > Learn > Save as File only with something learnt
--      from a USB device
--   2. Delete passes over the start-up sound, which it cannot delete
--   3. A bank with no performance can be come to (to be saved in), and says that it is empty
--   4. SD Card > Unlock with changes that are not saved: on a USB drive first, if there is one; else it asks

local card = require "card"
local learn = require "learn"
local lfs = require "lfs"
local log = require("util").logger("test nouse")
local hooks = require "hooks"
local menu = require "menu"
local perf = require "perffile"
local performance = require "performance"
local stick = require "stick"
local sched = require "sched"
local storage = require "storage"
local synth = require "synth"
local datafile = require "datafile"
local pump = require "tests.pump"

local M = {}
local Root = "SD:/test-nouse"

local function settle()
  pump.wait(30, function() sched.run() performance.tick() end)
  pump.settle(sched.run)
end

local function gone(path)
  if lfs.attributes(path, "mode") == "directory" then
    local names = {}
    lfs.each(path, function(name) names[#names + 1] = name end)
    for _, name in ipairs(names) do gone(path .. "/" .. name) end
    lfs.rmdir(path)
  else os.remove(path) end
end

function M.run()
  local check = require("tests.check").new(log)
  local before, where, bank = performance.capture(), performance.where(), performance.bank()
  local first, drives, list = storage.first, stick.drives, learn.list
  local mode, reboot = card.mode, card.reboot
  local Empty = perf.Dir .. "/127_ZZ Nothing"
  local function shown(path, name)
    assert(menu.go(path))
    local names = menu.choices().names
    for _, n in ipairs(names) do if n == name then return true end end
    return false
  end
  local function up(n) for _ = 1, n or 1 do menu.event("up") end end

  local ok, err = pcall(function()
    -- 1
    stick.drives = function() return {} end
    check("no drive: not shown", shown("/Performance", "USB Drive"), false)
    local went, why = menu.go("/Performance/USB Drive")
    check("... and a button that goes there says why", went == false and why:find("does nothing now", 1, true) ~= nil, true)
    stick.drives = function() return { { root = "USB:", title = "GIG" } } end
    check("a drive: shown", shown("/Performance", "USB Drive"), true)
    learn.list = function() return { { channel = 1, cc = 20, name = "Cutoff" } } end
    check("nothing learnt from USB: no file", shown("/MIDI/Learn", "Save as File"), false)
    learn.list = function() return { { channel = 1, cc = 20, name = "Cutoff", usb = "7777:0001" } } end
    check("learnt: a file", shown("/MIDI/Learn", "Save as File"), true)
    learn.list = list

    -- 3
    assert(lfs.mkdirs(Empty))
    hooks.run("storage.changed", Root, nil)
    settle()
    check("an empty bank is one", performance.bank_valid(127), true)
    local said
    performance.bank_select(127)
    performance.first(function(done, text) said = tostring(done) .. " " .. tostring(text) end)
    settle()
    check("it says that it is empty", said, "nil Empty: Save, New")
    performance.save_new("In It", function(done) said = done end)
    settle()
    check("... and is saved in", said and performance.name(1), "In It")

    -- 2
    performance.bank_select(1)
    performance.select(1)
    settle()
    if performance.last() > 1 then
      assert(menu.go("/Performance/Delete"))
      local seen = false
      for _ = 1, performance.last() + 1 do
        seen = seen or menu.value_at(menu.list().highlight).text:find("001:001", 1, true) ~= nil
        up()
      end
      check("Delete: never the start-up sound", seen, false)
      for _, name in ipairs(menu.choices().names) do seen = seen or name:find("^001 ") ~= nil end
      check("... nor in its list", seen, false)
    end
    menu.event("home")

    -- 4
    local restarts = 0
    card.mode = function() return "readonly" end
    card.reboot = function(to) restarts = restarts + (to == "normal" and 1 or 0) end
    menu.reset()
    local function unlock()
      restarts = 0
      assert(menu.go("/SD Card"))
      up()
      menu.event("select")
      settle()
    end
    performance.select(1)
    settle()
    storage.first = function() end
    unlock()
    check("nothing changed: it restarts at once", restarts, 1)
    synth.set(1, "volume", synth.get(1, "volume") == 50 and 51 or 50)
    unlock()
    check("changed, no drive: not yet", restarts, 0)
    check("... it asks, No first", menu.value_at(menu.list().highlight).text, "Lose changes? No")
    menu.event("select")
    check("... No: no restart", restarts, 0)
    unlock()
    up()
    menu.event("select")
    check("... Yes: it restarts", restarts, 1)
    storage.first = function() return Root end
    unlock()
    unlock()
    check("changed, a drive: saved, and it restarts", restarts, 1)
    local files = {}
    assert(lfs.each(Root .. "/performance/" .. performance.AsideBank, function(name) files[#files + 1] = name end))
    table.sort(files)
    check("... a file each time", #files == 2 and files[1]:sub(1, 7) .. files[2]:sub(1, 7), "000001_000002_")
    local text = datafile.read(Root .. "/performance/" .. performance.AsideBank .. "/" .. files[1]) or ""
    check("... of what it was", text:find(("volume = %d"):format(synth.get(1, "volume")), 1, true) ~= nil, true)
  end)
  if not ok then check("no error", err, nil) end
  storage.first, stick.drives, learn.list, card.mode, card.reboot = first, drives, list, mode, reboot
  menu.dismiss()
  menu.reset()
  gone(Root)
  gone(Empty)
  hooks.run("storage.changed", Root, nil)
  settle()
  performance.apply_table(before, where)
  settle()
  if performance.bank() ~= bank then performance.bank_select(bank) settle() end
  menu.event("home")
  return check.done()
end

return M
