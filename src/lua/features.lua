-- features.lua: the optional parts, each only in a kernel that was built with it (notes/optional-parts.md).
--
--   features.List          a row each: { module, native = one of its natives, by which it is known to be there, setting =
--                          the setting that wants it, absent = what is said when that is on and the part is not there }
--   features.start(cfg)    the boot, once the sound runs
--   features.goodbye()     before a reboot
--   features.console(c)    c: the console's commands, by name
--
-- A part's module may have each of those three functions, and is not loaded where the part is not there.

local fault = require "fault"
local native = require "native"
local util = require "util"

local M = {}

M.List = {
  { "bluetooth", native = "md_ble_start", setting = "bluetooth.midi",
    absent = "not in this kernel: it is an experiment, for who builds one with BLE=1 (docs/configuring.md)" },
}

function M.start(cfg)
  for _, f in ipairs(M.List) do
    if native[f.native] then
      require(f[1]).start(cfg)
    elseif util.lookup(cfg, f.setting) then
      fault.warn(f[1], f.absent)
    end
  end
end

function M.goodbye()
  for _, f in ipairs(M.List) do
    local module = package.loaded[f[1]]
    if type(module) == "table" and module.goodbye then fault.call(f[1], module.goodbye) end
  end
end

function M.console(commands)
  for _, f in ipairs(M.List) do
    if native[f.native] and require(f[1]).console then require(f[1]).console(commands) end
  end
end

return M
