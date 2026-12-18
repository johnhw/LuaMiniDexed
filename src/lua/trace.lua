-- trace.lua: trace lines for equivalence tests.
--
-- A trace line is "trace: <category> <text>" in the log. The C++ code writes
-- them too (src/support/trace.h), so the same events traced from C++ and from Lua
-- produce the same lines, and two runs can be compared with diff.
--
--   trace.enable("synth", true)
--   trace.write("menu", "select %s", name)    -- only if "menu" is enabled

local bit = require "bit"
local native = require "native"

local M = {}

-- The categories, from C++ (TTraceCategory in src/support/trace.h:
-- TraceSynth is "synth"): [name] = bit
M.categories = {}
for name, bit in pairs(native.constants) do
  local category = name:match("^Trace(%u%w*)$")
  if category then M.categories[category:lower()] = bit end
end

function M.enable(name, on)
  local mask = native.md_trace_get_mask()
  local bits
  if name == "all" then
    bits = 0
    for _, b in pairs(M.categories) do bits = bit.bor(bits, b) end
  else
    bits = M.categories[name]
    if not bits then
      return nil, "unknown trace category '" .. tostring(name) .. "'"
    end
  end
  if on then
    mask = bit.bor(mask, bits)
  else
    mask = bit.band(mask, bit.bnot(bits))
  end
  native.md_trace_set_mask(mask)
  return true
end

function M.enabled(name)
  return bit.band(native.md_trace_get_mask(), M.categories[name] or 0) ~= 0
end

-- The names of the enabled categories, sorted
function M.list()
  local names = {}
  for name in pairs(M.categories) do
    if M.enabled(name) then names[#names + 1] = name end
  end
  table.sort(names)
  return names
end

function M.write(name, fmt, ...)
  if M.enabled(name) then
    native.md_trace_write(name .. " " .. fmt:format(...))
  end
end

return M
