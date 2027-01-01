-- storage.lua: USB drives, mounted as they are plugged in and let go as
-- they are taken out (FAT32 or exFAT; up to three: USB:, USB2:, USB3:).
--
--   storage.mounted(volume)    true if mounted ("USB:"); false and why if
--                              plugged in but not mountable; nil if absent
--   storage.label(volume)      a mounted drive's name, "MYTAKES", as a computer shows it; nil: it has none
--   storage.named(name)        the mounted drive of that name (capitals or not): its volume; the first, if two have it; or nil
--   storage.first()            the first drive that is mounted: its volume, or nil
--   storage.hold(volume, on [, who])   a file is being written there (record.lua's save; who: another's,
--                              each for itself): it is not let go meanwhile
--   storage.writing(volume)    true while one is (held)
--   storage.poll()             (the boot starts it every M.PollMs; tests)
--
-- The hook point storage.changed (volume, mounted) runs at each change:
-- mounted true, false (plugged in, not mountable: unformatted, or a file
-- system FatFs does not read) or nil (taken out).

local ffi = require "ffi"
local native = require "native"
local hooks = require "hooks"
local sched = require("sched").own
local fault = require "fault"
local files = require "files"
local jobs = require "jobs"
local lfs = require "lfs"
local util = require "util"
local log = util.logger("storage")

local M = {}

M.PollMs = 500
M.Drives = { { device = "umsd1", volume = "USB:" }, { device = "umsd2", volume = "USB2:" },
             { device = "umsd3", volume = "USB3:" } }

-- (md_fs_mount: another task, the FTP server's, is in a file there: the next poll tries again)
local InUse = -16

-- SHARED: the poll mounts and lets go, a recording holds a drive over many passes; guard: one context: the main loop
local state = {}                -- volume = true (mounted), false (not mountable)
local why = {}                  -- volume = why it was not mountable
local label = {}                -- volume = its name
local held = {}                 -- [volume] = { [who] = true } while files are written there

function M.mounted(volume)
  local s = state[volume]
  if s == false then return false, why[volume] end
  return s
end

function M.first()
  for _, d in ipairs(M.Drives) do
    if state[d.volume] then return d.volume end
  end
end

function M.label(volume) return label[volume] end
function M.named(name)
  for _, d in ipairs(M.Drives) do
    local its = state[d.volume] and label[d.volume]
    if its and its:upper() == name:upper() then return d.volume end
  end
end

function M.hold(volume, on, who)
  local by = held[volume] or {}
  by[who or "recorder"] = on or nil
  held[volume] = next(by) and by or nil
end
function M.writing(volume) return held[volume] ~= nil end

local function changed(volume)
  if package.loaded.stick then require("stick").changed(volume) end
  if hooks.lists["storage.changed"] then hooks.run("storage.changed", volume, state[volume]) end
end

function M.poll()
  for _, d in ipairs(M.Drives) do
    local present = native.md_device_present(d.device) == 1
    local v = d.volume
    if present and state[v] == nil then
      local r = native.md_fs_mount(v, 1)
      if r ~= InUse then
        state[v] = r == 1
        if r == 1 then
          local text = ffi.new("char[?]", 36)
          label[v] = native.md_fs_label(v, text) == 1 and ffi.string(text) or nil
          log("%s mounted (%s%s)", v, d.device, label[v] and ", " .. label[v] or "")
          -- (exFAT: counted, a second at most; then a recording knows how long there is room for)
          if native.md_fs_free_kb(v) < 0 then
            jobs.add { kind = "space", where = v, fn = function()
              local ok, err = files.beside(lfs.count_free, v)
              if not ok then log.warn("%s: what it has free is not known: %s", v, tostring(err)) end
              return true
            end }
          end
        else
          why[v] = lfs.error_text(-r)
          log.warn("%s (%s) not mounted: %s", v, d.device, why[v])
        end
        changed(v)
      end
    elseif not present and state[v] ~= nil and not held[v] then
      if not state[v] or native.md_fs_mount(v, 0) ~= InUse then
        state[v], why[v], label[v] = nil, nil, nil
        log("%s taken out", v)
        changed(v)
      end
    end
  end
end

function M.boot()
  M.poll()
  sched.every(M.PollMs, function() fault.call("storage", M.poll) end)
end

return M
