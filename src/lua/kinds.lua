-- kinds.lua: the kinds of value the settings (configschema.lua) and the
-- performance files (perffile.lua) share, checked the same way. A row is
-- { path, kind, default, min = , max = , choices = , channels = ,
-- max_length = , off_below = } (a string's longest: a longer one is cut to it;
-- off_below: 0, which is off, or at least that).
--
--   kinds.check[kind](v, row)  the value (a number kept to min..max; a
--                              choice in lower case), and true if it was
--                              kept to the range (and what it is not, where
--                              expect does not say it); nil if v is not one
--   kinds.expect(row)          what the values may be, for a warning
--                              (nil for a kind not here)
--
-- config.lua and perffile.lua add their own kinds to these.

local M = {}

-- A whole number, of any size (one out of range is kept to it); not NaN,
-- not infinite
function M.whole(v)
  return type(v) == "number" and v == math.floor(v) and v ~= math.huge and v ~= -math.huge
end
local whole = M.whole

local function in_range(v, s)
  if s.min and v < s.min then return s.min, true end
  if s.max and v > s.max then return s.max, true end
  return v
end

M.check = {
  number = function(v, s)
    if not whole(v) then return nil end
    if s.values then            -- only these (the nearest kept)
      local best
      for _, c in ipairs(s.values) do
        if v == c then return v end
        if not best or math.abs(c - v) < math.abs(best - v) then best = c end
      end
      return best, true
    end
    if s.off_below and v > 0 and v < s.off_below then
      return s.off_below, true, ("0 (off), or %d or more: %d is used"):format(s.off_below, s.off_below)
    end
    return in_range(v, s)
  end,
  real = function(v, s)
    if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
      return in_range(v, s)
    end
  end,
  bool = function(v) if type(v) == "boolean" then return v end end,
  string = function(v, s)
    if type(v) ~= "string" then return nil end
    if s.max_length and #v > s.max_length then return v:sub(1, s.max_length), true end
    return v
  end,
  choice = function(v, s)
    if type(v) == "string" then v = v:lower() end
    for _, c in ipairs(s.choices) do
      if v == c then return v end
      -- (a number's choice given as text, "90": D-O9)
      if type(c) == "number" and type(v) == "string" and tonumber(v) == c then return c end
    end
  end,
  channel = function(v, s)      -- 1-16, or one of s.channels ("omni", "off"), any case
    if whole(v) and v >= 1 and v <= 16 then return v end
    if type(v) == "string" then v = v:lower() end
    for _, c in ipairs(s.channels or { "omni", "off" }) do if v == c then return v end end
  end,
}

function M.expect(s)
  local kind = s[2]
  if s.values then
    local names = {}
    for i, c in ipairs(s.values) do names[i] = tostring(c) end
    return "one of " .. table.concat(names, ", ")
  elseif kind == "number" or kind == "real" then
    return ("a %s from %s%s"):format(kind == "number" and "whole number" or "number",
      tostring(s.min), s.max and " to " .. tostring(s.max) or "")
  elseif kind == "choice" then
    local names = {}
    for i, c in ipairs(s.choices) do names[i] = tostring(c) end
    return "one of " .. table.concat(names, ", ")
  elseif kind == "channel" then
    return "1-16, " .. table.concat(s.channels or { "\"omni\"", "\"off\"" }, " or ")
  elseif kind == "bool" then
    return "true or false"
  elseif kind == "string" then
    return s.max_length and ("a string of %d characters at most"):format(s.max_length) or "a string"
  end
end

return M
