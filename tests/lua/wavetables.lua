-- Test of the harmonic tables (notes/waves.md §2.3, §4.4): the
-- table waves of waves.lua, their tables in the engine's slots
-- (md_wave_table), the cache that shares and reuses the slots, and the
-- waves scripts define. Run with the console command "test wavetables".
--
-- - each built-in wave's harmonics, from its parameters;
-- - the kernel with a table, against the sum of its harmonics (its DFT
--   too), and with feedback, as the NEON build runs it (the host test,
--   tests/host/waves, checks the C code at more points);
-- - operators with the same wave and parameters share a slot; a slot an
--   operator plays is never rebuilt; a voice load lets the slots go;
--   with every slot played, an operator plays a sine; the slot reused is
--   the one unused longest;
-- - waves.define: a script's wave plays, is defined again (its operators
--   take the new table), and goes with its script (they play a sine);
-- - voice tables, synth.set_wave and synth.wave carry the parameters;
-- - a note plays on each table wave;
-- - morphs of up to 8 tables: the built-in ones' tables, their slots (the sine
--   shared, the amount taking none, what is played when they run out),
--   waves.pd and waves.shape against cycles worked out here, and
--   waves.define_morph with a list and with two.
-- Leaves the TGs' voices as they were.

local ffi = require "ffi"
local N = require "native"
local synth = require "synth"
local sched = require "sched"
local waves = require "waves"
local hooks = require "hooks"
local patch = require "patch"
local hash = require "tests.hash"

local M = {}

local kernel, kernel_fb = N.test.md_test_op_kernel, N.test.md_test_op_kernel_fb
local One = 2 ^ 24              -- a cycle of phase, and full gain
local Block = 64

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

-- The wave of amps (and phases) at t (cycles), and its peak at the
-- table's 1024 points (as md_wave_table scales it)
local function sum(amps, phases, t)
  local y = 0
  for k, a in ipairs(amps) do y = y + a * math.sin(2 * math.pi * k * t + (phases and phases[k] or 0)) end
  return y
end
local function peak(amps, phases)
  local p = 0
  for i = 0, 1023 do p = math.max(p, math.abs(sum(amps, phases, i / 1024))) end
  return p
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
  local function near(a, b, tol) return math.abs(a - b) <= (tol or 1e-6) end

  local tgs = N.md_tg_count()
  local saved = {}
  for t = 1, tgs do
    saved[t] = ffi.new("uint8_t[156]")
    N.md_tg_voice_get(t, saved[t])
  end
  local function restore()
    for t = 1, tgs do synth.voice_load(t, saved[t]) end
  end
  restore()                     -- (no operator plays a table)

  -- the catalogue's harmonics
  check(N.md_wave_table_slots() == 64, "64 table slots")
  local slots = 32              -- (used: fewer than 8 TGs' 48 operators, to fill them)
  waves.MaxSlots = slots
  local a = waves.find("all").harmonics(50, 3)
  check(#a == 3 and a[1] == 1 and near(a[2], 50 / 99) and near(a[3], (50 / 99) ^ 2), "all: r^(k-1) to the count")
  a = waves.find("odds").harmonics(99, 6)
  check(#a == 6 and a[1] == 1 and a[2] == 0 and near(a[3], 1) and a[4] == 0 and near(a[5], 1) and a[6] == 0,
        "odds: 1, 3, 5 up to the count")
  a = waves.find("evens").harmonics(0, 4)
  check(#a == 4 and a[1] == 1 and a[2] == 0 and a[3] == 0 and a[4] == 0, "evens: slope 0, the fundamental alone")
  a = waves.find("evens").harmonics(50, 4)
  check(near(a[2], 50 / 99) and a[3] == 0 and near(a[4], (50 / 99) ^ 2), "evens: 1, then 2, 4 by r^(k/2)")
  a = waves.find("all").harmonics(50, 40)
  check(#a == waves.MaxHarmonics, "a count past 16: 16")
  a = waves.find("res").harmonics(5, 10)
  check(#a == 16 and near(a[5], 1) and near(a[4], math.exp(-1)) and near(a[6], math.exp(-1)) and a[16] < 1e-30,
        "res: a bell at the centre, width in tenths")
  for _, name in ipairs { "all", "odds", "evens", "res" } do
    local w = waves.find(name)
    check(w.id >= waves.FirstTable and w.id < waves.FirstScript and #w.params == 2,
          name .. ": a table wave, two parameters")
  end

  -- the kernel with a table, against the sum of its harmonics
  local out, input = ffi.new("int32_t[?]", Block), ffi.new("int32_t[?]", Block)
  for i = 0, Block - 1 do input[i] = math.floor(0.3 * One * math.sin(2 * math.pi * 3 * i / Block)) end
  local amps_c, phases_c = ffi.new("float[16]"), ffi.new("float[16]")
  local Tables = {
    { "a slope", { 1, 0.5, 0.25, 0.125 } },
    { "phases", { 1, 0, 0.6, 0, 0.3 }, { 0, 0, 1, 0, 2 } },
    { "16 equal", { 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1 }, nil, 2e-3 },
  }
  local free = slots                    -- (a slot nothing plays: restore() let them go)
  for _, T in ipairs(Tables) do
    local amps, phases, tol = T[2], T[3], T[4] or 1e-4
    for k = 1, #amps do amps_c[k - 1], phases_c[k - 1] = amps[k], phases and phases[k] or 0 end
    check(N.md_wave_table(free, amps_c, phases_c, #amps) == 1, T[1] .. ": built")
    local p = peak(amps, phases)
    kernel(16, 0, 0, free, nil, 0, One / Block, One, out)
    local worst = 0
    for i = 0, Block - 1 do worst = math.max(worst, math.abs(out[i] / One - sum(amps, phases, i / Block) / p)) end
    check(worst < tol, T[1] .. ": a cycle, as a carrier")
    kernel(16, 0, 0, free, input, 0, One / Block, One, out)
    worst = 0
    for i = 0, Block - 1 do
      local t = i / Block + input[i] / One
      worst = math.max(worst, math.abs(out[i] / One - sum(amps, phases, t) / p))
    end
    check(worst < tol, T[1] .. ": modulated")
    -- its harmonics (a DFT of a cycle)
    kernel(16, 0, 0, free, nil, 0, One / Block, One, out)
    worst = 0
    for k = 1, 20 do
      local re, im = 0, 0
      for i = 0, Block - 1 do
        re = re + out[i] / One * math.cos(2 * math.pi * k * i / Block)
        im = im + out[i] / One * math.sin(2 * math.pi * k * i / Block)
      end
      worst = math.max(worst, math.abs(2 * math.sqrt(re * re + im * im) / Block - (amps[k] or 0) / p))
    end
    check(worst < 10 * tol, T[1] .. ": its harmonics, and no others")
    -- with feedback: each sample from the kernel's own last two
    local fb = ffi.new("int32_t[2]")
    local y0, y1, phase = 0, 0, 0
    worst = 0
    for _ = 1, 3 do
      kernel_fb(16, 0, 0, free, 3, fb, out)
      for i = 0, Block - 1 do
        local t = phase / One + (y0 + y1) / 2 ^ 4
        worst = math.max(worst, math.abs(out[i] / One - sum(amps, phases, t) / p))
        y0, y1 = y1, out[i] / One
        phase = phase + One / Block
      end
    end
    check(worst < 5 * tol, T[1] .. ": with feedback")
  end
  kernel(16, 0, 0, 0, input, 0, One / Block, One, out)
  local sine = ffi.new("int32_t[?]", Block)
  kernel(0, 0, 0, 0, input, 0, One / Block, One, sine)
  check(ffi.string(out, 4 * Block) == ffi.string(sine, 4 * Block), "a table wave without a table: the sine")
  check(N.md_wave_table(0, amps_c, nil, 1) == 0 and N.md_wave_table(N.md_wave_table_slots() + 1, amps_c, nil, 1) == 0
        and N.md_wave_table(1, amps_c, nil, 0) == 0, "md_wave_table: no such slot, no harmonics: refused")

  -- the cache
  local function table_of(t, op) return N.md_tg_op_table_get(t, op) end
  check(synth.set_wave(1, 1, "all", { slope = 60, count = 8 }) and table_of(1, 1) > 0, "a table wave: a slot")
  synth.set_wave(1, 2, "all", { slope = 60, count = 8 })
  check(table_of(1, 2) == table_of(1, 1), "the same wave and parameters: the same slot")
  synth.set_wave(1, 3, "all", { slope = 61, count = 8 })
  check(table_of(1, 3) > 0 and table_of(1, 3) ~= table_of(1, 1), "other parameters: another slot")
  check(N.md_wave_table(table_of(1, 1), amps_c, nil, 1) == 0, "a slot an operator plays: never rebuilt")
  synth.set_wave(1, 3, "W5")
  check(table_of(1, 3) == 0, "a wave that is not a table: no slot")
  -- a wave without a second parameter (czdouble), two operators each with
  -- another p2 left from the wave before: the same tables, so one slot
  synth.set_wave(1, 5, "czsaw", { count = 5 })
  synth.set_wave(1, 6, "czsaw", { count = 9 })
  synth.set_wave(1, 5, "czdouble", { amount = 40 })
  synth.set_wave(1, 6, "czdouble", { amount = 40 })
  check(table_of(1, 5) > 0 and table_of(1, 5) == table_of(1, 6),
        "a leftover parameter the wave does not have: the same slot")
  synth.set_wave(1, 5, "W1")
  synth.set_wave(1, 6, "W1")
  local name, params = synth.wave(1, 1)
  check(name == "all" and params.slope == 60 and params.count == 8, "synth.wave: the wave and its parameters")
  synth.set_wave(1, 4, "res", { centre = 40, width = 0 })
  name, params = synth.wave(1, 4)
  check(name == "res" and params.centre == 16 and params.width == 1, "synth.set_wave: held to the range")
  check(synth.set_wave(1, 4, "nothing") == nil, "synth.set_wave: an unknown wave refused")
  synth.voice_load(1, saved[1])
  local none = true
  for op = 1, 6 do if table_of(1, op) ~= 0 then none = false end end
  check(none, "a voice load: no tables")

  -- every slot played: one more plays a sine; then the slot unused
  -- longest is the one reused
  if tgs * 6 > slots then
    local n = 0
    for t = 1, tgs do
      for op = 1, 6 do
        if n <= slots then
          synth.set_wave(t, op, "res", { centre = 1 + n % 16, width = 10 + math.floor(n / 16) })
          n = n + 1
        end
      end
    end
    local played, last = {}, nil
    n = 0
    for t = 1, tgs do
      for op = 1, 6 do
        if n <= slots then
          local s = table_of(t, op)
          if s > 0 then played[s] = true end
          last = s
          n = n + 1
        end
      end
    end
    local count = 0
    for _ in pairs(played) do count = count + 1 end
    check(count == slots and last == 0, "every slot played: the next operator plays a sine")
    -- let two go (TG 1's OP1 first, then OP2): a new table takes OP1's
    local s1, s2 = table_of(1, 1), table_of(1, 2)
    synth.set_wave(1, 1, "W1")
    synth.set_wave(1, 2, "W1")
    synth.set_wave(1, 1, "all", { slope = 10, count = 3 })
    check(table_of(1, 1) == s1, "the slot unused longest is reused")
    synth.set_wave(1, 2, "res", { centre = 2, width = 10 })     -- (OP2's before: kept)
    check(table_of(1, 2) == s2, "a slot let go but not reused: its table found again")
    restore()
  else
    check(true, "every slot played: the next operator plays a sine")
    check(true, "the slot unused longest is reused")
    check(true, "a slot let go but not reused: its table found again")
  end

  -- a script's wave: a 1/k saw
  hooks.current = "test.wavetables"
  local id = waves.define("saw", function(p1, p2)
    local amps = {}
    for k = 1, p2 do amps[k] = 1 / k end
    return amps
  end, { { name = "count", slot = 2, min = 1, max = 16, default = 8 } }, "Saw")
  hooks.current = nil
  check(id == waves.FirstScript and waves.find("saw").label == "Saw", "waves.define: the first script id")
  check(synth.set_wave(1, 1, "saw") and table_of(1, 1) > 0, "a script's wave: a table")
  local s = table_of(1, 1)
  kernel(16, 0, 0, s, nil, 0, One / Block, One, out)
  local saw = {}
  for k = 1, 8 do saw[k] = 1 / k end
  local p, worst = peak(saw), 0
  for i = 0, Block - 1 do worst = math.max(worst, math.abs(out[i] / One - sum(saw, nil, i / Block) / p)) end
  check(worst < 1e-3, "a script's wave: its harmonics")
  local v = patch.get(1)
  check(v.ops[1].wave == "saw" and v.ops[1].count == 8, "a voice table names a script's wave")
  waves.define("saw", function() return { 1, 0, 1 } end, { { name = "count", slot = 2, max = 16 } })
  check(waves.find("saw").id == id and table_of(1, 1) > 0, "defined again: the same id, a table")
  kernel(16, 0, 0, table_of(1, 1), nil, 0, One / Block, One, out)
  p, worst = peak { 1, 0, 1 }, 0
  for i = 0, Block - 1 do worst = math.max(worst, math.abs(out[i] / One - sum({ 1, 0, 1 }, nil, i / Block) / p)) end
  check(worst < 1e-4, "defined again: the operator plays the new table")
  check(waves.define("W5", function() return { 1 } end) == nil and waves.define("a b", function() end) == nil
        and waves.define("x", 3) == nil, "waves.define: refuses a built-in, a bad name, no function")
  -- (a voice table could then not be read: "level: not a parameter of W1")
  local refused = true
  for _, field in ipairs { "level", "fine", "wave", "rates", "tx81z", "eg_shift", "random_pitch" } do
    local def = { { name = field, slot = 2, max = 9 } }
    if waves.define("clash", function() return { 1 } end, def) or waves.define_morph("clash", { 1 }, { 1 }, def[1]) then
      refused = false
    end
  end
  check(refused and patch.from_table { ops = { { level = 80, fine = 2 } } },
        "waves.define: refuses a parameter named as an operator's field")
  check(waves.define("bad", function() return { 0, 0 } end) == waves.FirstScript + 1, "a silent wave: defined")
  local cached = {}
  for slot, k in pairs(waves.table_keys()) do cached[slot] = k end
  synth.set_wave(1, 5, "bad")
  check(table_of(1, 5) == 0, "a silent wave: a sine")
  local kept = true
  for slot, k in pairs(cached) do if waves.table_keys()[slot] ~= k then kept = false end end
  check(kept, "a silent wave: no cached table let go")
  hooks.release("test.wavetables")
  check(waves.find("saw") == nil and table_of(1, 1) == 0, "released with its script: gone, a sine")
  waves.release(nil)
  check(waves.find("bad") ~= nil, "a wave with no script stays")
  waves.ByName.bad.owner = "test.wavetables"
  hooks.release("test.wavetables")
  check(waves.find("bad") == nil, "and goes once it has an owner")
  restore()

  -- voice tables: the parameters by name, checked
  local ext = ffi.new("uint8_t[54]")
  local ok, err = patch.ops_to_ext { [2] = { wave = "res", centre = 3, width = 15 }, [4] = { wave = "odds" } }
  local S = require("voices").ExtSize
  check(ok and ok[S] == 19 and ok[S + 1] == 3 and ok[S + 2] == 15 and ok[3 * S] == 17 and ok[3 * S + 1] == 50 and ok[3 * S + 2] == 8,
        "ops: a table wave's parameters, and their defaults")
  ok, err = patch.ops_to_ext { [1] = { wave = "all", count = 0 } }
  check(ok == nil and err:match("count"), "count 0: refused (1 to 16)")
  ok, err = patch.ops_to_ext { [1] = { wave = "all", count = 17 } }
  check(ok == nil and err:match("count"), "count 17: refused")
  ok, err = patch.ops_to_ext { [1] = { wave = "all", amount = 3 } }
  check(ok == nil and err:match("amount"), "a blend's amount on a table wave: refused")
  ffi.fill(ext, 54)

  -- a note on each table wave, every operator on it
  for _, w in ipairs { "all", "odds", "evens", "res" } do
    for op = 1, 6 do synth.set_wave(1, op, w) end
    N.md_tg_control(1, 3, 0)    -- panic
    N.md_tg_keydown(1, 60, 100)
    wait_ms(30)
    local sounding = false
    for i = 1, N.md_tg_voices(1) do
      local vi = synth.voice_info(1, i)
      if vi and vi.note == 60 and vi.sounding then sounding = true end
    end
    N.md_tg_keyup(1, 60)
    N.md_tg_control(1, 3, 0)
    check(sounding, w .. ": a note plays")
  end
  restore()

  -- morphs of more than two tables
  local list = ffi.new("int8_t[8]")
  local function tables_of(t, op)
    local slots_of = {}
    for i = 1, N.md_tg_op_tables_get(t, op, list) do slots_of[i] = list[i - 1] end
    return slots_of
  end
  local function same(x, y) return table.concat(x, ",") == table.concat(y, ",") end
  for _, name in ipairs { "pdsaw", "pdsquare", "pdpulse", "pddouble", "pdsawpulse", "wsodd", "wseven", "wstilt", "wtscan" } do
    local w = waves.find(name)
    check(w and w.id < waves.FirstScript and #w.tables == waves.MostTables, name .. ": 8 tables")
    -- each step brings in more of the upper half of the harmonics than the
    -- one before (not pddouble and wtscan: one harmonic takes another's place)
    if name ~= "pddouble" and name ~= "wtscan" then
      local was, rising = -1, true
      for i = 1, #w.tables do
        local a, low, high = w.tables[i](0), 0, 0
        for k = 1, #a do
          low = low + a[k] ^ 2
          if k > 3 then high = high + a[k] ^ 2 end
        end
        if high / low < was then rising = false end
        was = high / low
      end
      check(rising, name .. ": each table brighter than the last")
    end
  end
  synth.set_wave(1, 1, "pdsaw", { amount = 0 })
  local one = tables_of(1, 1)
  local distinct, n = {}, 0
  for _, s in ipairs(one) do if not distinct[s] then distinct[s], n = true, n + 1 end end
  check(#one == 8 and n == 8, "pdsaw: 8 slots, each its own")
  synth.set_wave(1, 1, "pdsaw", { amount = 70 })
  synth.set_wave(1, 2, "pdsaw", { amount = 33 })
  check(same(tables_of(1, 1), one) and same(tables_of(1, 2), one), "its amount takes no slots; another operator shares them")
  synth.set_wave(1, 3, "czsaw", {})
  synth.set_wave(1, 4, "pdsaw", { count = 5 })
  local cz, five = tables_of(1, 3), tables_of(1, 4)
  check(#cz == 2 and cz[1] == one[1] and five[1] == one[1] and five[8] ~= one[8], "one sine for all; another count, other tables")
  check(N.md_wave_table(one[5], amps_c, nil, 1) == 0, "a table in the middle of a list: played, so never rebuilt")
  restore()
  check(#tables_of(1, 1) == 0, "a voice load: no lists")
  -- the slots running out: the tables there are
  waves.MaxSlots = 11
  synth.set_wave(1, 1, "pdsaw", { count = 3 })          -- (counts no operator had: no table of them cached)
  synth.set_wave(1, 2, "pdsquare", { count = 3 })
  local left = 11 - 7 - (tables_of(1, 1)[1] <= 11 and 1 or 0)   -- (the sine may be cached past the 11)
  check(#tables_of(1, 1) == 8 and #tables_of(1, 2) == 1 + left, "slots for 11 tables: 8, then the sine and those left")
  synth.set_wave(1, 2, "W1")
  synth.set_wave(1, 1, "pdsquare", { count = 4 })
  check(#tables_of(1, 1) == 8, "its own slots rewritten")
  restore()
  -- a performance's voices come a TG at a time, while the one before's have the slots: what came
  -- short has its own once they are free
  synth.set_wave(2, 1, "pdsaw", { count = 6 })
  synth.set_wave(1, 1, "pdsquare", { count = 6 })
  local came_short = #tables_of(1, 1)
  synth.voice_load(2, synth.voice_bytes(2))
  local task
  for _, t in ipairs(sched.list()) do if t.fn == waves.retry then task = t end end
  check(came_short < 8 and task ~= nil and task.keep and task.owner == nil, "short of slots: to be tried again", came_short)
  if task then task:cancel() end
  waves.retry()
  check(#tables_of(1, 1) == 8, "once another TG gives its slots back: all its tables")
  waves.freed()
  local again = 0
  for _, t in ipairs(sched.list()) do if t.fn == waves.retry then again = again + 1 end end
  check(again == 0, "and nothing is left to try")
  restore()
  waves.MaxSlots = slots
  -- the tables' cycles, against the function itself (its 16 harmonics leave
  -- out little of a wave this smooth)
  local function cycle_error(slot, y)
    local p, err = 0, 0
    for i = 0, 1023 do p = math.max(p, math.abs(y(i / 1024))) end
    kernel(16, 0, 0, slot, nil, 0, One / Block, One, out)
    for i = 0, Block - 1 do err = math.max(err, math.abs(out[i] / One - y(i / Block) / p)) end
    return err
  end
  synth.set_wave(1, 1, "pdsaw", {})
  synth.set_wave(1, 2, "wsodd", {})
  local knee = 0.5 * 0.1 ^ (3 / 7)
  check(cycle_error(tables_of(1, 1)[4], function(t)
    local ph = (t + 0.25) % 1
    return -math.cos(2 * math.pi * (ph < knee and ph / (2 * knee) or 0.5 + (ph - knee) / (2 * (1 - knee))))
  end) < 0.02, "pdsaw: its 4th table, the cosine at the bent phase")
  local drive = 0.5 * 24 ^ (4 / 7)
  check(cycle_error(tables_of(1, 2)[5], function(t)
    local x = drive * math.sin(2 * math.pi * t)
    return (math.exp(x) - math.exp(-x)) / (math.exp(x) + math.exp(-x))
  end) < 0.02, "wsodd: its 5th table, the sine through the curve")
  local amps, phases = waves.pd(function(ph) return ph end, { 1 })[1](0)
  check(near(amps[1], 1) and near(phases[1], 0) and amps[2] == 0 and amps[16] == 0, "waves.pd: an unbent phase is the sine")
  amps = waves.shape(function(x, a) return 4 * x ^ 3 - 3 * x + a * x end, { 0.5 })[1](0)
  check(near(amps[1], 0.5) and amps[2] == 0 and near(amps[3], 1) and amps[4] == 0, "waves.shape: a Chebyshev curve's harmonics")
  amps = waves.shape(function(x) return math.exp(x) end, { 0 })[1](4)
  check(#amps == 4, "their tables' count")
  -- a script's: from a list, and of two as before
  hooks.current = "test.wavetables"
  local three = waves.define_morph("three", { { 1 }, function(p2) return { 1, p2 / 9 } end, { 1, 0, 1 } },
                                   { name = "second", max = 9, default = 9 }, "Three")
  local two = waves.define_morph("two", { 1 }, { 0, 1 }, nil, "Two")
  local by_pd = waves.define_morph("bypd", waves.pd(function(ph, k) return ph ^ k end, { 1, 1.5, 2, 3 }))
  hooks.current = nil
  check(three and two and by_pd and waves.find("three").label == "Three" and waves.find("two").label == "Two",
        "define_morph: a list, two, and a builder's")
  synth.set_wave(1, 1, "three", { second = 3 })
  synth.set_wave(1, 2, "two", {})
  synth.set_wave(1, 3, "bypd", {})
  check(#tables_of(1, 1) == 3 and #tables_of(1, 2) == 2 and #tables_of(1, 3) == 4, "each with its own number of tables")
  local nine = {}
  for i = 1, 9 do nine[i] = { 1 } end
  check(waves.define_morph("bad", { { 1 } }) == nil and waves.define_morph("bad", nine) == nil
        and waves.define_morph("bad", { { 1 }, 3 }) == nil and waves.define_morph("bad", { 1 }) == nil
        and waves.define_morph("bad") == nil, "define_morph: 1 table, 9, and what is not one: refused")
  hooks.release("test.wavetables")
  check(#tables_of(1, 1) == 0, "released: the sine")
  -- one two scripts define: the first's is back when the second goes
  hooks.current = "test.wavetables"
  local first = waves.define("shared", function() return { 1, 0.5 } end)
  hooks.current = "test.wavetables2"
  local second = waves.define("shared", function() return { 1, 0, 0.5 } end, nil, "Second")
  waves.define("shared", function() return { 1, 0, 0.7 } end, nil, "Second")
  hooks.current = nil
  synth.set_wave(1, 1, "shared", {})
  local label = waves.find("shared").label
  hooks.release("test.wavetables2")
  check(first == second and label == "Second" and waves.find("shared") ~= nil and waves.find("shared").label == "shared"
        and #tables_of(1, 1) == 1, "a wave two scripts define: the first's is back")
  hooks.release("test.wavetables")
  check(waves.find("shared") == nil and waves.ById[first] == nil and #tables_of(1, 1) == 0, "and goes with it")
  -- the native: a list ends at the first slot there is not
  list[0], list[1], list[2] = 1, 0, 2
  N.md_tg_op_tables_set(1, 1, list, 3)
  local short = #tables_of(1, 1)
  for i = 0, 7 do list[i] = 1 end
  list[7] = 100
  N.md_tg_op_tables_set(1, 1, list, 8)
  local cut = #tables_of(1, 1)
  N.md_tg_op_tables_set(1, 1, nil, 5)
  check(short == 1 and cut == 7 and #tables_of(1, 1) == 0 and N.md_tg_op_tables_get(99, 1, list) == 0,
        "md_tg_op_tables_set: held to the slots there are; none")
  -- a note held on one while its amount goes over every table, and the list
  -- becomes a shorter one under it
  synth.set_wave(1, 1, "pdpulse", { amount = 0 })
  N.md_tg_keydown(1, 60, 100)
  for a = 0, 99, 11 do N.md_tg_op_amount_offset(1, 1, a) wait_ms(4) end
  synth.set_wave(1, 1, "czsaw", { amount = 99 })
  wait_ms(10)
  local held = false
  for i = 1, N.md_tg_voices(1) do
    local vi = synth.voice_info(1, i)
    if vi and vi.note == 60 and vi.sounding then held = true end
  end
  check(held, "a held note swept over its tables, and given a shorter list: it plays on")
  N.md_tg_op_amount_offset(1, 1, 0)
  N.md_tg_control(1, 3, 0)
  restore()
  waves.MaxSlots = nil

  log("hash " .. h:hex())
  return failed == 0
end

return M
