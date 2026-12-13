-- menu/text.lua: the menus' text entry (H.text): a new performance's name,
-- or a TG's voice name. Each detent steps the character at the cursor;
-- with the button pressed, it moves the cursor.

local M = {}

-- Adds the handlers to H; E: the menu engine (menu.lua)
function M.install(H, E)
	local perfs = require "performance"
	local start_timer, voice_name = E.start_timer, E.voice_name
	local Update, UpdateParameter, Select = "update", "update_parameter", "select"
	local Back, StepDown, StepUp = "back", "down", "up"
	local PressAndStepDown, PressAndStepUp = "press_down", "press_up"
	local s, S, F = E.s, E.S, E.F
	local display, item_name, stack_tg, tg_shortcut, edit = E.display, E.item_name, E.stack_tg, E.tg_shortcut, E.edit
	local function handle(event) return E.handle(event) end
	local function flush() return E.flush() end
	-- Text entry: a new performance's name or the voice name
	local PerfNameInvalid = { [92] = true, [47] = true, [58] = true, [42] = true,
				  [63] = true, [34] = true, [60] = true, [62] = true, [124] = true }
	local VoiceNameInvalid = { [127] = true }

	-- The two texts: for each, the characters it may not have, its length,
	-- its title (left, right), and the text to start from
	local TextKinds = {
		performance_name = {	-- a new performance's name
			invalid = PerfNameInvalid, size = 14,
			title = function() return "Performance Name", "" end,
			initial = function() return perfs.new_name() end,
		},
		voice_name = {		-- the voice name of the TG two menus up
			invalid = VoiceNameInvalid, size = require("voices").NameSize,
			title = function(tg) return "Name", "TG" .. (tg + 1) end,
			initial = function(tg) return voice_name(tg) end,
		},
	}

	-- The next printable character up or down that the text may have; one
	-- outside them (a voice name may have any byte) goes to the nearest end
	local function step_char(char, up, invalid)
		if char < 32 then return 32 end
		if char > 126 then return 126 end
		if not up then
			if char > 32 then
				repeat char = char - 1 until not invalid[char] or char == 32
			end
		elseif char < 126 then
			repeat char = char + 1 until not invalid[char] or char == 126
		end
		return char
	end

	function H.text(event)
		local kind = TextKinds[s.parameter]
		if not kind then return end
		local tg = s.parameter == "voice_name" and stack_tg(2) or 0

		local position = s.input_position
		local function char_at(i) return s.input_text:byte(i + 1) or 0 end
		local char = char_at(position)

		if event == Update then
			s.input_text = (kind.initial(tg) .. (" "):rep(kind.size)):sub(1, kind.size)
			s.input_position, position = 0, 0
			char = char_at(0)
		elseif event == StepDown or event == StepUp then
			char = step_char(char, event == StepUp, kind.invalid)
		elseif event == Select then
			if s.parameter == "performance_name" then
				local ok = perfs.save_new(s.input_text)
				display("", "New Performance", ok and "Completed" or "Error", false, false)
				start_timer(function() handle(Back) end)
				return
			end
			-- the voice name: shown again
		elseif event == PressAndStepDown or event == PressAndStepUp then
			if event == PressAndStepDown then
				position = math.max(position - 1, 0)
			else
				position = math.min(position + 1, kind.size - 1)
			end
			s.input_position = position
			char = char_at(position)
		else
			return
		end

		local text = s.input_text
		text = text:sub(1, position) .. string.char(char) .. text:sub(position + 2)
		s.input_text = text

		-- the voice name is written when a character changes, not when viewed
		if s.parameter == "voice_name" and (event == StepDown or event == StepUp) then
			S.md_voice_name_set(tg, text)
		end

		-- cursor on and moved to the character: ESC [?25h ESC [2;<column>H
		local cursor = "\27[?25h\27[2;" .. (position + 2) .. "H"
		local left, right = kind.title(tg)
		display(right, left, text .. " " .. cursor, false, false)
	end
end

return M
