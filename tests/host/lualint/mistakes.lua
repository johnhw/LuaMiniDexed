-- Mistakes for lualint.lua to find (lualint-test.sh): each line that has one says which, after "--!"
local native = require "native"
local util = require "util"
local ffi = require "ffi"
local lfs = require "lfs"
local display = require "display"
local hash = require "tests.hash"   -- (a local of its name elsewhere is another)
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
local function two(a) return a, helper() and 1 end
local function done(a) M.done = a end
function M.lost(a) return done(a, 1) end                        --! arguments: the function has 1, 2 given
function M.short() return native.md_ev_dropped(1) end           --! arguments: md_ev_dropped has 0, 1 given
function M.one(a) local x, y = a and two(a) return x, y end     --! results: 2 wanted, 1 comes through
function M.third(a) local x, y, z = two(a) return x, y, z end   --! results: 3 wanted, the function gives 2
function M.switch(on) M.state = on and false or true end        --! always: x and false or y is y
function M.never()
  if native.md_ev_dropped() then return 1 end                   --! always: md_ev_dropped gives a number or a pointer, and 0 and NULL are true
end
function M.unread()
  local a, b = two(1)                                           --! unused: b
  return a
end
local info = ffi.new("md_fileinfo[1]")
function M.no_field() return info[0].sise end                   --! field: sise
function M.unlooked(fn) lfs.each("SD:/", fn) end                --! unlooked: lfs.each's nil and why
function M.told(ok) display.message("SD Card", ok and "Written" or "Not written", "", 1) end --! message: cut on 16 columns (7 and 11, 0)

-- And what is right
function M.nothing() end
function M.right(a, ...)
  log("%d%% of %s", 1, a)
  log("%s %s", a, helper())
  log("%s %s", ...)
  log(a, 1, 2, 3)
  local hash = { clmap = helper }
  local _, second = two(a)
  local ok, why = lfs.each("SD:/", helper)
  if native.md_ev_dropped() ~= 0 and info[0].size == 0 then return ok, why end
  local most = a and native.md_ev_dropped() or 0
  M.nothing(1, most)                     -- (there to be replaced)
  return ("%-20s|%03d"):format(a, (a == 1 and 2 or 3)), hash.clmap(), ("%s"):rep(3), second
end

M.hash = hash.new

return M
