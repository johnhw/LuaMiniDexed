-- Test of the TGs' event queues (CTGEvents): notes and controls are
-- applied by the core rendering the TG, at the start of its next chunk, or
-- later, to the nearest 64-frame block, with a delay (md_tg_keys).
-- Run with the console command "test events".
--
-- Each case queues events on TG 1, waits for them to be applied and reads
-- back the events applied and the frame of each (md_test_tg_applied),
-- relative to the first: the order (by time, then the order queued), the
-- blocks, a key up following its note's delayed key down, a panic
-- dropping the note ons still waiting, and midi.play's delay. The hash
-- covers each case's result. Leaves TG 1 silent.

local ffi = require "ffi"
local N = require "native"
local config = require "config"
local midi = require "midi"
local targets = require "targets"
local hash = require "tests.hash"

local M = {}

local C = targets.Control
local Block = 64
local Names = { [0] = "down", "up", "ctl" }

-- A key of TG 1's, delay_us later (velocity 0: up)
local function key_at(note, velocity, delay_us)
  N.md_tg_keys(ffi.new("int16_t[4]", 1, note, velocity, 32767), 1, delay_us)
end

local applied = ffi.new("uint32_t[64]")

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

-- The events applied since count "from": "down60/100@0 up60@128 ..."
local function since(from)
  local total = N.test.md_test_tg_applied(1, applied, 64)
  local n = math.min(total, 32)
  local first = total - n
  local out, base = {}, nil
  for i = 0, n - 1 do
    if first + i >= from then
      local e, frame = applied[2 * i], applied[2 * i + 1]
      local kind, a, b = bit.rshift(e, 16), bit.band(bit.rshift(e, 8), 255), bit.band(e, 255)
      base = base or frame
      local what = Names[kind] .. a
      if kind == 0 or kind == 2 then what = what .. "/" .. b end
      out[#out + 1] = what .. "@" .. (frame - base)
    end
  end
  return table.concat(out, " ")
end

local function count()
  return N.test.md_test_tg_applied(1, applied, 0)
end

function M.run(log)
  local h = hash.new()
  local failed = 0
  local rate = (config.current or config.resolve({})).sound.sample_rate
  -- the block a delay applies at, from the chunk's start
  local function at(us)
    local frames = math.floor(us * rate / 1000000)
    return math.floor((frames + Block / 2) / Block) * Block
  end
  -- A chunk may start while a case queues its events, which splits them
  -- over two chunks: a case is tried up to three times
  local function case(name, expected, queue)
    local got
    for _ = 1, 3 do
      local from = count()
      queue()
      wait_ms(40)
      got = since(from)
      if got == expected then break end
      -- (every key up too: one still down is let go again as it is struck, and
      -- no other try would be as expected)
      for note = 60, 72 do N.md_tg_keyup(1, note) end
      N.md_tg_control(1, C.panic, 0)
      wait_ms(10)
    end
    h:add(name .. ": " .. got)
    if got ~= expected then
      failed = failed + 1
      log("FAILED " .. name .. ": " .. got .. ", expected " .. expected)
    end
  end

  N.md_tg_control(1, C.panic, 0)
  wait_ms(10)

  -- no delay: in the order queued, all at the chunk's start
  case("at once", "down60/100@0 down64/90@0 up60@0 up64@0", function()
    N.md_tg_keydown(1, 60, 100)
    N.md_tg_keydown(1, 64, 90)
    N.md_tg_keyup(1, 60)
    N.md_tg_keyup(1, 64)
  end)

  -- delays: each at its block; a key up due before a key down queued
  -- before it goes first
  case("delays", ("down60/100@0 down64/100@%d up60@%d down67/100@%d up64@%d up67@%d"):format(
    at(2000), at(4000), at(5000), at(10000), at(12000)), function()
    N.md_tg_keydown(1, 60, 100)
    key_at(67, 100, 5000)
    key_at(64, 100, 2000)
    key_at(64, 0, 10000)
    key_at(60, 0, 4000)
    key_at(67, 0, 12000)
  end)

  -- a key up queued at once after a key down that waits (a quick key
  -- under a strum) follows it: the note does not hang
  case("key up waits", ("down60/100@0 up60@0 down64/100@%d up64@%d"):format(
    at(4000) - at(2000), at(4000) - at(2000)), function()
    key_at(60, 100, 2000)
    key_at(64, 100, 4000)
    N.md_tg_keyup(1, 60)
    N.md_tg_keyup(1, 64)
  end)

  -- equal times: the order queued
  case("ties", ("down60/1@%d down61/2@%d down62/3@%d up60@%d up61@%d up62@%d"):format(
    0, 0, 0, at(3000) - at(1000), at(3000) - at(1000), at(3000) - at(1000)), function()
    key_at(60, 1, 1000)
    key_at(61, 2, 1000)
    key_at(62, 3, 1000)
    key_at(60, 0, 3000)
    key_at(61, 0, 3000)
    key_at(62, 0, 3000)
  end)

  -- a panic drops the note ons still waiting (a strum), not what came
  -- after it
  case("panic", ("down60/100@0 ctl3/0@0 down72/100@%d"):format(at(6000)), function()
    N.md_tg_keydown(1, 60, 100)
    key_at(64, 100, 5000)
    key_at(67, 100, 10000)
    N.md_tg_control(1, C.panic, 0)
    key_at(72, 100, 6000)
  end)
  N.md_tg_control(1, C.panic, 0)
  wait_ms(10)

  -- controls queue too
  case("controls", "ctl0/1@0 ctl5/64@0 ctl0/0@0", function()
    N.md_tg_control(1, C.sustain, 1)
    N.md_tg_control(1, C.mod_wheel, 64)
    N.md_tg_control(1, C.sustain, 0)
  end)
  N.md_tg_control(1, C.mod_wheel, 0)
  wait_ms(10)

  -- midi.play's delay, on TG 1's channel (the notes of every TG on it
  -- are queued; TG 1's are read)
  local ch = require("synth").channel(1)
  if ch == "omni" then ch = 1 end
  if type(ch) == "number" then
    case("midi.play", ("down62/80@0 up62@%d"):format(at(7000)), function()
      midi.play(0x90 + ch - 1, 62, 80)
      midi.play(0x80 + ch - 1, 62, 0, 7)
    end)
  else
    h:add("midi.play: TG 1 has no channel")
  end

  N.md_tg_control(1, C.panic, 0)
  wait_ms(10)

  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
