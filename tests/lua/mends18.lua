-- Test of the mends with which lua-1.8 began: run with the console command "test mends18".
--
--   a setting      keeps a copy of the table it is given: what the caller writes in its own later is not in it
--   drives         record.target finds the first drive there is, or the one it names (USB2:)
--   a large file   is not deleted at once, but by a job
--
-- Leaves nothing behind.

local config = require "config"
local jobs = require "jobs"
local lfs = require "lfs"
local native = require "native"
local record = require "record"
local storage = require "storage"
local written = require "tests.written"

local M = {}

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok

  -- a setting
  local was = config.current.modules
  local mine = { jobs = { StepUs = 2000 } }
  check(config.set("modules", mine), "modules set")
  mine.jobs.StepUs = 5
  mine.jobs.more = mine
  check(config.current.modules.jobs.StepUs == 2000 and config.current.modules.jobs.more == nil,
        "the setting has its own table")
  check(pcall(config.changes), "the changes can be told")
  config.set("modules", was)

  -- drives: two that are there, then the first taken out
  local there, present, mount, free = {}, native.md_device_present, native.md_fs_mount, native.md_fs_free_kb
  local names, label = {}, native.md_fs_label
  local cfg = require("util").copy(config.current)
  local ok, err = pcall(function()
    native.md_device_present = function(name) return there[name] and 1 or 0 end
    native.md_fs_mount = function() return 1 end
    native.md_fs_free_kb = function() return 1000 end
    native.md_fs_label = function(volume, text)
      if names[volume] then require("ffi").copy(text, names[volume]) end
      return names[volume] and 1 or 0
    end
    local function file(target)
      storage.poll()
      cfg.record.target, cfg.record.mode, cfg.record.naming = target, "off", "basic"
      record.configure(cfg)
      local path, why = record.next_file()
      return path and path:match("^%w+:") or tostring(why)
    end
    storage.poll()
    check(file("auto") == "SD:", "no drive: the card")
    there.umsd1, there.umsd2 = true, true
    check(file("auto") == "USB:", "two drives: the first")
    check(file("USB2:") == "USB2:", "two drives: the second, if it is asked for")
    check(file("SD:") == "SD:", "two drives: the card, if it is asked for")
    -- by its name, whichever port it is in
    names["USB:"], names["USB2:"] = "MYTAKES", "Other"
    there.umsd1, there.umsd2 = nil, nil
    check(file("MYTAKES") == "no USB drive called MYTAKES", "a drive by its name, not there: refused, and why", file("MYTAKES"))
    there.umsd1, there.umsd2 = true, true
    check(file("mytakes") == "USB:" and file("OTHER") == "USB2:", "a drive by its name, capitals or not")
    names["USB:"], names["USB2:"] = "Other", "MYTAKES"
    there.umsd1, there.umsd2 = nil, nil
    storage.poll()
    there.umsd1, there.umsd2 = true, true
    check(file("MYTAKES") == "USB2:", "the drives the other way round: that name still")
    names["USB:"] = "MYTAKES"
    there.umsd1 = nil
    storage.poll()
    there.umsd1 = true
    check(file("MYTAKES") == "USB:", "two of one name: the first")
    names["USB:"] = nil
    there.umsd1 = nil
    check(file("auto") == "USB2:", "the first taken out: the one that is left")
    check(not file("USB:"):find("^%w+:$"), "the first taken out, and asked for: none")
    there.umsd2 = nil
    check(file("auto") == "SD:", "both taken out: the card")
  end)
  native.md_device_present, native.md_fs_mount, native.md_fs_free_kb = present, mount, free
  native.md_fs_label = label
  storage.poll()
  record.configure(config.current)
  check(ok, "drives: " .. tostring(err))

  -- a large file
  local path, largest = "SD:/t_mends18.bin", lfs.LargestRemove
  local f = io.open(path, "wb")
  f:write(("x"):rep(5000))
  f:close()
  lfs.LargestRemove = 4000
  local done, why = os.remove(path)
  check(not done and tostring(why):find("jobs.remove_file", 1, true) and lfs.attributes(path), "not at once: " .. tostring(why))
  local told
  jobs.remove_file(path, function(...) told = { ... } end)
  written()
  check(told and told[1] == true and lfs.absent(path), "by a job, and it says so")
  lfs.LargestRemove = largest
  local missing
  jobs.remove_file(path, function(yes, reason) missing = { yes, reason } end)
  written()
  check(missing and not missing[1] and missing[2], "one that is not there: said")

  return checks.done()
end

return M
