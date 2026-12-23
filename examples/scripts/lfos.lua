-- lfos.lua: several LFOs at once, moving one TG's sound: the modulation
-- matrix's LFOs (modmatrix.lua) at different rates, shapes and phases,
-- key sync, a tempo-locked one, a source of the script's own, and the
-- operators' gains at audio rate.
--
--   LFO 5  sine, 0.23 Hz            -> op2.gain   (a modulator: the timbre swells)
--   LFO 6  triangle, 0.37 Hz,       -> op4.gain   (another, against it)
--          half a cycle on
--   LFO 7  smooth (a random drift), -> detune, pan
--          0.5 Hz
--   LFO 8  sine, 5.5 Hz, key sync   -> "vibrato": the script's own source,
--                                      LFO 8 times the mod wheel, -> pitch_bend
--   LFO 4  triangle, 2 beats        -> cutoff     (in time with the tempo)
--
-- Two operators' gains move against each other, so a voice with modulators
-- on OP2 and OP4 (most two-stack voices: algorithms 1, 5, 6...) changes
-- its colour slowly without getting louder; the drift keeps it from
-- sounding fixed; the vibrato comes in with the mod wheel and starts at
-- the same point of its cycle for every note.
--
-- Menu: LFOs (at the end of the main menu)
--   TG      the TG moved
--   Depth   all the routes' depths, 0-99 (50: as above)
--   Speed   all the rates (but the tempo's), 0-99 (50: as above, each
--           step 4% faster or slower)
--   On      on or off
--
-- It takes LFOs 4 to 8: a performance's matrix that uses them is changed
-- while it is on, and given back when it goes off or the script is
-- unloaded. The settings are saved with the performance.

local hooks = require "hooks"
local menu = require "menu"
local synth = require "synth"
local modmatrix = require "modmatrix"

local cfg = { tg = 1, depth = 50, speed = 50, on = 0 }

-- What it sets: LFO n's spec, and the routes (depths at Depth 50)
local LFOs = {
  [4] = { shape = "triangle", beats = 2 },
  [5] = { shape = "sine", rate = 0.23 },
  [6] = { shape = "triangle", rate = 0.37, phase = 0.5 },
  [7] = { shape = "smooth", rate = 0.5 },
  [8] = { shape = "sine", rate = 5.5, key_sync = true },
}
local Routes = {
  { source = "lfo5", target = "op2.gain", depth = 8 },          -- +-6 dB
  { source = "lfo6", target = "op4.gain", depth = 8 },
  { source = "lfo7", target = "detune", depth = 6 },            -- cents
  { source = "lfo7", target = "pan", depth = 24 },
  { source = "vibrato", target = "pitch_bend", depth = 0.02 },  -- (of the bend range)
  { source = "lfo4", target = "cutoff", depth = 12 },
}

local made = {}         -- the routes made
local taken = false     -- LFOs 4-8 are ours
local named = false     -- the "vibrato" source is ours (another script's is left)

local function source_owner(name)
  for _, s in ipairs(modmatrix.sources()) do
    if s.name == name then return s.owner end
  end
  return nil
end

local function give_back()
  for _, r in ipairs(made) do modmatrix.remove(r) end
  made = {}
  if named and source_owner("vibrato") == named then modmatrix.source("vibrato", nil) end
  named = false
  if taken then
    -- the performance's LFOs again (or none)
    local m = modmatrix.get()
    local lfos = m and m.lfos or {}
    for n in pairs(LFOs) do modmatrix.lfo(n, lfos[n]) end
    taken = false
  end
end

local function apply()
  give_back()
  if cfg.on == 0 then return end
  local speed = 1.04 ^ (cfg.speed - 50)
  for n, l in pairs(LFOs) do
    local x = {}
    for k, v in pairs(l) do x[k] = v end
    if x.rate then x.rate = math.min(50, x.rate * speed) end
    assert(modmatrix.lfo(n, x))
  end
  taken = true
  -- a source of the script's own: a key-synced LFO as deep as the mod wheel
  modmatrix.source("vibrato", function(now)
    return modmatrix.value("lfo8", nil, now) * modmatrix.value("mod_wheel", nil, now)
  end)
  named = source_owner("vibrato")
  local depth = cfg.depth / 50
  for _, r in ipairs(Routes) do
    local spec = { source = r.source, target = r.target, depth = r.depth * depth, tg = cfg.tg }
    made[#made + 1] = assert(modmatrix.route(spec))
  end
end

local function item(name, key, min, max, format)
  return menu.value_item {
    name = name, min = min, max = max, format = format,
    get = function() return cfg[key] end,
    set = function(v) cfg[key] = v apply() end,
  }
end

hooks.on("menu.build", function(menus)
  table.insert(menus.main, menu.submenu_item("LFOs", {
    item("TG", "tg", 1, synth.tg_count(), function(v) return "TG" .. v end),
    item("Depth", "depth", 0, 99),
    item("Speed", "speed", 0, 99),
    item("On", "on", 0, 1, function(v) return v == 1 and "On" or "Off" end),
  }))
end)

hooks.on("performance.save", function(_, extra)
  if cfg.on == 1 then extra.lfos = cfg end
end)

-- A performance's matrix replaces the LFOs: set them again (or, with the
-- script off in it, leave the performance's)
hooks.on("performance.applied", function(perf)
  local saved = perf.scripts and perf.scripts.lfos
  taken = false                 -- (the performance's own now)
  if type(saved) == "table" then
    for k in pairs(cfg) do
      if type(saved[k]) == "number" then cfg[k] = saved[k] end
    end
  else
    cfg.on = 0
  end
  apply()
end)

return {
  unload = give_back,
  set = function(tg, on)        -- (from the console)
    cfg.tg, cfg.on = tg, on and 1 or 0
    apply()
  end,
}
