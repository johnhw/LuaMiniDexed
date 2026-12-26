-- Mistakes for lualint.lua to find (lualint-test.sh): each line that has one says which, after "--!"
local native = require "native"
local util = require "util"
local hash = require "tests.hash"   -- (a local of its name elsewhere: not looked at)
local log = util.logger("mistakes")

local M = {}

function M.global() counter = 1 end                             --! global set: counter
function M.misspelt(x) return tostrin(x) end                    --! global: tostrin
function M.later() return helper() end                          --! global: helper
local function helper() return 1 end
function M.native() return native.md_no_such_thing() end        --! native: md_no_such_thing
function M.member() return util.clmap(1, 0, 2) end              --! member: util.clmap
function M.few(a) return ("%d of %d"):format(a) end             --! format: 2 values wanted, 1 given
function M.many(a, b) log("only %s", a, b) end                  --! format: 1 values wanted, 2 given
function M.warned(a) log.warn("%s: %5.1f%% %s", a, 1) end       --! format: 3 values wanted, 2 given
function M.joined(a) return ("%d and "                          --! format: 2 values wanted, 1 given
                             .. "%d"):format(a) end

-- And what is right
function M.right(a, ...)
  log("%d%% of %s", 1, a)
  log("%s %s", a, helper())
  log("%s %s", ...)
  log(a, 1, 2, 3)
  local hash = { clmap = helper }
  return ("%-20s|%03d"):format(a, (a == 1 and 2 or 3)), hash.clmap(), ("%s"):rep(3)
end

return M
