-- nrpn.lua: registered and non-registered parameters (RPN, NRPN): a parameter chosen by number with two
-- CCs, then its value with others, on a channel. Each input (a device, and a cable of it) has its own: two
-- controllers on one channel do not choose for each other.
--
--   CC 101, 100   an RPN: its number's high and low 7 bits; 99, 98   an NRPN
--   CC 6, 38      its value: the high 7 bits, and the low 7 of a controller that has them
--   CC 96, 97     a step up, down
--
-- The RPNs that MIDI defines, on the channel's TGs (M.Registered: a script may add to it):
--   0:0   the pitch bend's range, semitones          pitch_bend.range
--   0:1   fine tuning, 64 (or 64:0) is none          detune, -100 to 100 cents (the DX7's steps are 2 cents)
--   0:2   coarse tuning, 64 is none, semitones       note_shift
--   127:127   no parameter: CC 6 and the others do nothing (or what midi.cc has them do)
-- An NRPN moves what the setting midi.nrpn has for it: { ["1:20"] = "cutoff" }, named as in
-- midi.cc, over its whole range: in 128 steps, or 16384 from a controller that sends CC 38.
--
-- A CC that is learnt (learn.lua) or in midi.cc is that and nothing else; the value's four are taken only while
-- a parameter that is known here is chosen.
--
--   nrpn.from(device, cable)   what an input has chosen, for the three below; left out, a script's
--   nrpn.cc(ch, cc, v, from)   from midi.lua (ch 1-16): nil if it is not one of these; true, if it is and there
--                          is nothing to set; else a parameter { any, set } and its value:
--                          set(value), if any (once, for a channel a TG listens to), else set(tg, value)
--                          for each TG of the channel
--   nrpn.takes(ch, cc, from)   whether that CC is a parameter's now, known here or not (MIDI learn leaves it)
--   nrpn.chosen(ch, from)  the parameter chosen on ch, as a text to show ("NRPN 1:20"), or nil
--   nrpn.reset([ch [, device]])   none is chosen: on ch, or all; by the device (Reset All Controllers), or by any
--                          (System Reset)
--   nrpn.number(key)       "1:20" or 148 as a number, 0-16383; nil if it is neither
--   nrpn.configure(cfg)    midi.nrpn

local config = require "config"
local cores = require "cores"
local fault = require "fault"
local native = require "native"
local targets = require "targets"
local util = require "util"

local M = {}

local floor, clamp = math.floor, util.clamp
local DataHigh, DataLow, Up, Down = 6, 38, 96, 97
local NLow, NHigh, RLow, RHigh = 98, 99, 100, 101
local None = 16383                      -- (127:127)
local Selects = { [NLow] = true, [NHigh] = true, [RLow] = true, [RHigh] = true }
local Values = { [DataHigh] = true, [DataLow] = true, [Up] = true, [Down] = true }

-- [number] = { path, value = fn(high, low or nil) -> in the setting's own units,
-- step = fn(tg) -> how many of those one of the TG's synth is (nil: 1) }
M.Registered = {
  [0] = { "pitch_bend.range", function(high) return high end },
  [1] = { "detune", function(high, low) return ((high - 64) * 128 + (low or 0)) / 8192 * 100 end,
    step = function(tg) return cores.of(tg).DetuneCents end },
  [2] = { "note_shift", function(high) return high - 64 end },
}

local map = {}                          -- [an NRPN's number] = a parameter, below
local bound = {}                        -- [an RPN's row] = the same
local inputs = {}                       -- [device][cable][ch] = { rpn (true: an RPN), high = { [false], [true] }, low = {...},
        -- msb, lsb (the value's, nil until they come) }

-- What to do with target t: { t, any, value = fn(high, low), set = fn(tg, v) or fn(v), step = fn(tg, up) or
-- fn(up) } (fn(v), fn(up): any). own: an RPN's value, in the target's units; else 0-127 over its range
local function parameter(t, own)
  -- (a TG's: as a CC for the TGs of a channel, for each TG in turn)
  local mover = targets.cc(t.per_tg and t.tg and targets.find(t.name) or t)
  if not mover then return nil end
  local e = { t = t, any = t.tg ~= nil or not t.per_tg }
  -- (on is t as it is on the TG; the synth of one may have none)
  local function is_number(on) return on.min and on.set and on.kind ~= "control" end
  local function put(tg, on, v)         -- (v in its units)
    on.set(tg, clamp(on.whole and util.round(v) or v, on.min, on.max))
  end
  local function move(tg, v)
    local on = targets.at(t, tg)
    if not on then return end
    if own then put(tg, on, v)
    elseif is_number(on) then put(tg, on, targets.from_unit(on, v, 127))
    else
      if t.kind == "control" then v = util.round(v) end
      if t.per_tg then mover(tg, v) else mover(v) end
    end
  end
  -- a step: 1 of a whole number (or its own), a CC's of another; anything else goes to its first or its last
  local function step(tg, up)
    local on = targets.at(t, tg)
    if not on then return end
    local v, d = is_number(on) and on.get and on.get(tg), up and 1 or -1
    if type(v) ~= "number" then move(tg, up and 127 or 0)
    elseif on.whole or on.step then put(tg, on, v + d * (on.step or 1))
    else put(tg, on, targets.from_unit(on, clamp(targets.to_unit(on, v, 127) + d, 0, 127), 127)) end
  end
  e.value = own or function(high, low) return low and (high * 128 + low) / 16383 * 127 or high end
  local function each(fn)
    if not e.any then
      return function(tg, v)
        fn(tg, v)
        targets.moved(t, tg)
      end
    end
    return function(v)
      if t.tg == "all" then
        for tg = 1, native.md_tg_count() do fn(tg, v) end
      elseif t.tg == nil or t.tg <= native.md_tg_count() then
        fn(t.tg, v)
      end
      targets.moved(t, t.tg)
    end
  end
  e.set, e.step = each(move), each(step)
  return e
end

function M.number(key)
  if type(key) == "string" then
    local high, low = key:match("^(%d+):(%d+)$")
    high, low = tonumber(high), tonumber(low)
    if high and high <= 127 and low <= 127 then return high * 128 + low end
    return nil
  end
  if type(key) == "number" and key % 1 == 0 and key >= 0 and key < None then return key end
end

local function rest(from, ch)
  for c = ch or 1, ch or 16 do
    from[c] = { rpn = true, high = { [true] = 127, [false] = 127 }, low = { [true] = 127, [false] = 127 } }
  end
end

function M.from(device, cable)
  device, cable = device or "script", cable or 0
  local cables = inputs[device]
  if not cables then
    cables = {}
    inputs[device] = cables
  end
  local from = cables[cable]
  if not from then
    from = {}
    rest(from)
    cables[cable] = from
  end
  return from
end

function M.reset(ch, device)
  for name, cables in pairs(inputs) do
    if device == nil or name == device then
      for _, from in pairs(cables) do rest(from, ch) end
    end
  end
end

local function current(c)
  local n = c.high[c.rpn] * 128 + c.low[c.rpn]
  if n == None then return nil end
  if not c.rpn then return map[n] end
  local row = M.Registered[n]
  if row and bound[row] == nil then
    local t = targets.find(row[1])
    local e = t and parameter(t, row[2])
    if e and row.step then
      local set = e.set
      e.set = function(tg, v) set(tg, v / row.step(tg)) end
    end
    bound[row] = e or false
  end
  return row and bound[row] or nil
end

function M.takes(ch, cc, from)
  if Selects[cc] then return true end
  if not Values[cc] then return false end
  local c = (from or M.from())[ch]
  return c.high[c.rpn] * 128 + c.low[c.rpn] ~= None
end

function M.chosen(ch, from)
  local c = (from or M.from())[ch]
  local high, low = c.high[c.rpn], c.low[c.rpn]
  if high == 127 and low == 127 then return nil end
  return ("%s %d:%d"):format(c.rpn and "RPN" or "NRPN", high, low)
end

local steps = { [true] = { any = true }, [false] = { any = false } }       -- (a step as a parameter to set: made once)
local stepped                           -- the parameter it is of
steps[true].set = function(up) stepped.step(up) end
steps[false].set = function(tg, up) stepped.step(tg, up) end

function M.cc(ch, cc, v, from)
  local c = (from or M.from())[ch]
  if Selects[cc] then
    c.rpn = cc >= RLow
    local part = (cc == RHigh or cc == NHigh) and c.high or c.low
    part[c.rpn] = v
    c.msb, c.lsb = nil, nil
    return true
  end
  if not Values[cc] then return nil end
  local e = current(c)
  if not e then return nil end
  if cc == DataHigh then
    c.msb = v
    -- (a controller that sends the low bits is about to: with those it sent last)
    return e, e.value(v, c.lsb)
  elseif cc == DataLow then
    c.lsb = v
    if not c.msb then return true end   -- (the high ones follow)
    return e, e.value(c.msb, v)
  end
  stepped = e
  return steps[e.any], cc == Up
end

function M.configure(cfg)
  map = {}
  for key, name in pairs(cfg.midi.nrpn or {}) do
    local n = M.number(key)
    local t, why = targets.find(name)
    local e = t and parameter(t)
    if e and n then map[n] = e
    else fault.warn("midi.nrpn", ("[%q] = %q: %s"):format(tostring(key), tostring(name), why or "a controller cannot move it")) end
  end
end
config.on_change("midi.nrpn", M.configure)

return M
