-- spread.lua: a fat, wide sound from one TG. The reference TG's voice
-- and settings are copied to the TGs after it, which are then detuned and
-- panned evenly either side of it.
--
-- Menu: Spread (at the end of the main menu)
--   Ref TG    the TG to copy
--   Copies    how many TGs after it to use (0: off)
--   Detune    the outermost copies' detune, either way (0-99)
--   Width     the pan spread, 0 (centre) to 127 (hard left to hard right)
--
-- A copy is the reference as it is when Ref TG or Copies is turned: its synth,
-- voice and settings (turn Copies to copy it again). With fewer copies, or
-- another reference, the TGs that are none any more are as they were before.
--
-- The settings are saved with the performance, whose file has the copies as
-- they are, with what was changed in them since; what those TGs were before
-- is not in it, so after a load the ones Copies takes away go silent (channel
-- off). Unloading the script leaves the copies: turn Copies to 0 first.

local hooks = require "hooks"
local menu = require "menu"
local synth = require "synth"
local util = require "util"
local perffile = require "perffile"
local performance = require "performance"

local cfg                       -- { ref, copies, detune, width }: below

local was = {}                  -- [tg] = a copy's settings from before (performance.tg_states'),
                                -- or false: not known
local centre = nil              -- the reference's own { tg, detune, pan }
local todo = {}                 -- [tg] = the settings on their way to it (performance.put_tgs)

-- The copies that fit
local function count()
  return math.max(0, math.min(cfg.copies, synth.tg_count() - cfg.ref))
end

-- Every TG of the group, the reference too, from -1 to 1
local function place()
  local n = count()
  if n == 0 then return end
  for i = 0, n do
    local x = 2 * i / n - 1
    synth.set(cfg.ref + i, "detune", math.floor(cfg.detune * x + 0.5))
    synth.set(cfg.ref + i, "pan", 64 + math.floor(cfg.width * x / 2 + 0.5))  -- (held to its range)
  end
end

local function apply()
  local ref, last = cfg.ref, cfg.ref + count()
  if centre and (last == ref or centre.tg ~= ref) then
    synth.set(centre.tg, "detune", centre.detune)
    synth.set(centre.tg, "pan", centre.pan)
    centre = nil
  end
  local put = {}                        -- (and what has not got there yet)
  for tg, state in pairs(todo) do put[tg] = state end
  local function state_of(tg) return put[tg] or performance.tg_states({ tg })[tg] end

  for tg, before in pairs(was) do
    if tg <= ref or tg > last then
      put[tg] = before or util.copy(state_of(tg))
      if not before then put[tg].channel = perffile.check("channel", "off") end
      was[tg] = nil
    end
  end
  if last > ref then
    local state = state_of(ref)
    centre = centre or { tg = ref, detune = state.detune, pan = state.pan }
    for tg = ref + 1, last do
      if was[tg] == nil then was[tg] = state_of(tg) end
      put[tg] = util.copy(state)
    end
  end

  todo = put
  if next(put) then                     -- (in the next main-loop passes; then detuned and panned)
    performance.put_tgs(put, function(ok)
      if ok and todo == put then todo = {} end
      place()
    end)
  end
  place()
end

-- A performance was loaded: its TGs are as its file has them, copies too
local function loaded()
  for tg in pairs(todo) do todo[tg] = nil end   -- (not into this one)
  was, centre = {}, nil
  if count() == 0 then return end
  centre = { tg = cfg.ref, detune = 0, pan = 64 }
  for i = 1, count() do was[cfg.ref + i] = false end
end

-- Saved with the performance: each its default, lowest and highest
cfg = performance.script_settings("spread", {
  ref = { 1, 1, synth.tg_count() }, copies = { 0, 0, synth.tg_count() - 1 },
  detune = { 10, 0, 99 }, width = { 80, 0, 127 },
}, loaded)
loaded()

local function item(name, key, changed, format)
  local min, max = performance.setting_range(cfg, key)
  return menu.value_item {
    name = name, min = min, max = max, format = format,
    get = function() return cfg[key] end,
    set = function(v) cfg[key] = v changed() end,
  }
end

hooks.on("menu.build", function(menus)
  table.insert(menus.main, menu.submenu_item("Spread", {
    item("Ref TG", "ref", apply, function(v) return "TG" .. v end),
    item("Copies", "copies", apply),
    item("Detune", "detune", place),
    item("Width", "width", place),
  }))
end)
