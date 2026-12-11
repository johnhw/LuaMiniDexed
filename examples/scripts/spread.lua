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
-- loads. Change the reference TG's voice, then touch any Spread item to
-- copy it again.

local ffi = require "ffi"
local hooks = require "hooks"
local menu = require "menu"
local native = require "native"
local synth = require "synth"

local P = synth.P
local voice = ffi.new("uint8_t[156]")

local cfg = { ref = 0, copies = 0, detune = 10, width = 80 }

-- The settings copied with the voice
local Copied = { P.Volume, P.Cutoff, P.Resonance, P.MIDIChannel, P.ReverbSend,
		 P.PitchBendRange, P.PortamentoTime, P.MonoMode }

local function tg_count() return native.md_tg_count() end

local function apply()
	local ref = cfg.ref
	local n = math.min(cfg.copies, tg_count() - 1 - ref)	-- the copies that fit
	if n <= 0 then return end

	native.md_tg_voice(ref, voice)
	for i = 1, n do
		local tg = ref + i
		synth.md_voice_load(tg, voice)
		for _, p in ipairs(Copied) do
			synth.md_tg_set(tg, p, synth.md_tg_get(ref, p))
		end
	end

	-- Every TG of the group, the reference too, from -1 to 1
	for i = 0, n do
		local x = 2 * i / n - 1
		synth.md_master_tune(ref + i, math.floor(cfg.detune * x + 0.5))
		local pan = 64 + math.floor(cfg.width * x / 2 + 0.5)
		synth.md_pan(ref + i, math.max(0, math.min(127, pan)))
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
	table.insert(menus.main, menu.submenu_item("Spread", {
		item("Ref TG", "ref", 0, tg_count() - 1, function(v) return "TG" .. (v + 1) end),
		item("Copies", "copies", 0, tg_count() - 1),
		item("Detune", "detune", 0, 99),
		item("Width", "width", 0, 127),
	}))
end)

hooks.on("performance.save", function(_, extra)
	if cfg.copies > 0 then extra.spread = cfg end
end)

hooks.on("performance.applied", function(perf)
	local saved = perf.scripts and perf.scripts.spread
	if type(saved) == "table" then
		for k in pairs(cfg) do
			if type(saved[k]) == "number" then cfg[k] = saved[k] end
		end
		apply()
	end
end)
