-- left.lua: what a test left as it did not find it (not a test). The console's "test NAME" asks before and after each: what is
-- another then is a failure, as the next test of the same boot would have it, and fail for it.
--
--   left.state()          how things are, for
--   left.since(state)     what is another now, a list of text
--
-- A test that is to leave something says so: M.leaves = "why".

local M = {}

-- What another test would meet: { [what] = its state, as text }
function M.state()
  local native = require "native"
  local t = {}
  local function put(what, fn)
    local ok, x = pcall(fn)
    t[what] = ok and tostring(x) or "not to be read: " .. tostring(x)
  end
  local function text(x) return require("datafile").serialize(x) end
  put("settings", function() return text(require("config").changes()) end)
  put("macros and routes", function() return text(require("modmatrix").get() or {}) .. #require("modmatrix").routes() end)
  put("the performance's scripts", function() return require("performance").load_scripts end)
  put("scripts", function() return table.concat(require("scripts").list(), " ") end)
  put("curves", function()
    local slots = {}
    for i = 1, native.constants.CurveSlots do if native.md_curve_state(i, nil, nil) ~= 0 then slots[#slots + 1] = i end end
    return table.concat(slots, " ")
  end)
  return t
end

-- What of it is another now: "curves (was "", is "1 2")", ...
function M.since(before)
  local out, now = {}, M.state()
  for what, was in pairs(before) do
    if now[what] ~= was then out[#out + 1] = ("%s (was %s, is %s)"):format(what, was:sub(1, 150), tostring(now[what]):sub(1, 150)) end
  end
  table.sort(out)
  return out
end

return M
