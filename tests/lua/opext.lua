-- Test of the operators' extension past the DX7 voice (md_tg_op_ext_set: the
-- wave and the TX81Z features of notes/waves.md). Run with the
-- console command "test opext".
--
-- The engine keeps 13 bytes per operator, each held to its range; a DX7
-- voice load sets them to 0; a note plays whatever they hold (tests/lua/
-- waves.lua tests what the waves sound like). Leaves TG 1 as it was,
-- silent.

local ffi = require "ffi"
local N = require "native"
local synth = require "synth"
local hash = require "tests.hash"

local M = {}

local Size = 13
local Max = { [0] = 127, 99, 99, 7, 2, 63, 15, 7, 3, 16, 7, 3, 1 }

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

  local ext = ffi.new("uint8_t[?]", Size)
  local function get(tg, op)
    ffi.fill(ext, Size, 0xAA)
    N.md_tg_op_ext_get(tg, op, ext)
    local t = {}
    for i = 0, Size - 1 do t[i] = ext[i] end
    return t
  end
  local function set(tg, op, bytes)
    for i = 0, Size - 1 do ext[i] = bytes[i] or 0 end
    N.md_tg_op_ext_set(tg, op, ext)
  end
  local function all(tg, value)
    for op = 1, 6 do
      local t = get(tg, op)
      for i = 0, Size - 1 do
        if t[i] ~= value then return false end
      end
    end
    return true
  end
  local function plays(what)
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
    check(sounding, what .. ": a note plays")
  end

  -- the ranges
  local agree = true
  for i = 0, Size - 1 do
    if N.md_op_ext_max(i) ~= Max[i] then agree = false end
  end
  check(agree, "md_op_ext_max: the ranges")
  check(N.md_op_ext_max(Size) == 0, "md_op_ext_max: no field past them")

  local saved = ffi.new("uint8_t[156]")
  N.md_tg_voice_get(1, saved)
  synth.voice_load(1, saved)
  check(all(1, 0), "a voice loaded: every operator's extension is 0")

  -- each byte kept, OP1 and OP6 apart
  set(1, 1, { [0] = 5, 40, 8, 7, 1, 12, 3, 0, 2 })
  set(1, 6, { [0] = 64, 99, 16, 0, 2, 63, 15, 7, 3 })
  local one, six = get(1, 1), get(1, 6)
  check(one[0] == 5 and one[1] == 40 and one[2] == 8 and one[3] == 7 and one[4] == 1
        and one[5] == 12 and one[6] == 3 and one[7] == 0 and one[8] == 2, "OP1: kept")
  check(six[0] == 64 and six[1] == 99 and six[4] == 2 and six[5] == 63 and six[8] == 3, "OP6: kept")
  check(get(1, 3)[0] == 0, "OP3: untouched")
  plays("OP1 and OP6 extended")

  -- each byte held to its range
  set(1, 2, { [0] = 200, 200, 200, 200, 200, 200, 200, 200, 200, 200, 200, 200, 200 })
  local two = get(1, 2)
  local held = true
  for i = 0, Size - 1 do if two[i] ~= Max[i] then held = false end end
  check(held, "OP2 of 200s: each byte at its largest")
  plays("every byte at its largest")

  -- the amount offset, at its ends and past them
  for _, x in ipairs { 99, -99, 1000, -1000 } do N.md_tg_op_amount_offset(1, 1, x) end
  plays("amount offsets")
  N.md_tg_op_amount_offset(1, 1, 0)

  -- no such operator or TG: nothing happens
  set(1, 0, { [0] = 3 })
  set(1, 7, { [0] = 3 })
  check(get(1, 0)[0] == 0 and get(1, 7)[0] == 0, "operators 0 and 7: none")
  local beyond = N.md_tg_count() + 1
  set(beyond, 1, { [0] = 3 })
  check(get(beyond, 1)[0] == 0, "a TG past the active ones: none")
  N.md_tg_op_amount_offset(beyond, 1, 50)

  -- a DX7 voice load sets it back to 0 (a program change, a voice dump,
  -- a performance's voice)
  synth.voice_load(1, saved)
  check(all(1, 0), "a DX7 voice loaded: every operator's extension is 0 again")
  plays("the voice again")

  log("hash " .. h:hex())
  return failed == 0
end

return M
