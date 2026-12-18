-- FNV-1a hashes for the in-kernel tests (not a test itself). A test hashes
-- what the code under test returns and logs "hash XXXXXXXX"; tests/run-all.sh
-- compares that line with tests/expected/test-NAME.gz (see tests/expected.sh).

local bit = require "bit"

local M = {}

local function step(h, b)
  h = bit.bxor(h, b)
  -- 32-bit multiply without losing precision: 16777619 = 2^24 + 403
  return bit.tobit(bit.tobit(h * 403) + bit.lshift(h, 24))
end

-- A running hash: h:add(string or number), h:hex()
local Hash = {}
Hash.__index = Hash

function Hash:add(v)
  local h = self.h
  if type(v) == "number" then
    v = tostring(v)
  end
  for i = 1, #v do h = step(h, v:byte(i)) end
  self.h = step(h, 10)          -- a separator
  return self
end

function Hash:hex()
  return bit.tohex(self.h):upper()
end

function M.new()
  return setmetatable({ h = bit.tobit(2166136261) }, Hash)
end

-- FNV-1a of n bytes at a uint8_t pointer (as voices hashed them before)
function M.bytes(p, n)
  local h = bit.tobit(2166136261)
  for i = 0, n - 1 do h = step(h, p[i]) end
  return bit.tohex(h):upper()
end

return M
