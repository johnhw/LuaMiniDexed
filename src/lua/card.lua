-- card.lua: the SD card's lock, and the boot's mode (the setting boot.mode;
-- docs/configuring.md, Read-only, iron and lockdown).
--
--   card.locked()            true if nothing can write to the SD card (USB
--                            drives can be written as ever)
--   card.mode()              this boot's: "normal", "readonly", "iron", ... (bootmodes.lua)
--   card.reboot(mode, minutes)   reboots into mode, for that boot only ("normal"
--                            opens a locked card); nil and why if there is
--                            no such mode. nil: as boot.mode has it. minutes (1 to
--                            M.MostMinutes): so long after it has started, that boot
--                            reboots again by itself, as boot.mode has it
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

local M = {}

M.Modes = require("bootmodes").names()          -- (CBootMode::TMode, from 0)
M.MostMinutes = 1440
M.ShowTime = 4000                               -- ms the display says a write was refused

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

function M.locked() return native.md_card_locked() == 1 end

-- (the services on the network withdrawn first, while the reboot waits a moment)
local function goodbye()
  local net = package.loaded.net
  if type(net) == "table" then require("fault").call("net", net.goodbye) end
end

function M.reboot(mode, minutes)
  minutes = minutes or 0
  if minutes ~= math.floor(minutes) or minutes < 0 or minutes > M.MostMinutes then
    return nil, ("%s is not 1 to %d minutes"):format(tostring(minutes), M.MostMinutes)
  end
  if mode == nil then goodbye() native.md_reboot() return true end
  for i, name in ipairs(M.Modes) do
    if name == mode then goodbye() native.md_reboot_as(i - 1, minutes) return true end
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
  local menu = show and boot_mode() and package.loaded.menu
  if type(menu) == "table" then         -- (not while it loads)
    require("fault").call("card", menu.message, "Not saved", "Read-only",
      "SD card (" .. M.mode() .. ")", M.ShowTime)
  end
  -- (the display may have room for the first words only)
  return ("read-only SD card (boot.mode %s): %s"):format(M.mode(), tostring(path))
end

return M
