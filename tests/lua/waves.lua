-- Test of the operators' waves in the msfa engine's operator kernel
-- (FmOpKernel::compute_wave; notes/waves.md): the TX81Z's W1-W8
-- the blends and the noise. Run with the console command "test waves".
--
-- In QEMU, as on the Pi, this is the NEON kernel (the host tests,
-- tests/host/waves and tx81z, check the C code, feedback, and the amount's
-- velocity and offset). One block of each wave, as a carrier and
-- modulated, against the shapes computed here; the silent halves exactly
-- silent; a blend at amount 0, and an unknown wave, play the sine; the
-- noise at its level, held, not the sine but the sine at amount 0; a
-- voice with every operator on each wave plays; the "opN.amount" curve
-- target moves the offset, not the voice. Leaves TG 1 as it was.

local ffi = require "ffi"
local N = require "native"
local synth = require "synth"
local hash = require "tests.hash"

local M = {}

local kernel = N.test.md_test_op_kernel
local One = 2 ^ 24              -- a cycle of phase, and full gain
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
  for i = 0, Block - 1 do               -- a modulator: 0.3 cycles, 3 times a block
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

  local Tolerance = 2e-4                -- the NEON kernel's polynomial sine (about 4e-5)
  for w = 0, 7 do
    local name = "W" .. (w + 1)
    kernel(w, 0, 0, 0, nil, 0, One / Block, One, out)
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
    kernel(w, 0, 0, 0, input, 0, One / Block, One / 2, out)
    check(error_of(w, true, 0.5) < Tolerance, name .. ": modulated, at half gain")
  end

  -- the blends: sin p + x sin 2p (even), + x sin 3p (odd), + x sin 2p +
  -- x^2 sin 3p (rich), scaled to peak 1 (the peak found here)
  local function blend(w, x, t)
    local p = 2 * math.pi * t
    if w == 8 then return math.sin(p) + x * math.sin(2 * p)
    elseif w == 9 then return math.sin(p) + x * math.sin(3 * p) end
    return math.sin(p) + x * math.sin(2 * p) + x * x * math.sin(3 * p)
  end
  for w = 8, 10 do
    for _, amount in ipairs { 1, 50, 99 } do
      local x, peak = amount / 99, 0
      for i = 0, 8191 do peak = math.max(peak, math.abs(blend(w, x, i / 8192))) end
      local name = ("%s %d"):format(({ "even", "odd", "rich" })[w - 7], amount)
      for _, modulated in ipairs { false, true } do
        kernel(w, amount, 0, 0, modulated and input or nil, 0, One / Block, One, out)
        local worst = 0
        for i = 0, Block - 1 do
          local t = i / Block + (modulated and input[i] / One or 0)
          worst = math.max(worst, math.abs(out[i] / One - blend(w, x, t) / peak))
        end
        check(worst < Tolerance, name .. (modulated and ": modulated" or ": a cycle, as a carrier"))
      end
    end
  end

  -- a blend or the noise at amount 0, and waves no one has: the sine, the
  -- same samples
  local sine = ffi.new("int32_t[?]", Block)
  kernel(0, 0, 0, 0, input, 12345, One / Block, One, sine)
  for _, w in ipairs { { 8, 0 }, { 10, 0 }, { 11, 0 }, { 12, 50 }, { 16, 0 }, { 64, 0 }, { 127, 0 }, { 300, 0 } } do
    kernel(w[1], w[2], 0, 0, input, 12345, One / Block, One, out)
    local same = true
    for i = 0, Block - 1 do
      if out[i] ~= sine[i] then same = false end
    end
    check(same, ("wave %d at %d: the sine"):format(w[1], w[2]))
  end

  -- the noise (11): a band around the sine, at the sine's level (RMS
  -- 0.707) whatever the width, its peaks held to 2.2 times the sine's,
  -- and steady: x^2 without a line at twice the frequency (one noise
  -- times the sine would be gated by it: 1)
  for _, width in ipairs { 0, 50, 99 } do
    local sum, peak, n, differs, re, im = 0, 0, 0, false, 0, 0
    local freq = One / 16               -- (a narrow band changes slowly: 400 blocks
    for b = 0, 399 do           -- are about 100 of its turns at width 0)
      kernel(11, 99, width, 0, nil, 0, freq, One, out)
      for i = 0, Block - 1 do
        local y = out[i] / One
        sum, n, peak = sum + y * y, n + 1, math.max(peak, math.abs(y))
        local a = 2 * math.pi * i / 8   -- (twice the frequency, 1/16)
        re, im = re + y * y * math.cos(a), im + y * y * math.sin(a)
      end
      if b == 0 then
        kernel(0, 0, 0, 0, nil, 0, freq, One, sine)
        for i = 0, Block - 1 do
          if out[i] ~= sine[i] then differs = true end
        end
      end
    end
    local rms = math.sqrt(sum / n)
    local ok = math.abs(rms / math.sqrt(0.5) - 1) < 0.2
    if not ok then log(("noise width %d: RMS %.3f"):format(width, rms)) end
    check(ok, ("noise width %d: its level"):format(width))
    check(peak <= 2.2, ("noise width %d: its peaks held"):format(width))
    local buzz = 2 * math.sqrt(re * re + im * im) / sum
    if width > 0 then
      -- (gated, it would be about 1; steady, chance alone gives a
      -- few hundredths from these ~1500 values at width 50)
      if buzz >= 0.15 then log(("noise width %d: buzz %.3f"):format(width, buzz)) end
      check(buzz < 0.15, ("noise width %d: steady, no buzz"):format(width))
    end
    check(differs, ("noise width %d: not the sine"):format(width))
  end

  -- a voice with every operator on each wave plays
  local saved = ffi.new("uint8_t[156]")
  N.md_tg_voice_get(1, saved)
  local ext = ffi.new("uint8_t[9]")
  for w = 0, 11 do
    ext[0], ext[1], ext[2] = w, w >= 8 and 70 or 0, w == 11 and 50 or 0
    for op = 1, 6 do N.md_tg_op_ext_set(1, op, ext) end
    N.md_tg_control(1, 3, 0)    -- panic
    N.md_tg_keydown(1, 60, 100)
    wait_ms(30)
    local sounding = false
    for i = 1, N.md_tg_voices(1) do
      local v = synth.voice_info(1, i)
      if v and v.note == 60 and v.sounding then sounding = true end
    end
    N.md_tg_keyup(1, 60)
    N.md_tg_control(1, 3, 0)
    check(sounding, ("every operator wave %d: a note plays"):format(w))
  end
  synth.voice_load(1, saved)

  -- the amount's modulation: a curve target moving the TG's offset (what
  -- modmatrix routes to), and back to 0 when it stops; the voice's own
  -- amount unchanged
  local curves = require "curves"
  ext[0], ext[1], ext[2] = 8, 40, 0
  N.md_tg_op_ext_set(1, 3, ext)
  local id = curves.Targets["op3.amount"]
  check(id ~= nil and curves.TargetInfo[id].per_tg and curves.TargetInfo[id].min == -99
        and curves.TargetInfo[id].max == 99, "op3.amount: a curve target, -99 to 99")
  local slot = curves.claim("test")
  local times, values = ffi.new("float[1]", 0), ffi.new("float[1]", 30)
  N.md_curve_start(slot, id, 1, 0, 0, 0, 1, times, values)
  wait_ms(30)
  check(N.md_curve_target(id, 1, 0, 1) == 30 and N.md_curve_target(id, 1, 0, 0) == 0,
        "the curve sets the offset (its setting: 0)")
  check(synth.voice_get(1, "op3.p1") == 40, "the voice's amount unchanged")
  curves.stop(slot)
  check(N.md_curve_target(id, 1, 0, 1) == 0, "stopped: the offset 0 again")
  curves.release("test")
  synth.amount_offset(1, 3, -20)
  check(N.md_curve_target(id, 1, 0, 1) == -20, "synth.amount_offset sets it")
  synth.voice_load(1, saved)
  check(N.md_curve_target(id, 1, 0, 1) == 0, "a voice load: 0 again")

  log("hash " .. h:hex())
  return failed == 0
end

return M
