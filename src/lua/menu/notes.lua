-- menu/notes.lua: the menus' note limits, note shift and note filter of a
-- TG (H.notes), and setting the limits from a key played.

local M = {}

-- Adds the handlers to H; E: the menu engine (menu.lua)
function M.install(H, E)
	local hooks = require "hooks"
	local channels = require "channels"
	local Omni, Disabled = channels.Omni, channels.Disabled
	local Update, UpdateParameter, Select = "update", "update_parameter", "select"
	local Back, StepDown, StepUp = "back", "down", "up"
	local PressAndStepDown, PressAndStepUp = "press_down", "press_up"
	local s, S, F = E.s, E.S, E.F
	local display, item_name, stack_tg, tg_shortcut, edit = E.display, E.item_name, E.stack_tg, E.tg_shortcut, E.edit
	local function handle(event) return E.handle(event) end
	local function flush() return E.flush() end
	-- Note limits and the note filter:
	-- [param] = { the TG state's key, the performance file's path (the
	-- range: lua/perf.lua), the format }
	local TGRows = require("perf").by_path
	local NoteItems = {
		low = { "note_low", "note_low", F.note }, high = { "note_high", "note_high", F.note },
		shift = { "note_shift", "note_shift", F.signed },
		filter = { "note_every", "note_filter.every", F.every },
		filter_pos = { "note_offset", "note_filter.offset" },
	}

	-- Note limits from a key: Select on Low, High or Split waits for the next
	-- note on (from any device or channel, and not played), while the menu
	-- stays on that item. Split: the TG plays from that key up, and the other
	-- TGs on its channel that played it stop just below.
	local learning		-- { tg, param, parent, item }, while waiting
	local function set_limits(tg, low, high)
		local st = S.tg_state(tg)
		S.md_note_limits(tg, low or st.note_low, high or st.note_high, st.note_shift)
	end

	local function learn_key(_, key, velocity)
		local l = learning
		if not l or velocity == 0 then return end
		learning = nil
		hooks.off("midi.note_on", learn_key)
		if s.parent ~= l.parent or s.item ~= l.item or stack_tg(2) ~= l.tg then
			return			-- the menu moved on: the note plays
		end
		local tg = l.tg
		local st = S.tg_state(tg)
		if l.param == "low" then
			set_limits(tg, key, math.max(key, st.note_high))
		elseif l.param == "high" then
			set_limits(tg, math.min(key, st.note_low), key)
		else
			set_limits(tg, key, math.max(key, st.note_high))
			local ch = S.channel(tg)
			for t = 0, s.tgs - 1 do
				local o = S.tg_state(t)
				local och = S.channel(t)
				if t ~= tg and (och == ch or och == Omni or ch == Omni) and och ~= Disabled
				   and o.note_low < key and o.note_high >= key then
					set_limits(t, o.note_low, key - 1)
				end
			end
		end
		handle(Update)
		flush()
		return true		-- used: not played
	end

	function H.notes(event)
		local tg = stack_tg(2)
		if s.parameter == "split" then
			if event == Select then
				if learning then
					learning = nil
					hooks.off("midi.note_on", learn_key)
				else
					learning = { tg = tg, param = "split", parent = s.parent, item = s.item }
					hooks.on("midi.note_on", learn_key, { order = -1000 })
				end
			elseif event == PressAndStepDown or event == PressAndStepUp then
				tg_shortcut(event)
				return
			elseif event ~= Update and event ~= UpdateParameter then
				return
			end
			local st = S.tg_state(tg)
			display("TG" .. (tg + 1), item_name(),
				learning and "Play a key" or F.note(st.note_low) .. ".." .. F.note(st.note_high),
				false, false)
			return
		end
		if event == Select and (s.parameter == "low" or s.parameter == "high") then
			if learning then
				learning = nil
				hooks.off("midi.note_on", learn_key)
			else
				learning = { tg = tg, param = s.parameter, parent = s.parent, item = s.item }
				hooks.on("midi.note_on", learn_key, { order = -1000 })
			end
			event = Update
		elseif learning and learning.param == s.parameter and (event == StepDown or event == StepUp) then
			learning = nil
			hooks.off("midi.note_on", learn_key)
		end
		local n = NoteItems[s.parameter]
		local st = S.tg_state(tg)
		local row = TGRows[n[2]]
		local p = { min = row.min, max = row.max, step = 1 }
		if n[1] == "note_offset" then p.max = st.note_every - 1 end
		local value = edit(event, p, st[n[1]], function(v)
			local t = { note_low = st.note_low, note_high = st.note_high,
				    note_shift = st.note_shift, note_every = st.note_every,
				    note_offset = st.note_offset }
			t[n[1]] = v
			if n[1]:match("^note_[lhs]") then
				S.md_note_limits(tg, t.note_low, t.note_high, t.note_shift)
			else
				S.note_filter(tg, t.note_every, t.note_offset)
			end
		end, tg_shortcut)
		if not value then return end
		value = st[n[1]]
		if learning and learning.param == s.parameter and learning.tg == tg then
			display("TG" .. (tg + 1), item_name(), "Play a key", false, false)
			return
		end
		display("TG" .. (tg + 1), item_name(), n[3] and n[3](value) or tostring(value),
			value > p.min, value < p.max)
	end
end

return M
