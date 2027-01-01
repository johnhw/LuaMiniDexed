-- For tests/core-showcase.sh, on the card as lua/showtest.lua
local S, N = require "synth", require "native"
local performance, fault, sequence = require "performance", require "fault", require "sequence"
local M = {}

local id, problems, struck
local function all(fn) for tg = 1, N.md_tg_count() do if fn(tg) then return true end end return false end
-- (what sequence hands to the engine is heard by no hook: its sequences are caught as they are made)
local new = sequence.new
function sequence.new(...)
  struck = new(...)
  return struck
end

function M.load(n)
  id, problems, struck = n, fault.problem_count, nil
  performance.select(n, nil, nil, 126)
end
function M.loaded()
  return performance.current() == id and performance.loaded_bank() == 126 and not all(S.voice_waits)
end
function M.playing()
  print("SHOW", id, fault.problem_count - problems, performance.name(), table.concat(fault.summary(), "; "))
  local at = id
  performance.ask_edited(function(_, _, edited) print("EDITED", at, edited) end)
  print("PLAYS", id, struck ~= nil and struck:state() == "playing", all(function(tg) return N.md_tg_peak(tg) > 0.001 end))
end
function M.mine()               -- its tune is not heard any more, and the key is
  print("MINE", id, struck:state() == "stopped" or struck.muted[1] == true, all(function(tg) local v = S.voice_info(tg, 1) return v ~= nil end))
end
function M.next()
  require("actions").run("showcase_next")
  id = nil
end
local loaded = M.loaded
function M.loaded()
  if id then return loaded() end
  return performance.loaded_bank() == 126 and not all(S.voice_waits)
end
function M.nexted() print("NEXT", performance.current()) end
return M
