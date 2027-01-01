-- notemod.lua: what moves a voice's parameters for each note by itself: envelopes, LFOs and
-- routes, as a performance's matrix has them for a whole TG (modmatrix.lua), but in the voice.
--
-- A synth core has them if its description says move = "note" of a row (cores/api.md), and its C++ asks
-- for a note's parameters (audio/notemod.h, which does all of it). They are rows of the
-- voice then, after the core's own, so the files, menus, undo and CCs have them as they have any:
--
--   eg1 = { attack = 78, decay = 80 }, route1 = { source = "eg1", target = "filter.cutoff", depth = 54 }
--
-- As such a voice's file has them, so these are for good: more may come, after these.
--
-- envelopes = "dx7" in the description (its C++: audio/dx7notes.h) gives a core the DX7's in their place: the
-- amplitude's envelope with what scales it by key and velocity (env), the pitch envelope (pitch_eg), its LFO as LFO 1,
-- and EG 1 and 2 with four rates and levels. LFO 2 and the routes are as for the others:
--
--   env = { rate1 = 60, level2 = 80, velocity_sens = 4 }, lfo1 = { speed = 30, pitch_depth = 8 }

local M = {}

M.EGs, M.LFOs, M.Routes = 2, 2, 8
-- (as notemod.h's TSource)
M.Sources = { "off", "eg1", "eg2", "lfo1", "lfo2", "velocity", "key", "random",
              "mod_wheel", "foot_control", "breath_control", "aftertouch" }
-- (as audio/beats.h has them; those of the delay, and longer ones)
M.Syncs = { "off", "1/32", "1/16t", "1/16", "1/8t", "1/16d", "1/8", "1/4t", "1/8d", "1/4", "1/2t", "1/4d", "1/2", "1/2d", "1/1",
            "2/1", "4/1", "8/1" }
M.Groups = { eg = true, lfo = true, route = true, pitch_eg = true }

local Names = { off = "Off", eg1 = "EG 1", eg2 = "EG 2", lfo1 = "LFO 1", lfo2 = "LFO 2", velocity = "Velocity", key = "Key",
  random = "Random", mod_wheel = "Mod. Wheel", foot_control = "Foot Control", breath_control = "Breath Control", aftertouch = "Aftertouch" }
function M.source_label(name) return Names[name] or name end

local function lfo_rows()
  return
    { "shape", "choice", "sine", label = "Wave", was = "Shape", choices = { "sine", "triangle", "saw", "square", "random", "smooth" } },
    { "rate", "real", 5, min = 0.05, max = 30, label = "Rate", unit = "Hz", step = 0.05, move = "audio" },
    { "fade", "number", 0, min = 0, max = 99, label = "Delay", was = "Fade In", doc = "1 ms to 30 s from the note's start; 0: none" },
    { "start", "choice", "free", label = "Start", choices = { "free", "key", "together" },
      doc = "free: each note at a place of its own; key: from its beginning; together: all as one, and on the beat if it has a sync" },
    { "sync", "choice", "off", label = "Beat", was = "Sync", choices = M.Syncs,
      doc = "a cycle in time with the tempo, in place of the rate: 1/8, 1/8d dotted, 1/8t a triplet's; 1/1 is four beats" }
end

-- What a core has of its own envelopes; and the DX7's (the names are an operator's, as a DX7's voice has them)
local function plain()
  return {
    { group = "eg", count = M.EGs, label = "EG",
      { "attack", "number", 0, min = 0, max = 99, label = "Attack", doc = "1 ms to 30 s" },
      { "decay", "number", 60, min = 0, max = 99, label = "Decay" },
      { "sustain", "number", 0, min = 0, max = 99, label = "Sustain" },
      { "release", "number", 60, min = 0, max = 99, label = "Release" } },
    { group = "lfo", count = M.LFOs, label = "LFO", lfo_rows() },
  }
end
local Curves = { "-lin", "-exp", "+exp", "+lin" }
local function stages(rates, levels, more)
  local rows = {}
  for i = 1, 4 do rows[i] = { "rate" .. i, "number", rates[i], min = 0, max = 99, label = "Rate " .. i, doc = i == 1 and "99 is the fastest" or nil } end
  for i = 1, 4 do rows[4 + i] = { "level" .. i, "number", levels[i], min = 0, max = 99, label = "Level " .. i } end
  rows[8].doc = "where it goes once the key is up, and starts from"
  for _, row in ipairs(more or {}) do rows[#rows + 1] = row end
  return rows
end
local function group(name, label, rows, count, short)
  rows.short = short
  rows.group, rows.label, rows.count, rows.titled = name, label, count, not count or nil   -- (several have a "Rate 1")
  return rows
end
local function dx7()
  local env = stages({ 60, 56, 56, 56 }, { 99, 99, 99, 0 }, {
    { "output_level", "number", 99, min = 0, max = 99, label = "Output Level", doc = "0.75 dB a step; at 99 no key can be louder" },
    { "breakpoint", "number", 39, min = 0, max = 99, label = "Break Point", scale = "breakpoint", doc = "39 is C3, middle C" },
    { "left_depth", "number", 0, min = 0, max = 99, label = "L Key Depth" },
    { "right_depth", "number", 0, min = 0, max = 99, label = "R Key Depth" },
    { "left_curve", "choice", "-lin", choices = Curves, label = "L Key Scale" },
    { "right_curve", "choice", "-lin", choices = Curves, label = "R Key Scale" },
    { "rate_scaling", "number", 0, min = 0, max = 7, label = "Rate Scaling", doc = "how much faster it is of a higher key" },
    { "amp_mod_sens", "number", 0, min = 0, max = 3, label = "A Mod Sens.", doc = "how far LFO 1 moves the level" },
    { "velocity_sens", "number", 3, min = 0, max = 7, label = "K Vel. Sens." } })
  env[8].doc = "above 0 the note sounds on, the key up"
  return {
    group("env", "Envelope", env, nil, "Env"),
    group("pitch_eg", "Pitch EG", stages({ 99, 99, 99, 99 }, { 50, 50, 50, 50 }, {
      { "range", "choice", 8, choices = { 8, 2, 1, 0.5 }, texts = { "8 Oct", "2 Oct", "1 Oct", "1/2 Oct" }, label = "Range", doc = "octaves, from level 0 to 99; 50 is none" } }), nil, "PEG"),
    group("eg", "EG", stages({ 99, 70, 57, 59 }, { 99, 25, 0, 0 }), M.EGs),
    { group = "lfo1", label = "LFO 1", titled = true,
      { "wave", "choice", "triangle", choices = { "triangle", "saw_down", "saw_up", "square", "sine", "sample_hold" }, label = "Wave" },
      { "speed", "number", 30, min = 0, max = 99, label = "Speed", move = "audio" },
      { "delay", "number", 0, min = 0, max = 99, label = "Delay" },
      { "sync", "bool", true, label = "Key Sync" },
      { "pitch_depth", "number", 0, min = 0, max = 99, label = "PMD", move = "audio" },
      { "amp_depth", "number", 0, min = 0, max = 99, label = "AMD", move = "audio" },
      { "pitch_mod_sens", "number", 1, min = 0, max = 7, label = "P Mod Sens.", doc = "how far LFO 1 moves the pitch, by its depth or by the wheel" } },
    { group = "lfo2", label = "LFO 2", titled = true, lfo_rows() },
  }
end

-- The rows, for a core that lets these be moved: { path, its row } each, in its order. envelopes: its description's
function M.rows(moved, envelopes)
  local targets, most = { "off" }, 0
  for i, p in ipairs(moved) do
    targets[i + 1] = p.path
    most = math.max(most, p.row.max - p.row.min)
  end
  local rows = envelopes == "dx7" and dx7() or plain()
  rows[#rows + 1] = { group = "route", count = M.Routes, label = "Route", short = "R", together = "Routes",
    { "source", "choice", "off", label = "Source", choices = M.Sources,
      doc = "0 to 1; the LFOs, random and the key (middle C 0, C9 1) -1 to 1" },
    { "by", "choice", "off", label = "By", choices = M.Sources, doc = "a second source, which scales the depth" },
    { "target", "choice", "off", label = "Target", choices = targets, target = true },
    { "depth", "real", 0, min = -most, max = most, label = "Depth", step = 0.1, move = "audio",
      doc = "how far the source at 1 moves the target, in the target's own units" } }
  return rows
end

return M
