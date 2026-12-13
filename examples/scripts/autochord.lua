-- autochord.lua: one key plays a whole chord. Each note played adds the
-- other notes of the chosen chord above it, on the same channel.
--
-- Menu: Chord (at the end of the main menu): Off, Major, Minor, 7th,
-- Maj7, Min7, Sus4, Power or Octave.
--
-- The chord type is saved with the performance (a performance saved with
-- it off turns it off). The added notes are
-- released with the key that played them, so none hang, even if the
-- chord type changes while keys are held.

local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"

-- The notes added above the root, in semitones
local Chords = {
	{ "Off",    {} },
	{ "Major",  { 4, 7 } },
	{ "Minor",  { 3, 7 } },
	{ "7th",    { 4, 7, 10 } },
	{ "Maj7",   { 4, 7, 11 } },
	{ "Min7",   { 3, 7, 10 } },
	{ "Sus4",   { 5, 7 } },
	{ "Power",  { 7, 12 } },
	{ "Octave", { 12 } },
}

local chord = 1			-- index into Chords
local added = {}		-- [ch * 128 + root] = { the notes added }

hooks.on("midi.note_on", function(ch, note, vel)
	local notes = {}
	for _, step in ipairs(Chords[chord][2]) do
		local n = note + step
		if n <= 127 then
			midi.play(0x90 + ch - 1, n, vel)	-- (a status byte: channels from 0)
			notes[#notes + 1] = n
		end
	end
	added[ch * 128 + note] = notes
end)

hooks.on("midi.note_off", function(ch, note)
	local key = ch * 128 + note
	for _, n in ipairs(added[key] or {}) do midi.play(0x80 + ch - 1, n, 0) end
	added[key] = nil
end)

hooks.on("midi.panic", function() added = {} end)

hooks.on("menu.build", function(menus)
	table.insert(menus.main, menu.value_item {
		name = "Chord", min = 1, max = #Chords,
		get = function() return chord end,
		set = function(v) chord = v end,
		format = function(v) return Chords[v][1] end,
	})
end)

hooks.on("performance.save", function(_, extra)
	if chord > 1 then extra.autochord = Chords[chord][1] end
end)

hooks.on("performance.applied", function(perf)
	local saved = perf.scripts and perf.scripts.autochord
	chord = 1
	for i, c in ipairs(Chords) do
		if c[1] == saved then chord = i end
	end
end)

return {
	unload = function()
		for key, notes in pairs(added) do
			local ch = math.floor(key / 128)
			for _, n in ipairs(notes) do midi.play(0x80 + ch - 1, n, 0) end
		end
	end,
}
