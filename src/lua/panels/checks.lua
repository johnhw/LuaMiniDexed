-- panels/checks.lua: the options of the HDMI screen's panels, widgets and themes, checked (panels.lua, panels/widgets.lua).
--
--   checks.fail(fmt, ...)            raises "panels: ..."
--   checks.options(spec, o, what)    o against spec: a table of the values, with the defaults
--   the rest: the checks that a spec is made of (below)

local screen = require "screen"
local util = require "util"

local floor = math.floor
local Borders = { single = true, double = true }
local Aligns = screen.Aligns

-- The colours that a panel has
local PanelColours = { "fg", "bg", "label", "on", "off", "active", "error", "border_fg", "border_bg",
                       "title_fg" }

local function fail(fmt, ...)
  error("panels: " .. fmt:format(...), 0)
end

---------------------------------------------------------------------------
-- Options. Each check takes a value given (what and key name it in an
-- error) and returns it as it is kept: a number clamped, a colour as its
-- palette place; it raises for a value of the wrong kind.

local function bad(what, key, v, kind)
  fail("%s: %s %s is not %s", what, key, tostring(v), kind)
end

local function number(lo, hi, whole)
  hi = hi or math.huge
  return function(v, what, key)
    if type(v) ~= "number" or v ~= v then bad(what, key, v, "a number") end
    return util.clamp(whole and floor(v) or v, lo, hi)
  end
end
local function whole(lo, hi) return number(lo, hi, true) end
local Ms = number(0)

-- A colour the theme names (panels.named): kept as it is, its place looked
-- up at each layout (resolve)
local Named = {}

local function Colour(v, what, key)
  if v == nil or getmetatable(v) == Named then return v end
  local ok, n = pcall(screen.colour, v)
  if not ok then bad(what, key, v, "a colour") end
  return n
end

local function kind_of(t, name)
  return function(v, what, key)
    if type(v) ~= t then bad(what, key, v, name) end
    return v
  end
end
local Text, Fn, Bool = kind_of("string", "text"), kind_of("function", "a function"),
                       kind_of("boolean", "true or false")
local function Any(v) return v end         -- (the screen checks it, as the layout is made)

local function Align(v, what, key)
  if not Aligns[v] then bad(what, key, v, "left, centre or right") end
  return v
end

local function Border(v, what, key)
  if not Borders[v] then bad(what, key, v, "single or double") end
  return v
end

local function Lines(v, what, key)            -- text, or a list of lines
  if type(v) == "table" then
    for i, l in ipairs(v) do Text(l, what, key .. " " .. i) end
    return v
  end
  return Text(v, what, key)
end

local function Char(v, what, key)             -- one character, as its cell
  local c = screen.cells(Text(v, what, key))
  if #c ~= 1 then bad(what, key, v, "one character") end
  return screen.raw(c)
end

local function Loop(v, what, key)
  if type(v) ~= "boolean" and v ~= "bounce" then bad(what, key, v, "true, false or bounce") end
  return v
end

local function Tgs(v, what, key)              -- a list of TGs, or a function giving it
  if type(v) ~= "table" and type(v) ~= "function" then bad(what, key, v, "a list of TGs") end
  return v
end

local function ColourList(v, what, key)
  if type(v) ~= "table" then bad(what, key, v, "a list of colours") end
  local out = {}
  for i, c in ipairs(v) do out[i] = Colour(c, what, key .. " " .. i) end
  return out
end

local function Levels(v, what, key)           -- { { up to, colour }, ... }
  if type(v) ~= "table" or #v == 0 then bad(what, key, v, "a list of { up to, colour }") end
  local out = {}
  for i, c in ipairs(v) do
    if type(c) ~= "table" or type(c[1]) ~= "number" then
      bad(what, key .. " " .. i, c, "{ up to, colour }")
    end
    out[i] = { c[1], Colour(c[2], what, key .. " " .. i) }
  end
  return out
end

local function Recolour(v, what, key)        -- { [place] = colour }
  if type(v) ~= "table" then bad(what, key, v, "a table of palette places") end
  local out = {}
  for k, c in pairs(v) do
    if type(k) ~= "number" or k % 1 ~= 0 or k < 0 or k >= screen.PaletteSize then
      bad(what, key, k, "a palette place")
    end
    out[k] = Colour(c, what, key)
  end
  return out
end

-- o checked against spec (name -> check, or { check, default }): a table
-- of the values, the defaults filled in
local function options(spec, o, what)
  if o ~= nil and type(o) ~= "table" then bad(what, "options", o, "a table") end
  local out = {}
  for k, v in pairs(o or {}) do
    local check = spec[k]
    if not check then fail("%s: no option %s", what, tostring(k)) end
    out[k] = (type(check) == "table" and check[1] or check)(v, what, tostring(k))
  end
  for k, check in pairs(spec) do
    if out[k] == nil and type(check) == "table" then out[k] = check[2] end
  end
  return out
end

return {
  fail = fail, bad = bad, number = number, whole = whole, Colour = Colour, kind_of = kind_of,
  Any = Any, Align = Align, Border = Border, Lines = Lines, Char = Char, Loop = Loop,
  Tgs = Tgs, ColourList = ColourList, Levels = Levels, Recolour = Recolour, options = options, Ms = Ms,
  Named = Named, Text = Text, Fn = Fn, Bool = Bool, PanelColours = PanelColours,
  MenuLeast = 4,                -- (a menu's columns at least: 3 and its scroll marks)
}
