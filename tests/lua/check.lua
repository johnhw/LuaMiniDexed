-- check.lua: what an in-kernel test says of itself (not a test).
--
--   local check = require("tests.check").new(log)
--   check("the level", got, want)     equal, or a line that says what was got
--   check.ok(value, "what", more)     true (not nil, not false)
--   return check.done()               "N checks, M failed"; true if none did
--
-- A test with data to freeze logs it as lines "= ...", or a hash (tests.hash): tests/lib.sh.

local M = {}

function M.new(log)
  local count, failed = 0, 0
  local function ok(right, name, more)
    count = count + 1
    if not right then
      failed = failed + 1
      log(("FAILED %s%s"):format(name, more ~= nil and ": " .. tostring(more) or ""))
    end
    return right
  end
  local C = {
    ok = ok,
    failed = function() return failed end,
    done = function()
      log(("%d checks, %d failed"):format(count, failed))
      if count == 0 then log "FAILED: nothing was checked" end
      return failed == 0 and count > 0
    end,
  }
  return setmetatable(C, { __call = function(_, name, got, want)
    return ok(got == want, name, ("got %s, want %s"):format(tostring(got), tostring(want)))
  end })
end

return M
