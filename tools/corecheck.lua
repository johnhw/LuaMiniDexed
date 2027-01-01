-- corecheck.lua: a synth core's description (src/cores/NAME/lua/NAME.lua), checked as
-- the kernel would (src/lua/corespec.lua). The build runs it: exit status 1, and what
-- is wrong, stop it.
--
-- Usage: luajit tools/corecheck.lua SRC NAME [PARAMETER...]   (SRC: the src folder)
--   PARAMETER...   the names the core's C++ has, in its order: one that only one side has is a mistake (but
--                  those that it says are only made of: made), and so is another order: the C++ may
--                  go by one list as it numbers them and by another as it names them
local src, name = arg[1], arg[2]
package.path = src .. "/cores/" .. name .. "/lua/?.lua;" .. src .. "/lua/?.lua"
local ok, spec = pcall(require, name)
if not ok then io.stderr:write(tostring(spec), "\n") os.exit(1) end

local corespec = require "corespec"
local named, order = pcall(corespec.names, spec)        -- (before the check, which puts the host's own after the voice's;
local mistakes = corespec.check(spec)
if #mistakes == 0 then
  if spec.name ~= name then mistakes[1] = "name: its folder is " .. name end
  -- (its table in a TG would take the place of a setting of that name)
  package.preload.lfs = function() return {} end
  package.preload.cores = function() return { list = {} } end
  local taken = { bank = true, voice = true, voice_data = true, core = true, synth = true, kept = true, voice_kept = true }
  for _, row in ipairs(require("perffile").HostRows) do taken[row[1]:match("^[^.]+")] = true end
  if taken[name] then mistakes[#mistakes + 1] = "name: " .. name .. " is a TG's setting: another name" end
  local by = {}
  -- (such parameters are among the host's TG settings, which only lua-1.6's core has: tg)
  local own = not spec.bare and io.open(src .. "/cores/" .. name .. "/coreparams.h")
  if own then own:close() mistakes[#mistakes + 1] = "coreparams.h: not a core's to have now: its TG's settings are its tg" end
  for _, path in ipairs(corespec.names(spec)) do by[path] = true end
  local has = {}
  for i = 3, #arg do
    has[arg[i]] = true
    if not by[arg[i]] then mistakes[#mistakes + 1] = arg[i] .. ": the C++ has it, the description has not" end
  end
  for path in pairs(#arg >= 3 and by or {}) do
    if not has[path] then mistakes[#mistakes + 1] = path .. ": the description has it, the C++ has not" end
  end
  for i, path in ipairs(#mistakes == 0 and #arg >= 3 and named and order or {}) do     -- ... the C++ has them last of all)
    if arg[i + 2] ~= path then
      mistakes[#mistakes + 1] = ("%s: the C++ has %s in its place (number %d): one order in both"):format(path, arg[i + 2], i - 1)
      break
    end
  end
end
for _, m in ipairs(mistakes) do
  io.stderr:write(("src/cores/%s/lua/%s.lua:1: error: %s\n"):format(name, name, m))
end
os.exit(#mistakes == 0 and 0 or 1)
