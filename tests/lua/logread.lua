-- Test of reading the log back (md_log_read, logging.recent and
-- logging.save). Run with the console command "test logread".
--
-- A line printed is in the recent text; the text is at most 16 KB; save
-- writes it to a file (removed after).

local N = require "native"
local logging = require "logging"
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(cond, what)
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end

  local marker = ("logread marker %d"):format(tonumber(N.md_clock_us()) % 100000)
  print(marker)
  local text = logging.recent()
  check(text:find(marker, 1, true) ~= nil, "the line printed is there")
  check(#text <= 16384, "at most 16 KB")
  check(logging.save("SD:/logread-test.log") == true, "saved")
  local f = io.open("SD:/logread-test.log", "rb")
  local saved = f and f:read("*a") or ""
  if f then f:close() end
  check(saved:find(marker, 1, true) ~= nil, "the file has it")
  N.md_fs_unlink("SD:/logread-test.log")
  local ok, err = logging.save("SD:/no/such/dir/x.log")
  check(ok == nil and err ~= nil, "a path that cannot be written")

  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
