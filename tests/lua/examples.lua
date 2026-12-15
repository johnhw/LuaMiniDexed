-- Test of the example scripts (examples/scripts/*.lua, which qemu/make-sd.sh
-- copies to SD:/examples/). Run with the console command "test examples".
--
-- Each example is loaded as a script, driven as a user would (its menu
-- items through menu.go and menu events, notes through MIDI), checked by
-- the notes TG 1 plays (synth.voice_info), and unloaded: nothing of it may
-- stay, and no handler of it may fail. The hash covers each check's name
-- and whether it passed, so it is the same on any card.

local ffi = require "ffi"
local native = require "native"
local events = require "events"
local hooks = require "hooks"
local scripts = require "scripts"
local synth = require "synth"
local menu = require "menu"
local actions = require "actions"
local patch = require "patch"
local hash = require "tests.hash"

local M = {}

M.Dir = "SD:/examples"

local function wait_ms(ms)
	local t = native.md_clock_us()
	while native.md_clock_us() - t < ms * 1000 do end
end

-- Injects a message on umidi1 and handles it at once
local function inject(...)
	local bytes = { ... }
	local buf = ffi.new("uint8_t[?]", #bytes, bytes)
	assert(native.md_midi_inject("umidi1", buf, #bytes, 0) ~= 0)
	events.drain()
	wait_ms(30)			-- (the engine takes the keys in its next chunk)
end

-- The notes TG 1 has down, in order, as "60 64 67"
local function down()
	local notes, i = {}, 1
	while true do
		local v = synth.voice_info(1, i)
		if not v then break end
		if v.down then notes[#notes + 1] = v.note end
		i = i + 1
	end
	table.sort(notes)
	return table.concat(notes, " ")
end

local function voice_of(note)
	local i = 1
	while true do
		local v = synth.voice_info(1, i)
		if not v then return nil end
		if v.down and v.note == note then return v end
		i = i + 1
	end
end

local function load(name)
	local f = io.open(M.Dir .. "/" .. name .. ".lua", "rb")
	if not f then return nil, "no " .. name .. ".lua" end
	local source = f:read("*a")
	f:close()
	return scripts.load(name, source)
end

-- Whatever of the script is left: its hooks and actions
local function left(name)
	local n = 0
	for _, list in pairs(hooks.list()) do
		for _, who in ipairs(list) do
			if who:sub(1, #name + 1) == name .. ":" then n = n + 1 end
		end
	end
	for _, a in ipairs(actions.list()) do
		if a:match("^knob_") then n = n + 1 end
	end
	return n
end

local function go(path)
	local ok, err = menu.go(path)
	return ok or err
end

function M.run(log)
	local h = hash.new()
	local count, failed = 0, 0
	local function check(name, got, want)
		count = count + 1
		if got ~= want then
			failed = failed + 1
			log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
		end
		h:add(name):add(tostring(got == want))	-- (not the values: TG 1's voice
							-- is the card's performance's)
	end

	-- TG 1 on channel 1, the rest off
	for tg = 1, synth.tg_count() do synth.set(tg, "channel", tg == 1 and 1 or "off") end
	local errors = hooks.errors

	local function each(name, body)
		local ok, err = load(name)
		check(name .. ": loads", ok, true)
		if not ok then log(name .. ": " .. tostring(err)) return end
		local run_ok, run_err = pcall(body)
		check(name .. ": runs", run_ok, true)
		if not run_ok then log(name .. ": " .. tostring(run_err)) end
		menu.event("home")
		check(name .. ": unloads", scripts.unload(name), true)
		check(name .. ": nothing left", left(name), 0)
		check(name .. ": no notes left", down(), "")
		check(name .. ": no handler failed", hooks.errors - errors, 0)
		errors = hooks.errors
	end

	each("transpose", function()
		check("transpose: menu", go("/Transpose"), true)
		menu.event("up") menu.event("up")
		inject(0x90, 60, 100)
		check("transpose: up 2", down(), "62")
		menu.event("down")		-- the note off goes to the note played
		inject(0x80, 60, 0)
		check("transpose: released", down(), "")
	end)

	each("autochord", function()
		check("autochord: menu", go("/Chord"), true)
		menu.event("up")			-- Major
		inject(0x90, 60, 100)
		check("autochord: major", down(), "60 64 67")
		inject(0x80, 60, 0)
		check("autochord: released", down(), "")
	end)

	each("arpeggio", function()
		check("arpeggio: menu", go("/Arpeggio/Mode"), true)
		menu.event("up")			-- Up
		inject(0x90, 60, 100)
		inject(0x90, 64, 100)
		check("arpeggio: first note at once", down(), "60")
		inject(0x80, 60, 0)
		inject(0x80, 64, 0)
		menu.event("down")			-- Off: the note sounding ends
		check("arpeggio: off", down(), "")
	end)

	each("mpe", function()
		synth.set(1, "channel", "omni")
		inject(0x91, 60, 100)			-- channel 2
		inject(0xE1, 0x7F, 0x7F)		-- its bend, full up
		local v = voice_of(60)
		check("mpe: the note bends", v ~= nil and v.pitch > 47 and v.pitch < 48, true)
		inject(0xD1, 127)			-- its pressure
		v = voice_of(60)
		check("mpe: pressure", v ~= nil and v.gain > 1, true)
		inject(0x81, 60, 0)
		synth.set(1, "channel", 1)
	end)

	each("spread", function()
		local t = patch.get(1)
		t.ops[1].wave = "W5"
		patch.set(1, t)
		check("spread: menu", go("/Spread/Copies"), true)
		menu.event("up")			-- one copy: TG 2
		local copy = patch.get(2)
		check("spread: voice copied", copy.name, t.name)
		check("spread: waves copied", copy.ops[1].wave, "W5")
		check("spread: detuned", synth.get(1, "detune") .. " " .. synth.get(2, "detune"), "-10 10")
		check("spread: channel copied", synth.get(2, "channel"), 1)
		synth.set(2, "channel", "off")
	end)

	each("twoknobs", function()
		local names = {}
		for _, a in ipairs(actions.list()) do
			if a:match("^knob_") then names[#names + 1] = a end
		end
		check("twoknobs: actions", table.concat(names, " "), "knob_move knob_value")
	end)

	-- midi.note_on and the like take the channel 1-16
	local midi = require "midi"
	midi.note_on(1, 60, 100)
	wait_ms(30)
	check("note_on", down(), "60")
	midi.note_off(1, 60)
	wait_ms(30)
	check("note_off", down(), "")
	local ok, err = pcall(midi.note_on, 0, 60, 100)
	check("note_on: channel 0", tostring(err):match("channel 0 is not 1%-16") ~= nil, true)

	log(("%d checks, %d failed"):format(count, failed))
	log("hash " .. h:hex())
	return failed == 0
end

return M
