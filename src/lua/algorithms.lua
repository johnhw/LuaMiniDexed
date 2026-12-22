-- algorithms.lua: FM algorithms of a script's own, 33 to 64, beside the
-- DX7's 32. A voice whose algorithm byte is 32-63 plays one (the menus,
-- voice tables and single voice dumps count them 33-64).
--
--   algorithms.define(n, def)   algorithm n (33-64) as def says; true, or
--                               nil and why (nothing changed then)
--   algorithms.clear(n)         n plays as algorithm 1 again
--   algorithms.name(n)          its name, or nil (not defined)
--   algorithms.fallback(n)      the DX7 algorithm (1-32) a packed bank
--                               keeps for n (def.dx7; 1 if none)
--   algorithms.compile(def)     the engine's six flag bytes (OP6 first),
--                               or nil and why
--   algorithms.decompile(flags) a definition from six flag bytes (the
--                               DX7's 32: FmCore's table, OP6 first)
--
-- A definition:
--
--   { name = "3 pairs",
--     mod = { [1] = { 4 }, [2] = { 5 }, [3] = { 6 } },  -- [op] = the operators
--                                       -- modulating it (their outputs summed)
--     out = { 1, 2, 3 },                -- the operators heard
--     feedback = 6,                     -- one operator onto itself (the
--                                       -- voice's feedback level); nil: none
--     dx7 = 5 }                         -- the nearest DX7 algorithm, for a
--                                       -- packed bank (which holds 1-32)
--
-- The engine plays the operators OP6 first, OP1 last, with two signals
-- held between them (as the DX7's 32 need), so a definition must fit:
--   - a modulator has a higher number than what it modulates;
--   - an operator is heard or modulates, not both, and is one or the other;
--   - the operators a modulator modulates all have the same modulators
--     (the engine keeps one sum for them);
--   - at most two such sums are held at once;
--   - feedback is on an operator nothing modulates (a loop through several
--     operators, as the DX7's 4 and 6, is not available).
-- Every DX7 algorithm fits (tests/lua/algorithms.lua compiles them back
-- to their own bytes), 4 and 6 as the msfa and opl engines play them: OP6
-- feeding back alone (the mki engine's loop through OP4-OP6, OP5-OP6 is
-- for 4 and 6 only).
--
-- The definitions are not saved: a script defines them (SD:/lua/scripts,
-- run at boot). Lua's start makes 33-64 algorithm 1 again; a voice on an
-- algorithm no script has defined plays as algorithm 1.

local ffi = require "ffi"
local native = require "native"
local bit = require "bit"

local M = {}

M.First, M.Last = 33, 64
M.defined = {}                  -- [n] = { name, dx7, def, flags }

local Flags = ffi.new("uint8_t[6]")

local function op_list(v, what)
  if type(v) == "number" then v = { v } end
  if type(v) ~= "table" then return nil, what .. ": an operator or a list of them" end
  local out, seen = {}, {}
  for _, op in ipairs(v) do
    if type(op) ~= "number" or op ~= math.floor(op) or op < 1 or op > 6 then
      return nil, ("%s: %s is not an operator (1-6)"):format(what, tostring(op))
    end
    if not seen[op] then seen[op] = true; out[#out + 1] = op end
  end
  table.sort(out)
  return out
end

function M.compile(def)
  if type(def) ~= "table" then return nil, "a definition: a table" end
  local mod, heard, modulates = {}, {}, {}
  if def.mod ~= nil and type(def.mod) ~= "table" then return nil, "mod: { [op] = { operators } }" end
  for t, list in pairs(def.mod or {}) do
    if type(t) ~= "number" or t ~= math.floor(t) or t < 1 or t > 6 then
      return nil, ("mod[%s]: not an operator (1-6)"):format(tostring(t))
    end
    local l, err = op_list(list, ("mod[%d]"):format(t))
    if not l then return nil, err end
    for _, m in ipairs(l) do
      if m == t then return nil, ("OP%d modulates itself: that is feedback"):format(t) end
      if m < t then
        return nil, ("OP%d modulates OP%d: a modulator needs the higher number (the engine plays OP6 first)"):format(m, t)
      end
      modulates[m] = true
    end
    if #l > 0 then mod[t] = l end
  end
  local out, err = op_list(def.out, "out")
  if not out then return nil, err end
  if #out == 0 then return nil, "out: no operator is heard" end
  for _, op in ipairs(out) do heard[op] = true end
  for op = 1, 6 do
    if heard[op] and modulates[op] then
      return nil, ("OP%d is heard and modulates: the engine has one output for each"):format(op)
    end
    if not heard[op] and not modulates[op] then
      return nil, ("OP%d is neither heard nor modulates anything"):format(op)
    end
  end
  local fb = def.feedback
  if fb ~= nil then
    if type(fb) ~= "number" or fb ~= math.floor(fb) or fb < 1 or fb > 6 then
      return nil, "feedback: an operator (1-6)"
    end
    if mod[fb] then
      return nil, ("feedback on OP%d, which is modulated: only on an operator nothing modulates"):format(fb)
    end
  end

  -- the sums (signals): one for each set of modulators; r is an operator's
  -- turn (OP6 0 .. OP1 5)
  local function r_of(op) return 6 - op end
  local signals, by_key, member_of = {}, {}, {}
  for t = 1, 6 do
    local l = mod[t]
    if l then
      local key = table.concat(l, ",")
      local s = by_key[key]
      if not s then
        s = { key = key, members = l, start = 6, finish = -1 }
        for _, m in ipairs(l) do s.start = math.min(s.start, r_of(m)) end
        by_key[key] = s
        signals[#signals + 1] = s
      end
      s.finish = math.max(s.finish, r_of(t))
      for _, m in ipairs(l) do
        local other = member_of[m]
        if other and other ~= s then
          return nil, ("OP%d modulates operators with different modulators ({ %s } and { %s }): the engine keeps one sum for each"):format(
            m, other.key, s.key)
        end
        member_of[m] = s
      end
    end
  end
  table.sort(signals, function(a, b) return a.start < b.start or (a.start == b.start and a.key < b.key) end)
  local holding = {}                    -- [bus 1-2] = the signal held
  for _, s in ipairs(signals) do
    for b = 1, 2 do
      if holding[b] and holding[b].finish <= s.start then holding[b] = nil end
    end
    local bus = not holding[1] and 1 or not holding[2] and 2 or nil
    if not bus then return nil, "more than two sums held at once: the engine has two" end
    holding[bus], s.bus = s, bus
  end

  local flags = {}
  for r = 0, 5 do
    local op = 6 - r
    local f = 0
    if mod[op] then f = f + 16 * by_key[table.concat(mod[op], ",")].bus end
    if heard[op] then
      f = f + 4                         -- (the output: always added to)
    else
      local s = member_of[op]
      f = f + s.bus + (r == s.start and 0 or 4)    -- (the first replaces, the rest add)
    end
    if fb == op then f = f + 0xC0 end
    flags[r + 1] = f
  end
  return flags
end

function M.decompile(flags)
  local buses, def = { {}, {} }, { mod = {}, out = {} }
  for r = 0, 5 do
    local op, f = 6 - r, flags[r + 1]
    local inbus, outbus, add = bit.band(bit.rshift(f, 4), 3), bit.band(f, 3), bit.band(f, 4) ~= 0
    if inbus > 0 and #buses[inbus] > 0 then
      local l = {}
      for i, m in ipairs(buses[inbus]) do l[i] = m end
      table.sort(l)
      def.mod[op] = l
    end
    if outbus == 0 then
      def.out[#def.out + 1] = op
    elseif add then
      local l = { op }
      for _, m in ipairs(buses[outbus]) do l[#l + 1] = m end
      buses[outbus] = l
    else
      buses[outbus] = { op }
    end
    if bit.band(f, 0xC0) == 0xC0 then def.feedback = op end
  end
  table.sort(def.out)
  return def
end

local function slot(n)
  if type(n) ~= "number" or n ~= math.floor(n) or n < M.First or n > M.Last then
    return nil, ("algorithm %s: a script's are %d-%d"):format(tostring(n), M.First, M.Last)
  end
  return n
end

function M.define(n, def)
  local ok, err = slot(n)
  if not ok then return nil, err end
  local flags
  flags, err = M.compile(def)
  if not flags then return nil, ("algorithm %d: %s"):format(n, err) end
  if def.name ~= nil and type(def.name) ~= "string" then return nil, "name: text" end
  local dx7 = def.dx7 or 1
  if type(dx7) ~= "number" or dx7 ~= math.floor(dx7) or dx7 < 1 or dx7 > 32 then
    return nil, "dx7: a DX7 algorithm, 1-32"
  end
  for i = 1, 6 do Flags[i - 1] = flags[i] end
  if native.md_algorithm_set(n, Flags) ~= 1 then
    return nil, ("algorithm %d: the engine refused it"):format(n)
  end
  M.defined[n] = { name = def.name, dx7 = dx7, def = def, flags = flags }
  return true
end

function M.clear(n)
  local ok, err = slot(n)
  if not ok then return nil, err end
  native.md_algorithm_set(n, nil)
  M.defined[n] = nil
  return true
end

function M.name(n)
  local d = M.defined[n]
  return d and d.name
end

function M.fallback(n)
  if type(n) == "number" and n >= 1 and n <= 32 then return n end
  local d = M.defined[n]
  return d and d.dx7 or 1
end

for n = M.First, M.Last do native.md_algorithm_set(n, nil) end     -- (none until a script's)

return M
