-- alone.lua REPO OUT CORE: a kernel with one synth core alone starts, and each of a TG's settings that the engine has
-- is there as it is set.

local repo, out, core = arg[1], arg[2], arg[3]
local here = arg[0]:match("^(.*)/[^/]*$")
local world = dofile(here .. "/world.lua")(repo, out, out .. "/alone-" .. core, { cores = { core }, tgs = 2 })
world.start()

local curves, perffile, synth = require "curves", require "perffile", require "synth"
local failed = false
for _, row in ipairs(perffile.tg_schema) do
  local p = synth.params[row[1]]
  if p then
    local want, got = perffile.to_number(row, synth.get(1, row[1])), curves.value(curves.TargetTGParam, 1, p.id, 1)
    if want ~= got or synth.get(1, row[1]) ~= row[3] then
      failed = true
      print(("FAILED: %s alone: %s is %s, and the engine has %s"):format(core, row[1], tostring(want), tostring(got)))
    end
  end
end
-- (each of the engine's is set as MIDI does, whether this synth has it or not)
for name, p in pairs(synth.params) do synth.param(1, name, p.default) end
if synth.synth(1) ~= core then failed = true print("FAILED: it plays " .. synth.synth(1)) end
os.exit(failed and 1 or 0)
