-- Test of the TX81Z's waves W1-W8 in the msfa engine's operator kernel
-- (FmOpKernel::compute_wave; notes/waveforms-plan.md). Run with the
-- console command "test waves".
--
-- In QEMU, as on the Pi, this is the NEON kernel (the host test,
-- tests/host/waves, checks the C code and feedback). One block of each
-- wave, as a carrier and modulated, against the shapes computed here;
-- the silent halves exactly silent; waves past W8 play the sine; and a
-- voice with every operator on each wave plays. Leaves TG 1 as it was.

local ffi = require "ffi"
local N = require "native"
local synth = require "synth"
local hash = require "tests.hash"

local M = {}

local kernel = N.test.md_test_op_kernel
local One = 2 ^ 24		-- a cycle of phase, and full gain
local Block = 64

-- Wave w (0-7: W1-W8) at t (in cycles), peak 1: the sine with the
-- second half silent (W3-W8), at twice the rate (W5-W8), its absolute
-- value (W7, W8), squared with the sign kept (W2, W4, W6, W8)
local function shape(w, t)
	t = t % 1
	if w >= 2 and t >= 0.5 then return 0 end
	if w >= 4 then t = (2 * t) % 1 end
	local y = math.sin(2 * math.pi * t)
	if w >= 6 then y = math.abs(y) end
	if w % 2 == 1 then y = y * math.abs(y) end
	return y
end

local function wait_ms(ms)
	local t = N.md_clock_us()
	while N.md_clock_us() - t < ms * 1000 do end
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

	local out = ffi.new("int32_t[?]", Block)
	local input = ffi.new("int32_t[?]", Block)
	for i = 0, Block - 1 do		-- a modulator: 0.3 cycles, 3 times a block
		input[i] = math.floor(0.3 * One * math.sin(2 * math.pi * 3 * i / Block))
	end
	-- the block's largest difference from the shape (in full scale)
	local function error_of(w, modulated, gain)
		local worst = 0
		for i = 0, Block - 1 do
			local t = i / Block + (modulated and input[i] / One or 0)
			worst = math.max(worst, math.abs(out[i] / One - gain * shape(w, t)))
		end
		return worst
	end

	local Tolerance = 2e-4		-- the NEON kernel's polynomial sine (about 4e-5)
	for w = 0, 7 do
		local name = "W" .. (w + 1)
		kernel(w, nil, 0, One / Block, One, out)
		check(error_of(w, false, 1) < Tolerance, name .. ": a cycle, as a carrier")
		local peak = 0
		for i = 0, Block - 1 do peak = math.max(peak, math.abs(out[i])) end
		check(math.abs(peak / One - 1) < Tolerance, name .. ": peaks at the sine's level")
		if w >= 2 then
			local silent = true
			for i = Block / 2, Block - 1 do
				if out[i] ~= 0 then silent = false end
			end
			check(silent, name .. ": the second half silent")
		end
		kernel(w, input, 0, One / Block, One / 2, out)
		check(error_of(w, true, 0.5) < Tolerance, name .. ": modulated, at half gain")
	end

	-- past W8 (blends and tables, not done yet): the sine, the same samples
	local sine = ffi.new("int32_t[?]", Block)
	kernel(0, input, 12345, One / Block, One, sine)
	for _, w in ipairs { 8, 16, 64, 127, 300 } do
		kernel(w, input, 12345, One / Block, One, out)
		local same = true
		for i = 0, Block - 1 do
			if out[i] ~= sine[i] then same = false end
		end
		check(same, ("wave %d: the sine"):format(w))
	end

	-- a voice with every operator on each wave plays
	local saved = ffi.new("uint8_t[156]")
	N.md_tg_voice(1, saved)
	local ext = ffi.new("uint8_t[9]")
	for w = 0, 7 do
		ext[0] = w
		for op = 1, 6 do N.md_op_ext(1, op, ext) end
		N.md_tg_control(1, 3, 0)	-- panic
		N.md_keydown(1, 60, 100)
		wait_ms(30)
		local sounding = false
		for i = 1, N.md_voices(0) do
			local v = synth.voice_info(1, i)
			if v and v.note == 60 and v.sounding then sounding = true end
		end
		N.md_keyup(1, 60)
		N.md_tg_control(1, 3, 0)
		check(sounding, ("every operator W%d: a note plays"):format(w + 1))
	end
	synth.voice_load(1, saved)

	log("hash " .. h:hex())
	return failed == 0
end

return M
