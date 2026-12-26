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

local M = {}

M.EGs, M.LFOs, M.Routes = 2, 2, 8
-- (as notemod.h's TSource)
M.Sources = { "off", "eg1", "eg2", "lfo1", "lfo2", "velocity", "key", "random",
              "mod_wheel", "foot_control", "breath_control", "aftertouch" }
-- (as CNoteMod::Set's Beats; those that the delay has, and longer ones)
M.Syncs = { "off", "1/32", "1/16t", "1/16", "1/8t", "1/16d", "1/8", "1/4t", "1/8d", "1/4", "1/2t", "1/4d", "1/2", "1/2d", "1/1",
            "2/1", "4/1", "8/1" }
M.Groups = { eg = true, lfo = true, route = true }

local Names = { off = "Off", eg1 = "EG 1", eg2 = "EG 2", lfo1 = "LFO 1", lfo2 = "LFO 2", velocity = "Velocity", key = "Key",
  random = "Random", mod_wheel = "Mod Wheel", foot_control = "Foot", breath_control = "Breath", aftertouch = "Pressure" }
function M.source_label(name) return Names[name] or name end

-- The engine told where the beat is (tempo.lua), if a synth here has such LFOs: from its tick. While a song is stopped the
-- beat runs on, so that the LFOs do not stand still
M.BeatMs = 10
local next_at = 0
function M.tick()
  local now = require("sched").now()
  if now < next_at then return end
  next_at = now + M.BeatMs * 1000
  local tempo = require "tempo"
  require("native").md_beat(tempo.bpm(), tempo.beat(), (tempo.source() == "internal" or tempo.running()) and 1 or 0)
end

-- The rows, for a core that lets these be moved: { path, its row } each, in its order
function M.rows(moved)
  local targets, most = { "off" }, 0
  for i, p in ipairs(moved) do
    targets[i + 1] = p.path
    most = math.max(most, p.row.max - p.row.min)
  end
  return {
    { group = "eg", count = M.EGs, label = "EG",
      { "attack", "number", 0, min = 0, max = 99, label = "Attack", doc = "1 ms to 30 s" },
      { "decay", "number", 60, min = 0, max = 99, label = "Decay" },
      { "sustain", "number", 0, min = 0, max = 99, label = "Sustain" },
      { "release", "number", 60, min = 0, max = 99, label = "Release" } },
    { group = "lfo", count = M.LFOs, label = "LFO",
      { "shape", "choice", "sine", label = "Shape", choices = { "sine", "triangle", "saw", "square", "random", "smooth" } },
      { "rate", "real", 5, min = 0.05, max = 30, label = "Rate", unit = "Hz", step = 0.05, move = "audio" },
      { "fade", "number", 0, min = 0, max = 99, label = "Fade In", doc = "1 ms to 30 s from the note's start; 0: none" },
      { "start", "choice", "free", label = "Start", choices = { "free", "key", "together" },
        doc = "free: each note at a place of its own; key: from its beginning; together: all as one, and on the beat if it has a sync" },
      { "sync", "choice", "off", label = "Sync", choices = M.Syncs,
        doc = "a cycle in time with the tempo, in place of the rate: 1/8, 1/8d dotted, 1/8t a triplet's; 1/1 is four beats" } },
    { group = "route", count = M.Routes, label = "Route",
      { "source", "choice", "off", label = "Source", choices = M.Sources,
        doc = "0 to 1; the LFOs, random and the key (middle C 0, C9 1) -1 to 1" },
      { "by", "choice", "off", label = "By", choices = M.Sources, doc = "a second source, which scales the depth" },
      { "target", "choice", "off", label = "Target", choices = targets, target = true },
      { "depth", "real", 0, min = -most, max = most, label = "Depth", step = 0.1, move = "audio",
        doc = "how far the source at 1 moves the target, in the target's own units" } },
  }
end

return M
