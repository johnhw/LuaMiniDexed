-- core.lua (the core square): a pulse wave with one envelope, for the rest of the Lua.
--
-- What each part is for is in src/cores/README.md. A voice here is five numbers and
-- a name. The bank (there is one) is Voices, below; a voice cannot be stored on the
-- card, but a performance saves it: voice_data = { attack = 5, width = 25, ... }.
--
-- For scripts: synth.voice_set(tg, "width", 25), synth.voice_get(tg, "width"), the
-- targets "voice.attack" ... "voice.width" and "width" (-49 to 49, moved from the
-- voice's at audio rate: a curve's or a modulation route's).

local M = {}

M.Name = "square"
M.MaxBank = 1
M.NameSize = 10

-- A voice's parameters, in the engine's order (CToneGenerator::TVoiceField):
-- { name, engine's number, label, min, max, default }
M.Fields = {
  { "attack", 0, "Attack", 0, 99, 5 }, { "decay", 1, "Decay", 0, 99, 60 },
  { "sustain", 2, "Sustain", 0, 99, 70 }, { "release", 3, "Release", 0, 99, 30 },
  { "width", 4, "Width", 1, 99, 50 },           -- (percent of a cycle)
}
local Field = {}
for _, f in ipairs(M.Fields) do Field[f[1]] = f end

M.Voices = {
  { name = "Square" },
  { name = "Pulse", width = 20 },
  { name = "Organ", attack = 10, decay = 0, sustain = 99, release = 15 },
  { name = "Pluck", attack = 0, decay = 45, sustain = 0, release = 40, width = 30 },
  { name = "Pad", attack = 65, decay = 70, sustain = 80, release = 65, width = 40 },
}
M.PerBank = #M.Voices

-- A voice table (voice_data), each value held to its range: whole; nil if it is not one
local function voice_from(t)
  if type(t) ~= "table" then return nil end
  local v = { name = tostring(t.name or ""):sub(1, M.NameSize) }
  for _, f in ipairs(M.Fields) do
    local x = tonumber(t[f[1]]) or f[6]
    if x ~= x then x = f[6] end
    v[f[1]] = math.max(f[4], math.min(f[5], math.floor(x + 0.5)))
  end
  return v
end

-- The performance file
M.TGRows = { {
  { "voice_data", "square", {}, doc = "the voice itself: { name, attack, decay, sustain, release (0-99), width (1-99, percent) }; empty: the bank's voice" },
} }
M.check = {
  square = function(v) if type(v) == "table" then return next(v) and voice_from(v) or v end end,
}
M.StateKeys = {}
M.CC = {}
function M.read_tg(file) return file end
function M.write_tg() end
M.VoiceKeys = { voice_data = true }
function M.json_voice(tg) return type(tg.voice_data) == "table" and next(tg.voice_data) and tg.voice_data or nil end

-- synth.lua's voice functions
function M.voice(S, host)
  local native = require "native"
  local state, changed, no_tg = host.state, host.changed, host.no_tg
  local names = {}                      -- [tg] = its voice's name (the engine has none)

  local function load(tg, v)
    if not state(tg) then return no_tg(tg) end
    S.settle(tg)
    for _, f in ipairs(M.Fields) do native.md_tg_pulse_set(tg, f[2], v[f[1]]) end
    names[tg] = v.name
    state(tg).voice_kept = nil          -- (another's: synth.keep)
    changed()
    return true
  end

  function S.bank_valid(bank) return bank == 1 end
  function S.bank_next() return 1 end
  function S.bank_name(bank) return bank == 1 and "Square" or "" end
  function S.bank_voice_name(bank, n) return bank == 1 and M.Voices[n] and M.Voices[n].name or "" end
  function S.load_bank_voice(tg, _, n) return load(tg, voice_from(M.Voices[n] or M.Voices[1])) end
  function S.store_voice() return nil, "this synth's bank is built in: save the performance" end

  function S.voice_name(tg) return state(tg) and names[tg] or "" end
  function S.set_voice_name(tg, name)
    if not state(tg) then return no_tg(tg) end
    names[tg] = tostring(name):sub(1, M.NameSize)
    return true
  end

  function S.voice_field(path)
    local f = Field[path]
    if f then return 0, f end
  end
  function S.voice_get(tg, path)
    local f = Field[path]
    return f and state(tg) and native.md_tg_pulse_get(tg, f[2]) or 0
  end
  function S.voice_set(tg, path, value)
    local f = Field[path]
    if not f then return nil, tostring(path) .. " is not a voice parameter" end
    if not state(tg) then return no_tg(tg) end
    S.settle(tg, path)
    native.md_tg_pulse_set(tg, f[2], host.whole(value))
    return true
  end
  function S.voice_part() end           -- (each sets itself alone)
  function S.voice_path() end           -- (no SysEx changes it)

  function S.voice_copy(tg)
    S.settle(tg)
    local v = { name = S.voice_name(tg) }
    for _, f in ipairs(M.Fields) do v[f[1]] = S.voice_get(tg, f[1]) end
    return v
  end
  function S.voice_paste(tg, v) return load(tg, voice_from(v)) end
  function S.voice_random(tg)
    local v = { name = "Random" }
    for _, f in ipairs(M.Fields) do v[f[1]] = math.random(f[4], f[5]) end
    v.attack = math.floor(v.attack / 2)         -- (one that can be heard at once)
    return load(tg, voice_from(v))
  end
  function S.voice_hash(tg)
    local h = 0
    for _, f in ipairs(M.Fields) do h = (h * 31 + S.voice_get(tg, f[1])) % 4294967296 end
    return h
  end

  return {
    bindings = { { "voice_data",
      set = function(tg, v) if type(v) == "table" and next(v) then load(tg, voice_from(v)) end end,
      get = function(tg) return state(tg) and S.voice_copy(tg) or {} end } },
    start = function() end,
    boot = function() end,
  }
end

-- midi.lua: no SysEx of its own
function M.sysex(midi)
  function midi.send_voice() return nil, "this synth has no voice SysEx" end
  return { take = function() end, commands = {}, entries = {} }
end

-- menu/layout.lua: the voice editor
function M.menus(layout)
  local items = { prefix = "tg{tg}.voice." }
  for i, f in ipairs(M.Fields) do items[i] = f[1] end
  items[#items + 1] = { "Name", "@text", "voice_name" }
  items[#items + 1] = { "Randomize", "@randomize", "voice" }
  layout.Menus.edit_voice = items
end

-- targets.lua
function M.voice_target(name)
  local path = name:match("^voice%.(.+)$")
  local f = path and Field[path]
  if not f then return nil end
  local S = require "synth"
  local spread = require("targets").spread
  return { kind = "voice", per_tg = true, min = f[4], max = f[5], whole = true,
     from_cc = function(v) return spread(v, 0, 127, f[4], f[5]) end,
     get = function(tg) return S.voice_get(tg, path) end,
     set = function(tg, v)
      if type(v) ~= "number" then return nil, name .. ": a number" end
      return S.voice_set(tg, path, v)
     end }
end

function M.engine_target(name, host)
  if name ~= "width" then return nil end
  local c = host.curve_of(name, 1)
  return { kind = "engine", per_tg = true, min = -49, max = 49, curve = c,
     from_cc = function(v) return (v - 64) * 49 / 64 end,
     get = function(tg) return host.curve_value(c, tg, true) end,
     set = function() return nil, name .. ": moved by a curve or a modulation route" end }
end

return M
