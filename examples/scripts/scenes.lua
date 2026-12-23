-- scenes.lua: four scenes of the mix, and a glide from one to another.
--
-- A scene keeps each TG's volume, pan, detune, cutoff, resonance, reverb
-- and delay sends and portamento time, the master volume, and every
-- effect parameter that is a number (the reverb's size, the delay's
-- feedback...: not the switches and choices). Going to a scene glides
-- each of them there over Glide ms, so a filter opens and the reverb grows
-- smoothly rather than jumping. The voices and the notes are not changed.
--
-- Menu: Scenes (at the end of the main menu)
--   Scene     the scene Store and Go use, 1-4
--   Store     Select: the mix now is the scene
--   Go        Select: glide to the scene
--   Glide     0 (at once) to 10000 ms
--   CC        a MIDI CC (any channel) that crossfades from scene 1 (0) to
--             scene 2 (127); 0: none
--
-- Actions (minidexed.lua's controls):
--   scene:N        glide to scene N
--   scene_store:N  the mix now is scene N
--
-- The scenes are saved with the performance.

local hooks = require "hooks"
local menu = require "menu"
local actions = require "actions"
local sched = require "sched"
local synth = require "synth"
local fx = require "fx"
local performance = require "performance"

local Count = 4
local Step = 10                 -- ms between the steps of a glide
local TGSettings = { "volume", "pan", "detune", "cutoff", "resonance",
         "reverb_send", "delay_send", "portamento.time" }

-- Saved with the performance: each its default, lowest and highest
local cfg = performance.script_settings("scenes", {
  glide = { 2000, 0, 10000 }, cc = { 0, 0, 119 },
})
local scene = 1                 -- the scene Store and Go use
local scenes = {}               -- [n] = a scene (below), or nil
local task = nil                -- the glide

-- The effect parameters that are numbers, as "effect.param"
local function fx_params()
  local list = {}
  for _, e in ipairs(fx.effects) do
    for _, p in ipairs(e.params) do
      if not p.choices then list[#list + 1] = { e.name, p.name } end
    end
  end
  return list
end
local FX = fx_params()

-- The mix now: { tg = { [tg] = { [name] = v } }, fx = { ["e.p"] = 0..1 }, master }
local function take()
  local s = { tg = {}, fx = {}, master = synth.master_volume() }
  for tg = 1, synth.tg_count() do
    local t = {}
    for _, name in ipairs(TGSettings) do t[name] = synth.get(tg, name) end
    s.tg[tg] = t
  end
  for _, p in ipairs(FX) do s.fx[p[1] .. "." .. p[2]] = fx.get_unit(p[1], p[2]) end
  return s
end

local function mix(a, b, x) return a + (b - a) * x end

-- What differs between scenes a and b: { tg, name, from, to } for a TG
-- setting, { effect, param, from, to, fx = true } for an effect's, and
-- the master volume's (worked out once: a glide's steps set only these)
local function diff(a, b)
  local d = {}
  for tg = 1, synth.tg_count() do
    local ta, tb = a.tg[tg], b.tg[tg]
    if ta and tb then
      for _, name in ipairs(TGSettings) do
        local p, q = ta[name], tb[name]
        if type(p) == "number" and type(q) == "number" and p ~= q then
          d[#d + 1] = { tg, name, p, q }
        end
      end
    end
  end
  for _, p in ipairs(FX) do
    local key = p[1] .. "." .. p[2]
    local u, w = a.fx[key], b.fx[key]
    if type(u) == "number" and type(w) == "number" and u ~= w then
      d[#d + 1] = { p[1], p[2], u, w, fx = true }
    end
  end
  if type(a.master) == "number" and type(b.master) == "number" and a.master ~= b.master then
    d[#d + 1] = { nil, "master", a.master, b.master }
  end
  return d
end

-- Puts the mix at x (0..1) of the way along a diff
local function put(d, x)
  for _, c in ipairs(d) do
    local v = mix(c[3], c[4], x)
    if c.fx then
      fx.set_unit(c[1], c[2], v)
    elseif c[1] == nil then
      v = math.floor(v + 0.5)
      if v ~= synth.master_volume() then synth.set_master_volume(v) end
    else
      v = math.floor(v + 0.5)
      if synth.get(c[1], c[2]) ~= v then synth.set(c[1], c[2], v) end
    end
  end
end

local function stop()
  if task then task:cancel() task = nil end
end

local function go(n)
  local target = scenes[n]
  if not target then
    menu.message("Scenes", "Scene " .. n, "Not stored")
    return
  end
  stop()
  local d = diff(take(), target)
  if cfg.glide <= 0 then put(d, 1) return end
  local steps = math.max(1, math.floor(cfg.glide / Step))
  local i = 0
  task = sched.every(Step, function()
    i = i + 1
    put(d, i / steps)
    if i >= steps then task = nil return false end
  end)
end

local crossfade = nil           -- the diff from scene 1 to 2, for the CC

local function store(n)
  scenes[n] = take()
  crossfade = nil
  menu.message("Scenes", "Scene " .. n, "Stored")
end

hooks.on("midi.cc", function(_, cc, value)
  if cfg.cc > 0 and cc == cfg.cc then
    if scenes[1] and scenes[2] then
      stop()
      crossfade = crossfade or diff(scenes[1], scenes[2])
      put(crossfade, value / 127)
    end
    return true
  end
end)

-- scene:N's N, or the menu's Scene; nil if not 1-Count
local function scene_number(n)
  n = math.floor(n or scene)
  if n >= 1 and n <= Count then return n end
  menu.message("Scenes", "Scene " .. n, "No such scene")
end

actions.register("scene", function(n)
  n = scene_number(n)
  if n then go(n) end
end)
actions.register("scene_store", function(n)
  n = scene_number(n)
  if n then store(n) end
end)

---------------------------------------------------------------------------
-- The menu

local function item(name, key, step, format)
  local min, max = performance.setting_range(cfg, key)
  return menu.value_item {
    name = name, min = min, max = max, step = step, format = format,
    get = function() return cfg[key] end,
    set = function(v) cfg[key] = v end,
  }
end

hooks.on("menu.build", function(menus)
  table.insert(menus.main, menu.submenu_item("Scenes", {
    menu.value_item { name = "Scene", min = 1, max = Count,
      get = function() return scene end,
      set = function(v) scene = v end,
      format = function(v) return v .. (scenes[v] and "" or " (empty)") end },
    menu.command_item { name = "Store", run = function() store(scene) end,
      format = function() return "Select: to " .. scene end },
    menu.command_item { name = "Go", run = function() go(scene) end,
      format = function() return "Select: to " .. scene end },
    item("Glide", "glide", 100, function(v) return v .. " ms" end),
    item("CC", "cc", 1, function(v) return v == 0 and "Off" or tostring(v) end),
  }))
end)

---------------------------------------------------------------------------
-- The scenes, saved with the performance beside the settings

hooks.on("performance.save", function(_, extra)
  local saved = {}
  for n = 1, Count do
    if scenes[n] then saved[tostring(n)] = scenes[n] end
  end
  if next(saved) then extra.scenes = { scenes = saved } end
end)

hooks.on("performance.load", function(_, data)
  stop()
  scenes, crossfade = {}, nil
  local saved = data.scripts and data.scripts.scenes
  if type(saved) == "table" and type(saved.scenes) == "table" then
    for n = 1, Count do
      local s = saved.scenes[tostring(n)] or saved.scenes[n]
      if type(s) == "table" and type(s.tg) == "table" and type(s.fx) == "table" then
        scenes[n] = s
      end
    end
  end
end)

return { unload = stop }
