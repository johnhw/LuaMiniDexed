-- send.lua: MIDI and OSC sent to the synth from Lua, in one line. Each is
-- handled as if it had come in from outside: the hooks see it, the CC map,
-- MIDI learn and the settings apply. In the screen's Lua consoles they are
-- send_midi and send_osc.
--
--   send.midi{ note_on = 64 }     one message, by name (send.Kinds), with
--                                 what else it takes (numbers as MIDI has
--                                 them, but channels 1-16):
--       { note_on = 64, velocity = 100, length = 500 }   length: ms until
--                                 its note off (default: none is sent)
--       { note_off = 64 }
--       { cc = 74, value = 90 }
--       { program = 5 }           0-127
--       { bend = -8192 }          -8192 to 8191
--       { aftertouch = 80 }       with note = 64: that key's own
--     channel = 1-16 for each (default 1)
--   send.midi{ 0x90, 64, 100 }    a message's bytes (SysEx too)
--   send.osc("/tg1/cutoff", 70)   an OSC message: osc.lua lists the
--                                 addresses. (osc.send sends one out)
--   send.Fields                   the names send.midi takes
--
-- Both return true, or nil and why.

local midi = require "midi"
local osc = require "osc"
local sched = require "sched"

local M = {}

-- A message by its name: fn(its value, the table) -> status (channel 1's),
-- data 1, data 2; or nil and why
local function data(name, v, lo, hi)
  lo, hi = lo or 0, hi or 127
  if type(v) ~= "number" or v % 1 ~= 0 or v < lo or v > hi then
    return nil, ("send.midi: %s: %s is not a whole number, %d to %d"):format(name, tostring(v), lo, hi)
  end
  return v
end
local function message(status, name1, v1, name2, v2)
  local a, why = data(name1, v1)
  if not a then return nil, why end
  local b = 0
  if name2 then
    b, why = data(name2, v2)
    if not b then return nil, why end
  end
  return status, a, b
end

M.Kinds = {
  note_on = function(v, t) return message(0x90, "note_on", v, "velocity", t.velocity or 100) end,
  note_off = function(v) return message(0x80, "note_off", v) end,
  cc = function(v, t) return message(0xB0, "cc", v, "value", t.value) end,
  program = function(v) return message(0xC0, "program", v) end,
  bend = function(v)
    local ok, why = data("bend", v, -8192, 8191)
    if not ok then return nil, why end
    return 0xE0, (v + 8192) % 128, math.floor((v + 8192) / 128)
  end,
  aftertouch = function(v, t)
    if t.note then return message(0xA0, "note", t.note, "aftertouch", v) end
    return message(0xD0, "aftertouch", v)
  end,
}
M.Fields = { "note_on", "note_off", "cc", "program", "bend", "aftertouch",
             "channel", "velocity", "length", "value", "note" }

local known = {}
for _, name in ipairs(M.Fields) do known[name] = true end

local function bytes(t)
  local out = {}
  for i, v in ipairs(t) do
    local ok, why = data("byte " .. i, v, 0, 255)
    if not ok then return nil, why end
    out[i] = string.char(v)
  end
  local status = t[1]
  local n = status >= 0xF0 and #out or midi.length(status)
  if status < 0x80 or #out ~= n then return nil, "send.midi: those bytes are not one whole message" end
  midi.input(nil, table.concat(out))
  return true
end

function M.midi(t)
  if type(t) ~= "table" then return nil, "usage: send_midi{ note_on = 64 }" end
  if t[1] then return bytes(t) end
  local kind
  for k in pairs(t) do
    if not known[k] then return nil, ("send.midi: no %s (%s)"):format(tostring(k), table.concat(M.Fields, " ")) end
    if M.Kinds[k] then
      if kind then return nil, ("send.midi: %s and %s: one message at a time"):format(kind, k) end
      kind = k
    end
  end
  if not kind then return nil, "send.midi: which message? note_on, note_off, cc, program, bend or aftertouch" end
  local ch, why = data("channel", t.channel or 1, 1, 16)
  if not ch then return nil, why end
  local status, a, b = M.Kinds[kind](t[kind], t)
  if not status then return nil, a end
  local ms = kind == "note_on" and t.length
  if ms and not (type(ms) == "number" and ms >= 0 and ms < math.huge) then
    return nil, "send.midi: length is in ms"
  end
  midi.input(nil, status + ch - 1, a, b)
  if ms then sched.after(ms, midi.input, nil, 0x80 + ch - 1, a, 0).keep = true end
  return true
end

M.osc = osc.run

return M
