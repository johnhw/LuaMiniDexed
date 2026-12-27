-- editor-vectors.lua: the patch editor's golden vectors for DX7 files
-- (notes/patch_editor.md): what the Pi's own code
-- (patch.lua, voices.lua, tx81z.lua) gives, for the editor's JavaScript
-- (patch_editor/site/js/core/dexed/dx7.js) to give the same. As JSON:
--
--   maxes     the largest value of each byte (the engine's, given)
--   rom       the ROM's voices: { bytes (156, hex), table (to_table),
--             sysex (to_sysex, channel 1, hex) }
--   rom_bank  to_bank of the ROM's tables (channel 1, hex)
--   tables    from_table of tables that leave fields out or are not valid:
--             { table, bytes (hex) and ext (true if it has an extension),
--             or error = true }
--   sysex     from_sysex: { data (hex), bytes (hex) or error = true }
--   banks     bank of each file given, and to_bank of its tables:
--             { name, data (hex), tables (its first two) and rebank
--             (hex), or error = true }
--   script_bank  to_bank of a voice on a script's algorithm: { table, bank
--             (hex) }
--   nearest   tx81z.nearest_dx7: { mode, x, coarse, fine }
--   normal    a voice table as the Pi keeps it: to_table of from_table
--             (the tables above, extensions, and each of the schema's
--             extension fields at its ends and past them): { table, normal }
--             or { table, error = true }
--   tgs       a JSON file's TG as the Pi reads it (perffile.parse) and
--             exports it again (perfjson.tg): { tg, out, warnings (sorted;
--             a voice_data warning cut to "tg[1].voice_data") }
--   demo      the editor's demo performance (site/demo/performance.json)
--             read and exported by the Pi: the file's text
--
-- Usage: luajit tools/editor-vectors.lua REPO MAXES [FILE.syx ...]
--   MAXES  the 156 bytes' largest values, by commas (the editor's tests
--          take them from the engine: patch_editor/tests/make-vectors.sh)

local repo, maxes_arg = arg[1], arg[2]
assert(repo and maxes_arg, "usage: editor-vectors.lua REPO MAXES [FILE ...]")
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua;" .. repo .. "/tools/?.lua"
local maxes = {}
for n in maxes_arg:gmatch("%d+") do maxes[#maxes + 1] = tonumber(n) end
assert(#maxes == 156, "MAXES: 156 numbers")
package.preload.lfs = function() return {} end          -- (unused here)
-- (wave names the Pi does not know: said once, on stdout, not in the JSON)
_G.print = function(...) io.stderr:write(table.concat({ ... }, "\t"), "\n") end
-- the engine's TX81Z frequencies, if given ($TX81Z_FREQS: "system coarse
-- fine range frequency" a line, from the editor's engine)
local freqs = {}
if os.getenv("TX81Z_FREQS") then
  for line in io.lines(os.getenv("TX81Z_FREQS")) do
    local s, c, f, r, x = line:match("^(%d+) (%d+) (%d+) (%d+) (%S+)$")
    if s then freqs[s .. " " .. c .. " " .. f .. " " .. r] = tonumber(x) end
  end
end
package.preload.native = function()
  return setmetatable({ constants = setmetatable({}, { __index = function() return 0 end }),
            md_voice_byte_max = function(i) return maxes[i + 1] end,
            md_tx81z_freq = function(p) -- (voices.lua's Ext offsets)
        local key = ("%d %d %d %d"):format(p[4], p[5], p[6], p[7])
        return assert(freqs[key], "no TX81Z frequency for " .. key .. " ($TX81Z_FREQS)")
            end },
    { __index = function() return function() return 0 end end })
end
local json = require("json").encode      -- (the Pi's own writer, on one line)
local ffi = require "ffi"
local patch = require "patch"
local tx81z = require "tx81z"
local util = require "util"

local function hex(s, n)
  if type(s) ~= "string" then s = ffi.string(s, n) end
  return (s:gsub(".", function(c) return ("%02X"):format(c:byte()) end))
end
local function unhex(h) return (h:gsub("..", function(x) return string.char(tonumber(x, 16)) end)) end

local out = { maxes = maxes, rom = {}, tables = {}, sysex = {}, banks = {}, nearest = {} }

-- the ROM
local rom_tables = {}
for i, h in ipairs(require "voices_rom") do
  local bytes = unhex(h)
  local t = patch.to_table(bytes)
  rom_tables[i] = t
  out.rom[i] = { bytes = h, table = t, sysex = hex(patch.to_sysex(bytes, 1)) }
end
out.rom_bank = hex(assert(patch.to_bank(rom_tables, 1)))

-- tables: what each leaves out is INIT VOICE's
local E = {}            -- (an operator left as it is)
local cases = {
  {},
  { name = "ABC", algorithm = 32, feedback = 7, osc_sync = false, transpose = 24,
    lfo = { speed = 1, wave = "sample_hold", sync = false }, pitch_eg = { rates = { 1, 2, 3, 4 }, levels = { 5, 6 } },
    ops = { { level = 50, on = false, detune = -7, left_curve = "+exp", mode = "fixed", coarse = 31 }, E, E, E, E,
      { rates = { 10, 20, 30, 40 }, levels = { 99, 0, 99, 0 }, breakpoint = 99, velocity_sens = 7 } } },
  { name = "A NAME LONGER THAN TEN", ops = { E, { on = false }, E, { on = false }, E, E } },
  { name = "tab\there\127", transpose = -24 },
  { ops = { E, { wave = "W5" }, E, E, E, { eg_shift = 48, amount_velocity = 3 } } },    -- (an extension)
  { algorithm = 129 }, { algorithm = 128 }, { algorithm = 0 }, { transpose = 25 }, { feedback = 8 }, { osc_sync = 1 },
  { lfo = { wave = "ramp" } }, { name = 12 },
  { ops = { { detune = 8 }, E, E, E, E, E } }, { ops = { { coarse = 1.5 }, E, E, E, E, E } },
  { ops = { { left_curve = "lin" }, E, E, E, E, E } }, { ops = { { mode = 1 }, E, E, E, E, E } },
  { ops = { { left_curve = 2 }, E, E, E, E, E }, lfo = { wave = 5 } }, { lfo = { wave = 6 } },
  { ops = { { rates = { 100 } }, E, E, E, E, E } }, { ops = { { level = -1 }, E, E, E, E, E } },
  { pitch_eg = { levels = { 99, 99, 99, 100 } } },
}
for i, t in ipairs(cases) do
  local v, ext = patch.from_table(t)
  out.tables[i] = v and { table = t, bytes = hex(v, 156), ext = ext ~= nil } or { table = t, error = true }
end

-- SysEx: a ROM voice, then broken ones
local good = patch.to_sysex(unhex(out.rom[11].bytes), 3)
local function with(s, at, byte) return s:sub(1, at - 1) .. string.char(byte) .. s:sub(at + 1) end
local function resum(s) return with(s, 162, require("voices").checksum(s, 6, 155)) end
for _, data in ipairs({
  good,
  with(good, 162, (good:byte(162) + 1) % 128),          -- the checksum
  with(good, 2, 0x41),                                  -- not Yamaha's
  with(good, 6, 0x1C),                                  -- not a single voice
  resum(with(good, 7 + 134, 64)),                               -- algorithm 65 (a script's: kept)
  resum(with(good, 7 + 20, 15)),                                -- detune past 14
  resum(with(good, 7 + 145, 200)),                      -- a name byte past 127
  good:sub(1, 162),
}) do
  local v = patch.from_sysex(data)
  out.sysex[#out.sysex + 1] = v and { data = hex(data), bytes = hex(v, 156) } or { data = hex(data), error = true }
end

-- banks: files (the voice tests' banks: junk in spare bits, bare data,
-- wrong headers)
for i = 3, #arg do
  local f = assert(io.open(arg[i], "rb"))
  local data = f:read("*a")
  f:close()
  local list = patch.bank(data)
  local name = arg[i]:match("[^/]*$")
  out.banks[#out.banks + 1] = list and { name = name, data = hex(data), tables = { list[1], list[2] }, rebank = hex(assert(patch.to_bank(list, 1))) }
            or { name = name, data = hex(data), error = true }
end

-- a script's algorithm in a bank
do
  local t = { name = "SCRIPT", algorithm = 40 }
  out.script_bank = { table = t, bank = hex(assert(patch.to_bank({ t }, 1))) }
end

-- the nearest DX7 frequency of a TX81Z's
for _, x in ipairs({ 0.5, 0.71, 0.78, 0.87, 1, 1.41, 1.57, 2.82, 3.14, 7.07, 12.25, 25.95, 31.99, 40, 0.25 }) do
  local _, c, f = tx81z.nearest_dx7(0, x)
  out.nearest[#out.nearest + 1] = { mode = 0, x = x, coarse = c, fine = f }
end
for _, x in ipairs({ 1, 8, 10, 99, 100, 255, 1000, 2048, 9772, 32640 }) do
  local _, c, f = tx81z.nearest_dx7(1, x)
  out.nearest[#out.nearest + 1] = { mode = 1, x = x, coarse = c, fine = f }
end

-- voice tables as the Pi keeps them
out.normal = {}
local normal_cases = {}
for _, t in ipairs(cases) do normal_cases[#normal_cases + 1] = t end
local function op(o) return { o, E, E, E, E, E } end
for _, o in ipairs({
  { wave = "W5" }, { wave = 4 }, { wave = "W1" }, { wave = "noise" }, { wave = "noise", amount = 10 },
  { wave = "noise", amount = 100 }, { wave = "noise", slope = 3 }, { wave = "all", count = 0 },
  { wave = "res", centre = 16, width = 99, level = 80 }, { wave = "nothing" }, { wave = "nothing", amount = 5 },
  { wave = true }, { wave = 99 }, { amount = 5 },
  { amount_velocity = 7 }, { amount_velocity = 8 }, { amount_velocity = 0 },
  { tx81z = { mode = "ratio", coarse = 9 } }, { tx81z = { coarse = 4 } }, { tx81z = { mode = "ratio", coarse = 4, range = 2 } },
  { tx81z = { mode = "fixed", coarse = 8, fine = 2, range = 3 } }, { tx81z = { mode = "fixed" } },
  { tx81z = { mode = "dx7", coarse = 9 } }, { tx81z = { mode = "dx7" } }, { tx81z = { mode = "sine" } },
  { tx81z = { mode = "ratio", coarse = 64 } }, { tx81z = { mode = "ratio", fine = 16 } },
  { tx81z = { mode = "ratio", fudge = 1 } }, { tx81z = 3 },
  { eg_shift = 96 }, { eg_shift = 48 }, { eg_shift = 12 }, { eg_shift = 30 },
  { wave = "W2", eg_shift = 24, amount_velocity = 2, tx81z = { mode = "fixed", coarse = 1 }, on = false },
}) do normal_cases[#normal_cases + 1] = { ops = op(o) } end
-- and each field the schema has in the extension (schema.json's rows), at
-- its ends, and past them or not one of its choices: a new one is tried
-- here unasked. The voice's own at the top, and in OP1's table
do
  local f = assert(io.open(repo .. "/patch_editor/site/schema.json", "rb"))
  local schema = assert(require("json").decode(f:read("*a")))
  f:close()
  local function values(row)
    if row.type == "bool" then return { true, false, 1 } end
    if row.type == "number" then return { row.min, row.max, row.max + 1, row.min - 1 } end
    local list = row.values or row.choices
    return { list[1], list[2], list[#list], row.values and 7 or "nothing" }
  end
  for _, section in ipairs({ "op", "voice" }) do
    for _, row in ipairs(schema[section]) do
      for _, v in ipairs(schema.ext.at[row.path] and values(row) or {}) do
        local t = {}
        util.put(t, row.path, v)
        normal_cases[#normal_cases + 1] = { ops = op(t) }
        if section == "voice" then normal_cases[#normal_cases + 1] = t end
      end
    end
  end
  -- (both: the top's is the voice's)
  normal_cases[#normal_cases + 1] = { random_pitch = 0, ops = op({ random_pitch = 3, key_curve = 2 }) }
end
for _, t in ipairs(normal_cases) do
  local v, ext = patch.from_table(t)
  out.normal[#out.normal + 1] = v and { table = t, normal = patch.to_table(v, ext) } or { table = t, error = true }
end

-- a JSON file's TGs, as the Pi reads them
local perf = require "perffile"
local perfjson = require "perfjson"
local epiano = patch.to_table(unhex(out.rom[11].bytes))
local function voice(changes)
  local t = patch.to_table(unhex(out.rom[11].bytes))
  for k, v in pairs(changes or {}) do t[k] = v end
  return t
end
local onoff = voice()
onoff.ops[2].on = false
out.tgs = {}
for _, tg in ipairs({
  { voice_data = epiano },
  { voice_data = epiano, channel = 3, pan = 20, detune = -7, note_filter = { every = 2, offset = 1 },
    portamento = { mode = "full_time", time = 50 }, response = { velocity = "soft" }, mono = true, delay_ms = 12.5 },
  { voice_data = epiano, pan = 200, detune = -100, volume = 1.5, channel = 17, mono = 1, delay_ms = 300,
    portamento = { mode = "Full_Time" }, compressor = { enabled = "yes" }, device = 3 },
  { voice_data = epiano, channel = "omni", velocity_low = 0, response = { velocity = { 0, 64, 127 } } },
  { voice_data = epiano, channel = "OMNI" },
  { voice_data = epiano, bogus = 1, note_filter = { every = 2, bogus = 3 } },
  { voice_data = epiano, bank = 3, voice = 7, ops_on = 63 },
  { voice_data = onoff },
  { voice_data = onoff, ops_on = 63 },
  { voice_data = epiano, ops_on = 21 },
  { voice_data = voice({ algorithm = 129 }), pan = 10 },
  { voice_data = voice({ ops = op({ wave = "W5", tx81z = { mode = "fixed", coarse = 3 } }) }) },
  { voice_data = voice({ ops = op({ wave = "W5" }) }), ops = { [2] = { eg_shift = 24 } } },
  { voice_data = voice({ random_pitch = 5, pitch_eg_range = 2 }), ops = { [2] = { key_curve = 4 } } },
  { voice_data = voice({ random_pitch = 5 }), ops = { { random_pitch = 3, pitch_eg_velocity = true } } },
  { voice_data = voice({ random_pitch = 5, pitch_eg_range = 0.5, pitch_eg_velocity = true }) },
  { voice_data = out.rom[11].bytes:gsub("..", "%0 "):sub(1, -2), ops = { [3] = { wave = "W6" } }, ops_on = 62 },
  { voice_data = out.rom[11].bytes:gsub("..", "%0 "):sub(1, -2) },
  { voice_data = 12 },
  { channel = 2 },
}) do
  local p, _, warnings = perf.parse({ tg = { tg } }, 1)
  for i, w in ipairs(warnings) do warnings[i] = w:match("^(tg%[1%]%.voice_data):") or w end
  table.sort(warnings)
  -- (what the file has that is not understood, which the Pi's save puts back, the editor
  -- does not keep yet: notes/open.md)
  p.tg[1].kept, p.tg[1].voice_kept = nil, nil
  out.tgs[#out.tgs + 1] = { tg = tg, out = perfjson.tg(p.tg[1]), warnings = warnings }
end

-- the demo performance, read and exported by the Pi
do
  local f = assert(io.open(repo .. "/patch_editor/site/demo/performance.json", "rb"))
  local root = assert(perf.run(f:read("*a"), "performance.json"))
  f:close()
  local p = perf.parse(root, 8)
  out.demo = perfjson.text("performance", perfjson.performance(p, nil, 8, root.name))
end

-- the table waves' harmonics (waves.lua), as the editor builds their
-- tables: { wave, p1, p2, amps } at a few values of each parameter; a
-- morph wave's: { wave, p2, tables = { { amps, phases }, ... } } (p2 0 if it has none)
out.harmonics, out.morphs = {}, {}
do
  local waves = require "waves"
  local function values(q) return { q.min or 0, q.default, q.max, math.floor(((q.min or 0) + q.max) / 3) } end
  for _, w in ipairs(waves.List) do
    if w.tables then
      local b = waves.param(w, 2)
      for _, p2 in ipairs(b and values(b) or { 0 }) do
        local tables = {}
        for i, t in ipairs(w.tables) do
          local amps, phases = t(p2)
          tables[i] = { amps, phases }
        end
        out.morphs[#out.morphs + 1] = { wave = w.name, p2 = p2, tables = tables }
      end
    elseif w.harmonics then
      local a, b = waves.param(w, 1), waves.param(w, 2)
      for _, p1 in ipairs(values(a)) do
        for _, p2 in ipairs(values(b)) do
          out.harmonics[#out.harmonics + 1] = { wave = w.name, p1 = p1, p2 = p2, amps = w.harmonics(p1, p2) }
        end
      end
    end
  end
end

-- soft layers (layers.lua, as synth.lua asks it): { low, high, width, curve, first, gains }
-- of 0 to 127; gains nil: none
out.fades = {}
do
  local layers = require "layers"
  for _, curve in ipairs(layers.Names) do
    for _, r in ipairs { { 0, 59, 12, 0 }, { 60, 127, 13, 0 }, { 40, 50, 64, 0 }, { 60, 60, 1, 0 }, { 0, 127, 20, 0 },
                         { 64, 127, 40, 1 }, { 1, 127, 9, 1 }, { 100, 30, 25, 1 }, { 1, 127, 0, 1 } } do
      local low, high, width, first = unpack(r)
      local t = width > 0 and layers.gains(function(v) return layers.range(v, low, high, width, curve, first) end) or nil
      local gains
      if t then
        gains = {}
        for v = 0, 127 do gains[v + 1] = t[v] end
      end
      out.fades[#out.fades + 1] = { low = low, high = high, width = width, curve = curve, first = first, gains = gains }
    end
  end
end

io.write(json(out), "\n")
