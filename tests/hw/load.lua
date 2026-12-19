-- The audio load test (tests/hw/load.sh puts it on the card as
-- SD:/lua/startup.lua): every TG plays as many notes as it can, with every
-- effect on and every TG sending to them, and the longest audio chunk of
-- each step (md_audio_chunk_max; its parts: each core's TGs, then the
-- mixing and effects) goes to SD:/loadtest.txt with the budget,
-- the time a chunk plays for. No listening needed: a chunk that takes
-- longer than its budget means the sound breaks up. With LOAD_SOAK_MINUTES
-- set (load.sh -s), a soak follows: every note struck again twice a
-- second (held with LOAD_SOAK_HOLD), the longest chunk of each minute.
-- With LOAD_WAVE set (load.sh -w), every operator of every TG plays that
-- wave (1-8: W1-W8, or a name of waves.lua's: a blend at amount 70).
-- With LOAD_SCREEN_FLOOD set (load.sh -F), a log line every 10 ms all the
-- while, to scroll the HDMI screen flat out (notes/hdmi.md); with
-- LOAD_LOG_OFF (load.sh -L), the log off from the start (nothing scrolls).
-- With LOAD_SCREEN_DMA = { kind, burst, fps, w, h } (load.sh -D), frames
-- copied to the screen all the while (native.test's md_test_screen_frame:
-- kind 0 CPU, 1 DMA, 2 DMA4), and each step says how many went.

local sched, N = require "sched", require "native"
local fx, synth, config = require "fx", require "synth", require "config"
local main = require "main"

local Start = 20000             -- ms after boot: the network is up by then
local Notes = 32                -- per TG: all its voices (engine.polyphony, set below)

local out = {}
local function rec(fmt, ...)
  local s = fmt:format(...)
  out[#out + 1] = s
  print("load test: " .. s)
  require("datafile").write("SD:/loadtest.txt", table.concat(out, "\n") .. "\n")
end

local tgs, budget = 0, 0
local parts = require("ffi").new("unsigned[4]")
local function keys(down)
  for t = 1, tgs do
    for i = 0, Notes - 1 do
      if down then N.md_tg_keydown(t, 36 + i, 100) else N.md_tg_keyup(t, 36 + i) end
    end
  end
end

local steps = {
  { "idle", 3000, function()
    require("demo").stop()
    if not rawget(_G, "LOAD_KEEP_GUARD") then
      require("cpuguard").stop()        -- the whole load, even if the CPU slows
    end
  end },
  { "effects on, every TG sending", 3000, function()
    for _, s in ipairs {
      { "reverb", "enabled", true }, { "reverb", "level", 1 },
      { "reverb", "type", "plate" },
      { "delay", "enabled", true }, { "delay", "level", 0.7 },
      { "delay", "reverb_send", 0.5 },
      { "chorus", "enabled", true }, { "chorus", "level", 0.5 },
      { "eq", "enabled", true }, { "eq", "low_gain", 6 }, { "eq", "mid1_gain", 3 },
      { "eq", "mid2_gain", -3 }, { "eq", "mid3_gain", 3 }, { "eq", "high_gain", 6 },
    } do
      if fx.set(s[1], s[2], s[3]) == nil then rec("fx.set %s.%s failed", s[1], s[2]) end
    end
    for t = 1, tgs do
      synth.set(t, "reverb_send", 99)
      synth.set(t, "delay_send", 99)
      synth.set(t, "delay", 100)        -- the TG's own delay line
    end
  end },
  { "all notes on, plate reverb", 6000, function() keys(true) end },
  { "all notes held, dattorro reverb", 6000, function() fx.set("reverb", "type", "dattorro") end },
  { "dattorro tank mod and low cut", 6000, function()   -- its ambient extras: the most it costs
    for p, v in pairs { tank_modulation = 8, low_cut = 200 } do
      if fx.set("dattorro", p, v) == nil then rec("fx.set dattorro.%s failed", p) end
    end
  end },
  { "all notes struck again", 4000, function() keys(false); keys(true) end },
  { "all released (tails)", 4000, function() keys(false) end },
}

local soak = rawget(_G, "LOAD_SOAK_MINUTES")
if soak then
  local again
  steps[#steps + 1] = { "soak: notes on", 1000, function()
    keys(true)
    if not rawget(_G, "LOAD_SOAK_HOLD") then
      again = sched.every(500, function() keys(false); keys(true) end)
    end
  end }
  for minute = 1, soak do
    steps[#steps + 1] = { ("soak minute %d"):format(minute), 60000, function() end }
  end
  steps[#steps + 1] = { "soak: released", 4000, function()
    if again then again:cancel() end
    keys(false)
  end }
end

local dma = rawget(_G, "LOAD_SCREEN_DMA")
local dmacounts = require("ffi").new("uint32_t[4]")
local function dmastep()            -- the frames of the step just done
  if not dma then return "" end
  N.test.md_test_screen_frame(3, 0, 0, 0, dmacounts)
  local n = dmacounts[0]
  return ("  frames %d (%.1f/s), skipped %d, DMA %d us each, %d at most"):format(
    n, n * 1000 / dma.ms, dmacounts[1], n > 0 and dmacounts[2] / n or 0, dmacounts[3])
end

local function run(i)
  local s = steps[i]
  if not s then rec("done"); return end
  s[3]()
  if dma then dma.ms = s[2]; N.test.md_test_screen_frame(3, 0, 0, 0, dmacounts) end
  N.md_audio_chunk_max(1)
  main.reset_loop()
  sched.after(s[2], function()
    local us = N.md_audio_chunk_max(0)
    N.md_audio_chunk_parts(parts)       -- that chunk's: each core's TGs, then the mix
    local loop = main.loop              -- core 0: the longest main-loop tick and gap
    rec("%-32s %5d us  %3d%%  %-4s  TGs %4d %4d %4d, mix %4d  %2d C %4d MHz %2d voices  Lua %5d KB, tick %5d us, gap %5d us%s",
        s[1], us, math.floor(100 * us / budget + 0.5), us < budget and "ok" or "OVER",
        parts[0], parts[1], parts[2], parts[3], N.md_cpu_temperature(0), N.md_cpu_clock(0),
        N.md_tg_voices(1), collectgarbage("count"), loop.max_tick, loop.max_gap, dmastep())
    run(i + 1)
  end)
end

sched.after(Start, function()
  local c = config.current
  local frames, us = config.audio_chunk(c)
  tgs = N.md_tg_count()
  Notes = c.engine.polyphony
  budget = math.floor(us)
  local wave = rawget(_G, "LOAD_WAVE")
  if wave then
    local waves = require "waves"
    local w = waves.find(wave) or waves.find("W" .. wave)
    assert(w, "LOAD_WAVE: no wave " .. tostring(wave))
    local ext = require("ffi").new("uint8_t[9]")
    ext[0] = w.id
    for _, p in ipairs(w.params) do ext[p.slot] = w.harmonics and p.default or 70 end
    for t = 1, tgs do
      for op = 1, 6 do synth.op_ext(t, op, ext) end     -- (and a table wave's table)
    end
    rec("every operator on %s%s", w.name, #w.params > 0 and (w.harmonics and " (defaults)" or " at 70") or "")
  end
  if rawget(_G, "LOAD_TABLES") then     -- every slot's table in play (load.sh -T)
    local slots, k = N.md_wave_table_slots(), 0
    for t = 1, tgs do
      for op = 1, 6 do
        synth.set_wave(t, op, "res", { centre = 1 + k % 16, width = 10 + math.floor(k / 16) % slots })
        k = (k + 1) % slots
      end
    end
    local used = {}
    for t = 1, tgs do
      for op = 1, 6 do used[N.md_tg_op_table_get(t, op)] = true end
    end
    local n = 0
    for s in pairs(used) do if s >= 0 then n = n + 1 end end
    rec("every operator on res: %d different tables%s", n, used[-1] and " (some a sine: failed)" or "")
  end
  if rawget(_G, "LOAD_BENCH") then      -- each kernel's time a block (load.sh -k)
    local ffi = require "ffi"
    local K = N.test
    local input, out = ffi.new("int32_t[64]"), ffi.new("int32_t[64]")
    local fb = ffi.new("int32_t[2]")
    for i = 0, 63 do input[i] = math.floor(0.3 * 2 ^ 24 * math.sin(2 * math.pi * 3 * i / 64)) end
    local Calls = 20000
    local amps = ffi.new("float[16]", 1, 0.5, 0.25, 0.125)
    N.md_wave_table(N.md_wave_table_slots() - 1, amps, nil, 16) -- (a slot no operator plays yet)
    for _, w in ipairs { { "W1", 0, 0 }, { "W5", 4, 0 }, { "W8", 7, 0 }, { "even", 8, 70 },
             { "odd", 9, 70 }, { "rich", 10, 70 }, { "noise", 11, 70, nil, 70 },
             { "nz w0", 11, 70, nil, 0 }, { "nz w40", 11, 70, nil, 40 }, { "nz w80", 11, 70, nil, 80 }, { "nz w90", 11, 70, nil, 90 }, { "nz w99", 11, 70, nil, 99 },
             { "table", 16, 0, N.md_wave_table_slots() - 1 } } do
      local slot = w[4] or -1
      local t0 = N.md_clock_us()
      for _ = 1, Calls do K.md_test_op_kernel(w[2], w[3], w[5] or 0, slot, input, 0, 2 ^ 18, 2 ^ 24, out) end
      local t1 = N.md_clock_us()
      for _ = 1, Calls do K.md_test_op_kernel_fb(w[2], w[3], w[5] or 0, slot, 3, fb, out) end
      local t2 = N.md_clock_us()
      rec("kernel %-5s %4d ns a block, feedback %5d ns", w[1],
          (t1 - t0) * 1000 / Calls, (t2 - t1) * 1000 / Calls)
      N.md_watchdog_kick()
    end
  end
  if rawget(_G, "LOAD_LOG_OFF") then
    rec("the log off")
    N.md_log_level(0)
  end
  if dma then
    local kind, burst, fps, w, h = dma[1], dma[2], dma[3], dma[4], dma[5]
    assert(N.test.md_test_screen_frame(kind, burst, w, h, nil) >= 0, "LOAD_SCREEN_DMA: no screen, or a bad area")
    sched.every(1000 / fps, function() N.test.md_test_screen_frame(kind, burst, w, h, nil) end)
    rec("frames to the screen: %s, burst %d, %d a second, %dx%d",
        ({ [0] = "CPU", "DMA", "DMA4" })[kind], burst, fps, w, h)
  end
  if rawget(_G, "LOAD_SCREEN_FLOOD") then
    local n = 0
    sched.every(10, function()
      n = n + 1
      N.md_log(3, ("load test: flood line %d, to scroll the screen; some text for a typical length"):format(n))
    end)
    rec("the log flooded: a line every 10 ms")
  end
  rec("%d TGs, %d notes each; %d frames at %d Hz: budget %d us",
      tgs, c.engine.polyphony, frames, c.sound.sample_rate, budget)
  run(1)
end)
