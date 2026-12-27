-- collector.lua: Lua's garbage collected a little in each pass of the main loop, not all at once.
--
--   collector.tick()     from the main loop, at the end of each pass: once Lua's memory has grown by
--                        collector.Grown percent since the last cycle, a part of the next one, about
--                        collector.SliceUs long; longer, up to collector.MostUs, while much is added
--                        (collector.KBUs for each KB); else nothing
--   collector.base       KB there were after the last cycle
--
-- LuaJIT collects as memory is asked for: a step for each KB, from the moment that there is twice what the
-- last cycle left. Marking what is in use is quick, but a step of the sweep looks at 200 objects, 0.14 ms on
-- a Pi 4 if they are garbage. So whoever made 100 KB at the wrong moment (a menu opened, a performance's
-- step) waited 20 to 35 ms for all that others had left, and notes with it. Here most cycles are over
-- before LuaJIT would begin one: it still does if garbage is made faster than this may take it away.
-- Its settings (collectgarbage "setpause", "stop") mean what they did.

local native = require "native"

local M = {}

M.Grown = 25                    -- percent
M.SliceUs = 100                 -- us of a pass
M.MostUs = 1000
M.KBUs = 20                     -- (what a cycle takes, 14 us for each KB in use on a Pi 4, must be done
                                -- before what is in use has doubled)

local collectgarbage = collectgarbage
local clock = native.md_clock_us

M.base = collectgarbage "count"
local working = false           -- within a cycle
local left = 0                  -- KB as the last pass ended
local owed = 0                  -- us, for what was added since the cycle began

function M.tick()
  if not collectgarbage "isrunning" then        -- (stopped by a script, perhaps within a cycle: so it stays)
    working = false
    return
  end
  local kb = collectgarbage "count"
  if not working then
    if kb < M.base then M.base = kb end         -- (another collected: collectgarbage())
    if kb < M.base * (1 + M.Grown / 100) then return end
    working, left, owed = true, kb, 0
  end
  owed = owed + M.KBUs * math.max(0, kb - left)
  local from, us = clock(), math.min(math.max(M.SliceUs, owed), M.MostUs)
  owed = math.max(0, owed - us)
  local ended
  repeat ended = collectgarbage("step", 0) until ended or clock() - from >= us
  if ended then
    working, M.base = false, collectgarbage "count"
    return
  end
  kb = collectgarbage "count"
  left = kb
  -- (a step asked for has LuaJIT go on at the next KB: put back to where it would have begun)
  local pause = collectgarbage("setpause", 0)
  local at = M.base * pause / kb        -- percent of what there is now
  collectgarbage("setpause", math.floor(at))
  collectgarbage("restart", at > 100 and -1 or 0)
  collectgarbage("setpause", pause)
end

return M
