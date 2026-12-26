-- That tools/released.lua finds what would lose or change a saved performance, and
-- lets the rest by: changes made to the record's own rows. luajit released-test.lua REPO
arg[1] = arg[1] or "."
package.path = arg[1] .. "/tools/?.lua;" .. arg[1] .. "/src/lua/?.lua;" .. arg[1] .. "/src/cores/dexed/lua/?.lua;" .. package.path
local released = require "released"
local util = require "util"
local record = released.read()
-- (the SID is put in below, as if it were new)
for section in pairs(record) do if section:match("^sid ") then record[section] = nil end end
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
  if not ok then failed = failed + 1 what = ("%s: %d refused, %d said, not %d and %d"):format(what, #refused, #said, want_refused, want_said) end
  print(("%s %s%s"):format(ok and "ok:" or "FAILED:", what, (refused[1] or said[1]) and " (" .. (refused[1] or said[1]) .. ")" or ""))
end

try("nothing changed", function() end, 0, 0)
try("a new setting", function(c) c.tg.sparkle = { "number", 0, min = 0, max = 9 } end, 0, 1)
try("a wider range", function(c) c.effects["reverb.level"].max = 8 end, 0, 1)
try("a new choice, last in the list", function(c) table.insert(c.tg["filter.mode"].choices, "comb") end, 0, 1)
try("  first in it: the others move", function(c) table.insert(c.tg["filter.mode"].choices, 1, "comb") end, 0, 2)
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
try("another default CC", function(c) c.cc["74"][2] = "resonance" end, 0, 1)
try("one gone", function(c) c.cc["74"] = nil end, 0, 1)

-- A core as released, and then changed: the SID
local function sid() return dofile(arg[1] .. "/src/cores/sid/lua/sid.lua") end
local function try_sid(what, change, want_refused, want_said)
  try(what, function(c)
    local spec = sid()
    change(spec)
    released.add_core(c, spec)
  end, want_refused, want_said, function(r) released.add_core(r, sid()) end)
end
try_sid("a core as it was", function() end, 0, 0)
try_sid("a new voice's value, a label", function(s) s.voice[2][1].init, s.voice[2][1].label = 500, "Brightness" end, 0, 0)
try_sid("its default", function(s) s.voice[2][1][3] = 500 end, 1, 0)
try_sid("a parameter renamed", function(s) s.voice[2][1][1] = "freq" end, 1 + 8, 1 + 8)        -- (each route's target too)
try_sid("a wave taken out", function(s) s.voice[1][1].choices = { "off", "triangle", "saw" } end, 3 * 6, 0)
try_sid("two waves changed about", function(s) s.voice[1][1].choices[2], s.voice[1][1].choices[3] = "saw", "triangle" end, 0, 3)
try_sid("a TG's choice taken out", function(s) table.remove(s.tg[1].choices) end, 1, 0)
try_sid("two factory voices changed about", function(s) local v = s.banks[1].voices v[1], v[2] = v[2], v[1] end, 0, 2)
try("a core gone", function() end, 42 + 50, 18, function(r) released.add_core(r, sid()) end)
os.exit(failed == 0 and 0 or 1)
