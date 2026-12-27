-- Test of reading the log back (md_log_read, logging.recent and
-- logging.save). Run with the console command "test logread".
--
-- A line printed is in the recent text; the text is at most 16 KB; save
-- writes it to a file (removed after).

local N = require "native"
local logging = require "logging"
local performance = require "performance"

local M = {}

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok

  local marker = ("logread marker %d"):format(tonumber(N.md_clock_us()) % 100000)
  print(marker)
  local text = logging.recent()
  check(text:find(marker, 1, true) ~= nil, "the line printed is there")
  check(#text <= 16384, "at most 16 KB")
  -- (written in steps: run them, as the main loop would)
  local function save(path)
    local result
    logging.save(path, function(ok) result = ok == true end)
    local limit = N.md_clock_us() + 5000000
    while result == nil and N.md_clock_us() < limit do
      N.md_watchdog_kick()
      performance.tick()
    end
    return result
  end
  check(save("SD:/logread-test.log") == true, "saved")
  local f = io.open("SD:/logread-test.log", "rb")
  local saved = f and f:read("*a") or ""
  if f then f:close() end
  check(saved:find(marker, 1, true) ~= nil, "the file has it")
  N.md_fs_unlink("SD:/logread-test.log")
  check(save("SD:/no/such/dir/x.log") == false, "a path that cannot be written")

  return checks.done()
end

return M
