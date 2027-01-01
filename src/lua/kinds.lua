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
-- And the one place where a value becomes a number and back. An effect's parameters (fx.lua) and a
-- voice's (synthcore.lua) are rows too; log = true: its steps are ratios; a string that is a
-- name of a list has names() (the list), place(v) (its number) and named(n).
--
--   kinds.to_number(row, v)    a value, as a file has it, as the number that the menus, the engine and
--                              a route have: a switch 0 or 1, a choice or a name its place from
--                              0, a channel its place in channels.All (1-18); any other as it is
--   kinds.from_number(row, n)  the other way; the nearest, if it goes in whole steps. What is
--                              no number is given back: it is a value already
--   kinds.taken(row, v)        a value given in either form, checked and held to the row's range,
--                              as a file has it; nil: it is none
--   kinds.from_unit(row, x [, of])   the value a part x of the row's range is, x from 0 to 1. With
--                              of, x is one of the steps 0 to of: a CC's, with 127. Each choice has as much
--                              of it as any other. nil: it has no range (M.ranged(row) says so)
--   kinds.to_unit(row, v [, of])     the other way: of a choice the middle of its part
--   kinds.label(name)          a row's or a choice's name as a menu shows it ("high_damp": "High damp"; kinds.Labels)
--   kinds.title(name)          the same for an item of a menu ("High Damp")
--
-- config.lua and perffile.lua add their own kinds to these.

local channels = require "channels"
local util = require "util"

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
    if s.names then             -- only these
      for _, name in ipairs(s.names()) do if name == v then return v end end
      return nil
    end
    if s.max_length and #v > s.max_length then return v:sub(1, s.max_length), true end
    return v
  end,
  choice = function(v, s)
    for _, c in ipairs(s.choices) do    -- (a name in any case: the choice as the row has it)
      if v == c or type(v) == "string" and type(c) == "string" and v:lower() == c:lower() then return c end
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

---------------------------------------------------------------------------
-- A value and its number

local channel_number = {}
for i, ch in ipairs(channels.All) do channel_number[ch] = i end

function M.to_number(s, v)
  local kind = s[2]
  if kind == "bool" then return v and 1 or 0 end
  if kind == "channel" then return channel_number[v] or #channels.All end
  if s.place then return s.place(v) end
  if kind ~= "choice" then return v end
  for i, c in ipairs(s.choices) do if c == v then return i - 1 end end
  return 0
end

function M.from_number(s, n)
  if type(n) ~= "number" then return n end
  local kind = s[2]
  if kind == "bool" then return n >= 0.5 end
  if kind == "real" then return n end
  n = math.floor(n + 0.5)
  if kind == "choice" then return s.choices[n + 1] end
  if kind == "channel" then return channels.All[n] or channels.Disabled end
  if s.named then return s.named(n) end
  return n
end

function M.taken(s, v)
  return (M.check[s[2]](M.from_number(s, v), s))
end

-- What a row's value is one of; nil: a number
local function list_of(s)
  if s[2] == "channel" then return channels.All end
  return s.choices or s.names and s.names()
end

function M.ranged(s) return s[2] == "bool" or list_of(s) ~= nil or s.min ~= nil and s.max ~= nil end

function M.from_unit(s, x, of)
  local kind = s[2]
  if kind == "bool" then return x >= (of and of + 1 or 1) / 2 end
  local list = list_of(s)
  if list then return list[math.min(math.floor(x * #list / (of and of + 1 or 1)), #list - 1) + 1] end
  local min, max = s.min, s.max
  if not min or not max then return nil end
  of = of or 1
  local v = s.log and min > 0 and min * (max / min) ^ (x / of) or min + x * (max - min) / of
  return kind ~= "real" and math.floor(v + 0.5) or v
end

function M.to_unit(s, v, of)
  if s[2] == "bool" then return v and of or v and 1 or 0 end
  local list = list_of(s)
  if list then
    local place = M.to_number(s, v) - (s[2] == "channel" and 1 or 0)
    return (place + 0.5) * (of and of + 1 or 1) / #list
  end
  local min, max = s.min, s.max
  if type(v) ~= "number" or not min or not max or max <= min then return nil end
  if s.log and min > 0 then return math.log(v / min) / math.log(max / min) * (of or 1) end
  return (v - min) * (of or 1) / (max - min)
end

-- Labels that would not fit a menu line (14 characters on a 16-column
-- display): [name] = label; others are the name in words
M.Labels = {
  input_diffusion_1 = "In diffusion 1", input_diffusion_2 = "In diffusion 2",
  modulation_rate = "Mod rate", modulation = "Mod depth",
  tank_modulation = "Tank mod", sample_hold = "Sample/Hold",
}
for _, n in ipairs { "1/16", "1/8", "1/4", "1/2" } do   -- (the notes that a delay or an LFO keeps to)
  M.Labels[n .. "t"], M.Labels[n .. "d"] = n .. " triplet", n .. " dotted"
end

-- A number's text with its unit, as every menu writes it: "12 ms", "50%", "1 cent", "-3 semitones" (a row's unit is
-- short: "ct", "st", "deg")
local Units = { ct = { "cent", "cents" }, st = { "semitone", "semitones" }, bar = { "bar", "bars" } }
function M.time_text(v)         -- (a description's scale = "time": 0 to 99 is 1 ms to 10 s)
  local ms = 10 ^ (v * 4 / 99)
  if ms < 9.95 then return ("%.1f ms"):format(ms) end
  return ms < 999.5 and ("%.0f ms"):format(ms) or ("%.1f s"):format(ms / 1000)
end
-- "147 Hz", "2.6 kHz": of a key's number (scale = "pitch"; 60 is 262 Hz)
function M.pitch_text(v)
  local hz = 440 * 2 ^ ((v - 69) / 12)
  if hz < 99.5 then return ("%.1f Hz"):format(hz) end
  return hz < 999.5 and ("%.0f Hz"):format(hz) or ("%.1f kHz"):format(hz / 1000)
end
-- a key's number as a note, and what is over in cents: "C3", "C3 +50"
function M.note_text(v)
  local key = math.floor(v + 0.5)
  local cents = math.floor((v - key) * 100 + 0.5)
  return util.note_name(key) .. (cents ~= 0 and (" %+d"):format(cents) or "")
end
function M.pan_text(v) return v == 0 and "C" or ("%s%d"):format(v < 0 and "L" or "R", math.abs(v)) end
local Scales = { time = M.time_text, pan = M.pan_text, pitch = M.pitch_text, note = M.note_text,
                 breakpoint = function(v) return M.note_text(v + 21) end }      -- (the DX7's: 0 is A-1)
M.Scales = Scales
local Signed = { st = true, ct = true, dB = true }
-- A row's number as every menu writes it: by its scale; the word that it has for its least or its most; a distance (of
-- semitones, cents or dB, to both sides of none) with its sign
function M.number_text(row, v)
  if row.least and v <= row.min then return row.least end
  if row.most and v >= row.max then return row.most end
  if row.scale then return Scales[row.scale](v) end
  local text = util.number_text(math.floor(v * 1000 + 0.5) / 1000)
  if v > 0 and Signed[row.unit] and (row.signed or row.min and row.min < 0 and row.max > 0) then text = "+" .. text end
  return M.with_unit(text, row.unit)
end
-- Any row's value as the menus write it: as the row's own format has it, else by its kind
function M.row_text(row, v)
  if row.format then return row.format(v) end
  if row[2] == "bool" then return v and "On" or "Off" end
  if type(v) == "number" and (row[2] == "number" or row[2] == "real") then return M.number_text(row, v) end
  return tostring(v)
end
-- What a distance in a row's values counts in: of a pitch semitones, however that is shown
function M.distance(row)
  return row.unit or (row.scale == "pitch" or row.scale == "note") and "st" or nil
end
function M.with_unit(text, unit)
  if not unit or unit == "" then return text end
  if unit == "%" then return text .. "%" end
  local names = Units[unit]
  return text .. " " .. (names and names[(text == "1" or text == "-1" or text == "+1") and 1 or 2] or unit)
end

-- ... and as an item of a menu: each word with a capital ("High Damp")
function M.title(name) return (M.label(name):gsub("%f[%w]%l", string.upper)) end

-- "eq" and "q" in capitals
function M.label(name)
  if M.Labels[name] then return M.Labels[name] end
  name = name:gsub("_", " "):gsub("^eq$", "EQ"):gsub(" q$", " Q")
  return (name:gsub("%a", string.upper, 1))
end

return M
