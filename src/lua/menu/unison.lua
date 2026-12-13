-- menu/unison.lua: the menus' unison (H.unison): a TG and the next ones
-- play its voice, detuned and spread.

local M = {}
M.Voices = 8		-- the most TGs one unison takes

-- Adds the handlers to H; E: the menu engine (menu.lua)
function M.install(H, E)
	local ffi = require "ffi"
	local N = require "native"
	local TGRows = require("perf").by_path
	local Update, UpdateParameter, Select = "update", "update_parameter", "select"
	local Back, StepDown, StepUp = "back", "down", "up"
	local PressAndStepDown, PressAndStepUp = "press_down", "press_up"
	local s, S, F = E.s, E.S, E.F
	local display, item_name, stack_tg, tg_shortcut, edit = E.display, E.item_name, E.stack_tg, E.tg_shortcut, E.edit
	local function handle(event) return E.handle(event) end
	local function flush() return E.flush() end
	-- Unison: the TG and the next ones (voices in all) play its voice, each
	-- detuned and panned a step further apart. [param] = { key, min, max }:
	-- the detune and spread go to the TG settings' most (lua/perf.lua)
	local UnisonItems = {
		voices = { "voices", 1 }, detune = { "detune", 0, TGRows.detune.max },
		spread = { "spread", 0, TGRows.pan.max },
	}
	local unison_voice = ffi.new("uint8_t[156]")
	-- What the other TGs copy of the first
	local UnisonCopy = { "volume", "cutoff", "resonance", "channel", "reverb_send",
			     "pitch_bend.range", "pitch_bend.step", "portamento.mode",
			     "portamento.glissando", "portamento.time", "mono" }

	local function apply_unison(tg)
		local u = s.unison[tg]
		local n = math.min(u.voices, s.tgs - tg + 1)
		N.md_tg_voice(tg, unison_voice)
		local st = S.tg_state(tg)
		for i = 0, n - 1 do
			local t = tg + i
			if i > 0 then
				S.set(t, "bank", st.bank)
				S.set(t, "program", st.program)
				S.md_voice_load(t, unison_voice)
				for _, param in ipairs(UnisonCopy) do
					S.set(t, param, S.get(tg, param))
				end
			end
			-- -1 .. 1 across the voices
			local x = n > 1 and 2 * i / (n - 1) - 1 or 0
			S.set(t, "detune", math.floor(u.detune * x + 0.5))
			local pan = 64 + math.floor(u.spread * x / 2 + 0.5)
			S.set(t, "pan", math.max(0, math.min(127, pan)))
		end
		flush()			-- one redraw, not one a parameter
	end

	function H.unison(event)
		local tg = stack_tg(2)
		local u = s.unison[tg] or { voices = 1, detune = 0, spread = 0 }
		s.unison[tg] = u
		local n = UnisonItems[s.parameter]
		local p = { min = n[2], max = n[3] or math.min(M.Voices, s.tgs - tg + 1), step = 1 }
		local value = edit(event, p, u[n[1]], function(v)
			u[n[1]] = v
			apply_unison(tg)
		end, tg_shortcut)
		if not value then return end
		display("TG" .. tg, item_name(), tostring(u[n[1]]), value > p.min, value < p.max)
	end
end

return M
