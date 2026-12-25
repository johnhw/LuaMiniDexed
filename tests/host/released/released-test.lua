-- That tools/released.lua finds what would lose or change a saved performance, and
-- lets the rest by: changes made to the record's own rows. luajit released-test.lua REPO
arg[1] = arg[1] or "."
package.path = arg[1] .. "/tools/?.lua;" .. arg[1] .. "/src/lua/?.lua;" .. arg[1] .. "/src/cores/dexed/lua/?.lua;" .. package.path
local released = require "released"
local util = require "util"
local record = released.read()
local failed = 0

local function try(what, change, want_refused, want_said, change_record)
  local rec, code = util.copy(record), util.copy(record)
  for _, section in pairs(code) do
    if type(section) == "table" then for path, r in pairs(section) do if r.gone then section[path] = nil end end end
  end
  if change_record then change_record(rec) end
  change(code)
  local refused, said = released.compare(rec, code)
  local ok = #refused == want_refused and #said == want_said
  if not ok then failed = failed + 1 end
  print(("%s %s%s"):format(ok and "ok:" or "FAILED:", what, (refused[1] or said[1]) and " (" .. (refused[1] or said[1]) .. ")" or ""))
end

try("nothing changed", function() end, 0, 0)
try("a new setting", function(c) c.tg.sparkle = { "number", 0, min = 0, max = 9 } end, 0, 1)
try("a wider range", function(c) c.effects["reverb.level"].max = 8 end, 0, 1)
try("a new choice, first in the list", function(c) table.insert(c.tg["filter.mode"].choices, 1, "comb") end, 0, 1)
try("a setting taken out", function(c) c.tg.cutoff = nil end, 1, 0)
try("  with its line in the record changed", function(c) c.tg.cutoff = nil end, 0, 0, function(r) r.tg.cutoff.gone = true end)
try("  and its name used again", function() end, 1, 0, function(r) r.tg.cutoff.gone = true end)
try("another default", function(c) c.tg.volume[2] = 90 end, 1, 0)
try("another default of an effect", function(c) c.effects["reverb.size"][2] = 0.6 end, 1, 0)
try("a narrower range", function(c) c.tg.volume.max = 100 end, 1, 0)
try("another kind", function(c) c.tg.mono = { "choice", "poly", choices = { "poly", "mono" } } end, 2, 2)
try("a choice taken out", function(c) table.remove(c.tg["filter.mode"].choices) end, 1, 0)
try("a voice's field taken out", function(c) c.op.wave = nil end, 1, 0)
try("a wave taken out", function(c) c.waves.W5 = nil end, 1, 0)
os.exit(failed == 0 and 0 or 1)
