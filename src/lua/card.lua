-- card.lua: the SD card's lock, and the boot's mode (the setting boot.mode;
-- docs/configuring.md, Read-only, iron and lockdown).
--
--   card.locked()            true if nothing can write to the SD card's files (USB
--                            drives can be written as ever). Not once they are in RAM
--                            (boot.sdram), where they can be in every mode: the card itself is not
--   card.in_ram()            true once they are (sdram.lua; sdram.sync writes them to the card)
--   card.mode()              this boot's: "normal", "readonly", "iron", ... (bootmodes.lua)
--   card.reboot(mode, minutes)   reboots into mode, for that boot only ("normal"
--                            opens a locked card); nil and why if there is
--                            no such mode. nil: as boot.mode has it. minutes (1 to
--                            M.MostMinutes): so long after it has started, that boot
--                            reboots again by itself, as boot.mode has it.
--                            A recording, a performance or another file being saved is waited for,
--                            M.RebootWait at most; asked again meanwhile: at once
--   card.reboot_asked()      C++ was asked for a reboot (a SysEx, FTP, the reset
--                            button; the mode is set): the same
--   card.reset_asked()       a full reset comes: what waits to be written is written, at once
--   card.on_card(path)       true if path is on the SD card
--   card.refusal(path, show) nil if path may be written; else why not, a
--                            sentence, which the display shows too if show
--
-- C++ keeps the lock (src/support/bootmode.h): the card's driver refuses
-- every write, whoever asks. This module says so in words: lfs.lua asks it
-- before a file is opened to write, made, renamed or removed. What writes
-- by itself (the log at the boot, the last good settings) looks at
-- card.locked() first and does without, silently.

local native = require "native"
local log = require("util").logger("card")

local M = {}

M.Modes = require("bootmodes").names()          -- (CBootMode::TMode, from 0)
M.MostMinutes = 1440
M.ShowTime = 4000                               -- ms the display says a write was refused
M.ResetWait = 3                                 -- seconds
M.RebootWait = native.constants.RebootLatest - 30       -- s (300: C++ waits no longer than RebootLatest)

-- (kept: the card is locked, or not, for the whole boot. Only its first
-- moments, as config.load runs, are locked whatever the mode)
local settled
local function boot_mode()
  if not settled then
    local mode = native.md_boot_mode()
    if mode >= #M.Modes then return nil end     -- (not settled yet)
    settled = mode
  end
  return settled
end

function M.mode() return M.Modes[(boot_mode() or 0) + 1] end

function M.in_ram() return native.md_sdram_state() == 2 end
function M.locked() return native.md_card_locked() == 1 and not M.in_ram() end

-- (the services on the network withdrawn first, while the reboot waits a moment)
local function goodbye()
  local net = package.loaded.net
  if type(net) == "table" then require("fault").call("net", net.goodbye) end
  require("features").goodbye()
end

-- What a reboot would cut off: a recording is in memory only until it is saved
local function saving()
  local record, performance = package.loaded.record, package.loaded.performance
  if type(record) == "table" and record.status().saving then return "a recording" end
  if type(performance) == "table" and performance.busy() then return "a file" end
end

-- What these modules save a while after its last change is asked for now
local function finish(names)
  for _, name in ipairs(names) do
    local module = package.loaded[name]
    if type(module) == "table" and module.finish then require("fault").call("card", module.finish) end
  end
end

-- go() once nothing is being saved. (Sched, fault and the display are required
-- where used: they load after this module.)
local waiting                   -- the task that waits
-- CRITICAL (transaction): a restart cuts a save, or never comes; held by: jobs and recordings ended first, for M.RebootWait at most
local function when_saved(go)
  local fault, sched = require "fault", require("sched").own
  local function look()
    local ok, what = fault.call("card", saving)
    return ok and what
  end
  -- (a recording that is written as it is made ends here: it would go on for ever. And what is saved
  -- a while after its last change is so now)
  finish { "record", "venue", "scriptdata", "asleft" }
  local what = not waiting and look()
  if waiting then sched.cancel(waiting) waiting = nil end
  if not what then goodbye() go() return end
  log("%s is being saved: the reboot waits for it (ask again for one at once)", what)
  local display = package.loaded.display
  if type(display) == "table" then
    fault.call("card", display.message, "Restart", "Saving first", what, M.ShowTime)
  end
  local latest = sched.now() + M.RebootWait * 1e6
  waiting = sched.every(100, function()
    if look() and sched.now() < latest then return end
    sched.cancel(waiting)
    waiting = nil
    goodbye()
    go()
  end)
end

function M.reboot_asked() when_saved(native.md_reboot) end

-- A full reset comes (kernel.cpp): what waits to be written is written first, at once, for M.ResetWait at most
-- CRITICAL (transaction): what waits to be written is lost with a reset; held by: written at once, whoever has the card, for M.ResetWait at most
function M.reset_asked()
  local fault, jobs = require "fault", require "jobs"
  finish { "venue", "scriptdata", "asleft" }
  local latest = native.md_clock_us() + M.ResetWait * 1e6
  while jobs.busy() and native.md_clock_us() < latest do
    native.md_watchdog_kick()
    fault.call("card", jobs.tick, true)         -- (an upload in the middle of a write stays there: nobody yields here)
  end
end

function M.reboot(mode, minutes)
  minutes = minutes or 0
  if minutes ~= math.floor(minutes) or minutes < 0 or minutes > M.MostMinutes then
    return nil, ("%s is not 1 to %d minutes"):format(tostring(minutes), M.MostMinutes)
  end
  if mode == nil then when_saved(native.md_reboot) return true end
  for i, name in ipairs(M.Modes) do
    if name == mode then
      when_saved(function() native.md_reboot_as(i - 1, minutes) end)
      return true
    end
  end
  return nil, ("%s is not %s"):format(tostring(mode), table.concat(M.Modes, ", "))
end

-- (a path with no volume is the card's: FatFs's first)
function M.on_card(path)
  local volume = tostring(path):match("^%s*(%w+):")
  return volume == nil or volume:upper() == "SD"
end

function M.refusal(path, show)
  if not M.locked() or not M.on_card(path) then return nil end
  local display = show and boot_mode() and package.loaded.display
  if type(display) == "table" then      -- (not while it loads)
    require("fault").call("card", display.message, "Not saved", "Read-only",
      "SD card (" .. M.mode() .. ")", M.ShowTime)
  end
  -- (the display may have room for the first words only)
  return ("read-only SD card (boot.mode %s): %s"):format(M.mode(), tostring(path))
end

return M
