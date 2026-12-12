-- Test of routing by device (midi.tg_device, lua/midi.lua). Run with the
-- console command "test routing".
--
-- Notes come in on umidi1 (md_midi_inject); TG 0 plays them or not as its
-- devices say (md_test_tg_applied: the key downs applied). Messages played
-- by scripts and the panic CCs reach it whatever its devices. Leaves TG 0
-- taking any device, silent.

local ffi = require "ffi"
local bit = require "bit"
local N = require "native"
local events = require "events"
local synth = require "synth"
local midi = require "midi"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
	local t = N.md_clock_us()
	while N.md_clock_us() - t < ms * 1000 do end
end

local function inject(...)
	local bytes = { ... }
	local buf = ffi.new("uint8_t[?]", #bytes, bytes)
	assert(N.md_midi_inject("umidi1", buf, #bytes, 0) ~= 0)
	events.drain()
	wait_ms(10)
end

local applied = ffi.new("uint32_t[64]")
-- The number of events TG 0 has applied so far
local function count() return N.md_test_tg_applied(0, applied, 0) end
-- Whether TG 0 applied a key down of note since count was "since"
local function played(since, note)
	local total = N.md_test_tg_applied(0, applied, 64)
	local n = math.min(total, 32)
	for i = 0, n - 1 do
		if total - n + i >= since then
			local e = applied[2 * i]
			if bit.rshift(e, 16) == 0 and bit.band(bit.rshift(e, 8), 127) == note then
				return true
			end
		end
	end
	return false
end

function M.run(log)
	local h = hash.new()
	local failed = 0
	local function check(cond, what)
		h:add(what .. (cond and " ok" or " FAILED"))
		if not cond then
			failed = failed + 1
			log("FAILED " .. what)
		end
	end

	local ch = synth.channel(0)
	if ch == 16 then ch = 0 end		-- omni
	if ch > 16 then
		h:add("TG 0 has no channel")
		log("hash " .. h:hex())
		return true
	end
	local on, off = 0x90 + ch, 0x80 + ch

	local function try(note)
		local since = count()
		inject(on, note, 100)
		inject(off, note, 0)
		return played(since, note)
	end

	check(midi.tg_device_text(0) == "", "any at first")
	check(try(60), "any: plays from umidi1")
	midi.tg_device(0, "umidi1")
	check(midi.tg_device_text(0) == "umidi1", "set")
	check(try(61), "umidi1: plays from umidi1")
	midi.tg_device(0, "ttyS1, umidi9")
	check(not try(62), "others: not from umidi1")
	local since = count()
	midi.play(on, 63, 100)
	wait_ms(10)
	check(played(since, 63), "a script's notes still play")
	midi.play(off, 63, 0)
	midi.play(on, 64, 100)		-- held
	wait_ms(10)
	local _, down = synth.voice_count(0)
	inject(0xB0 + ch, 120, 0)	-- all sound off, from umidi1
	local _, after = synth.voice_count(0)
	if not (down >= 1 and after == 0) then log(("held %d, after the panic %d"):format(down, after)) end
	check(down >= 1 and after == 0, "a panic CC still reaches it")
	midi.tg_device(0, "ttyS1,umidi1")
	check(try(65), "a list with umidi1")
	midi.tg_device(0, "")
	check(midi.tg_device_text(0) == "" and try(66), "any again")

	N.md_tg_control(0, midi.Control.panic, 0)
	log(("%d failed checks"):format(failed))
	log("hash " .. h:hex())
	return failed == 0
end

return M
