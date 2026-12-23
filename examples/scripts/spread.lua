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
-- The settings are saved with the performance, and applied again when it
-- loads (one saved without them: no copies). Change the reference TG's
-- voice, then touch any Spread item to copy it again.

local hooks = require "hooks"
local menu = require "menu"
local patch = require "patch"
local synth = require "synth"
local perffile = require "perffile"
local performance = require "performance"

local cfg                       -- { ref, copies, detune, width }: below

-- The TG settings each copy keeps its own of: the voice (patch.set copies
-- it), and the spread itself. Every other setting is copied.
local Own = { bank = true, voice = true, voice_data = true, ops = true, ops_on = true,
        detune = true, pan = true }

local function apply()
  local ref = cfg.ref
  local n = math.min(cfg.copies, synth.tg_count() - ref)        -- the copies that fit
  if n <= 0 then return end

  local voice = patch.get(ref)          -- (with its operators' waves)
  for i = 1, n do
    local tg = ref + i
    patch.set(tg, voice)
    for _, row in ipairs(perffile.tg_schema) do
      if not Own[row[1]] then synth.set(tg, row[1], synth.get(ref, row[1])) end
    end
  end

  -- Every TG of the group, the reference too, from -1 to 1
  for i = 0, n do
    local x = 2 * i / n - 1
    synth.set(ref + i, "detune", math.floor(cfg.detune * x + 0.5))
    synth.set(ref + i, "pan", 64 + math.floor(cfg.width * x / 2 + 0.5))  -- (held to its range)
  end
end

-- Saved with the performance: each its default, lowest and highest
cfg = performance.script_settings("spread", {
  ref = { 1, 1, synth.tg_count() }, copies = { 0, 0, synth.tg_count() - 1 },
  detune = { 10, 0, 99 }, width = { 80, 0, 127 },
}, apply)

local function item(name, key, format)
  local min, max = performance.setting_range(cfg, key)
  return menu.value_item {
    name = name, min = min, max = max, format = format,
    get = function() return cfg[key] end,
    set = function(v) cfg[key] = v apply() end,
  }
end

hooks.on("menu.build", function(menus)
  table.insert(menus.main, menu.submenu_item("Spread", {
    item("Ref TG", "ref", function(v) return "TG" .. v end),
    item("Copies", "copies"),
    item("Detune", "detune"),
    item("Width", "width"),
  }))
end)
