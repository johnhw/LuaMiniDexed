-- Test of fewer voices while playing (md_voices: cpuguard.lua's, the
-- adapter's SetVoices). Run with the console command "test voiceguard".
--
-- TG 0 plays 6 notes and releases 3 of them, then the voices go down to
-- 4: the 3 held notes stay, with the loudest released one; the others stop
-- (fading over a block). Then down to 2 of the held, and a new note still
-- plays. Back to the voices there were. Leaves TG 0 silent.

local N = require "native"
local synth = require "synth"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
	local t = N.md_clock_us()
	while N.md_clock_us() - t < ms * 1000 do end
end

-- TG 0's notes playing: { [note] = "down" or "released" }, and how many
local function playing()
	local out, n = {}, 0
	for i = 0, N.md_voices(0) - 1 do
		local v = synth.voice_info(0, i)
		if v and v.note >= 0 and v.sounding then
			out[v.note] = v.down and "down" or "released"
			n = n + 1
		end
	end
	return out, n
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

	local full = N.md_voices(0)
	if full < 8 then
		h:add("too few voices")
		log("hash " .. h:hex())
		return true
	end
	N.md_tg_control(0, 3, 0)		-- panic
	wait_ms(10)
	for note = 60, 65 do N.md_keydown(0, note, 100) end
	wait_ms(20)
	for note = 60, 62 do N.md_keyup(0, note) end	-- released, in their tails
	wait_ms(20)
	local p, n = playing()
	check(n == 6, "6 notes")

	check(N.md_voices(4) == 4, "4 voices")
	wait_ms(20)
	p, n = playing()
	check(n == 4 and p[63] == "down" and p[64] == "down" and p[65] == "down", "the held notes kept")
	local released = 0
	for note = 60, 62 do if p[note] then released = released + 1 end end
	check(released == 1, "one released note kept")

	N.md_voices(2)
	wait_ms(20)
	p, n = playing()
	check(n == 2, "2 voices: 2 notes")
	local held = 0
	for note = 63, 65 do if p[note] == "down" then held = held + 1 end end
	check(held == 2, "2 of the held notes kept")

	N.md_keydown(0, 70, 100)
	wait_ms(20)
	p = playing()
	check(p[70] == "down", "a new note plays")

	check(N.md_voices(full) == full, "back to " .. full .. " voices")
	N.md_keydown(0, 72, 100)
	wait_ms(20)
	p, n = playing()
	check(p[72] == "down" and n >= 3, "more voices again")

	N.md_tg_control(0, 3, 0)
	log(("%d failed checks"):format(failed))
	log("hash " .. h:hex())
	return failed == 0
end

return M
