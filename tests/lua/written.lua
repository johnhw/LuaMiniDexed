-- For the tests: what waits to be written to the card is written now (jobs.lua: it takes some passes).
-- written()

local jobs = require "jobs"
local native = require "native"

return function()
  while jobs.busy() do
    native.md_watchdog_kick()
    jobs.tick()
  end
end
