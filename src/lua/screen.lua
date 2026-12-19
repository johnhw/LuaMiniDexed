-- screen.lua: the HDMI console (notes/hdmi.md; C++: core/screenconsole.cpp).
-- For now its rate: screen.fps and screen.budget_us, applied at boot and
-- whenever they change. screen.enabled is read by C++ at boot only.
--
--   screen.configure(cfg)   applies cfg.screen (main.lua's boot)
--   screen.stats(reset)     the console's counts and the main loop's times
--                           (md_screen_info: see lua_support/luaapi.h)

local ffi = require "ffi"
local native = require "native"
local config = require "config"

local M = {}

function M.configure(cfg)
  native.md_screen_rate(cfg.screen.fps, cfg.screen.budget_us)
end

function M.stats(reset)
  local s = ffi.new("md_screen_info")
  native.md_screen_stats(s, reset and 1 or 0)
  return s
end

config.on_change({ "screen.fps", "screen.budget_us" }, M.configure)

return M
