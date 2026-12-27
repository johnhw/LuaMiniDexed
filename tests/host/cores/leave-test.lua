-- leave-test.lua (cores-test.sh): a soundfont that the TGs have left with their synth (cores.put) is given
-- back once it has been kept, and one that comes back sooner has it at once. The real cores.lua, synthcore.lua,
-- prepare.lua and fonts.lua, on an engine that is only numbers.
package.path = "lua/?.lua;cores/square/lua/?.lua;cores/sampler/lua/?.lua;" .. package.path
local ffi = require "ffi"

local clock, warned, room = 0, 0, true
local opened, closed = {}, {}
local core_of, font_of = { 1, 1 }, { 0, 0 }     -- each TG's synth now, and its sampler's font, as the C++ keeps it
local texts = {}
local function C(s)
  texts[s] = texts[s] or ffi.new("char[?]", #s + 1, s)
  return ffi.cast("const char *", texts[s])
end
local Cores = { "square", "sampler" }
local Names = { { "attack" }, { "font.file", "font.bank", "font.program" } }
package.loaded.native = {
  md_core_name = function(n) return Cores[n] and C(Cores[n]) or nil end,
  md_voice_param_name = function(c, n) local s = Names[c][n + 1] return s and C(s) or nil end,
  md_tg_max = function() return 2 end,
  md_tg_core_set = function(tg, c) if not room then return 0 end core_of[tg] = c return 1 end,
  md_tg_voice_params = function(tg, v) if core_of[tg] == 2 then font_of[tg] = v[0] end end,
  md_tg_voice_param = function(tg, n, v) if core_of[tg] == 2 and n == 0 then font_of[tg] = v end end,
  md_font_clear = function() end,
  md_font_open = function(path) opened[#opened + 1] = ffi.string(path) return #opened end,
  md_font_step = function() return 1 end,
  md_font_close = function(n)
    for tg = 1, 2 do if font_of[tg] == n then return 0 end end
    closed[#closed + 1] = n
    return 1
  end,
  md_font_error = function() return C "" end,
}
package.loaded.fault = { clock = function() return clock end, warn = function() warned = warned + 1 end,
  call = function(_, f, ...) return pcall(f, ...) end }
package.loaded.trace = { write = function() end }
package.loaded.config = {}
package.loaded.menu = { message = function() end }
package.loaded.filelist = { read = function() return {} end, title = function(s) return s end }
package.loaded.notemod = setmetatable({ tick = function() end }, { __index = dofile("lua/notemod.lua") })

local cores = require "cores"
local states = { {}, {} }
local S = { heard = { {}, {} }, display_changed = function() end }
cores.voice(S, { state = function(tg) return states[tg] end, no_tg = function() return nil, "no" end, changed = function() end })
local square, sampler = cores.by.square, cores.by.sampler

local failed = false
local function check(ok, what)
  print((ok and "ok: " or "FAILED: ") .. what)
  failed = failed or not ok
end
local function run(ms) for _ = 1, ms / 10 do clock = clock + 10000 sampler.tick() end end

local function play(tg)
  local voice = require("corespec").read_voice(sampler.spec, { name = "x", font = { file = "big.sf2" } }, {})
  assert(sampler.functions.voice_paste(tg, { synth = "sampler", voice = voice }))
end
for tg = 1, 2 do
  cores.put(tg, sampler)
  play(tg)
end
run(2000)
check(#opened == 1 and font_of[1] == 1 and font_of[2] == 1, "two TGs have a soundfont")
room = false
check(cores.put(1, square) == nil and #closed == 0, "no memory for another synth")
play(1)
check(font_of[1] == 1, "the TG has it still")
room = true
cores.put(1, square)
check(font_of[1] == 0 and font_of[2] == 1, "a TG goes to another synth, and leaves the font")
run(600000)
check(#closed == 0, "kept while the other has it")
cores.put(2, square)
run(30000)
cores.put(1, sampler)
play(1)
check(#opened == 1 and font_of[1] == 1, "back within the minute: there at once")
cores.put(1, square)
run(61000)
check(#closed == 1, "nobody has it for a minute: its memory is given back")
cores.put(1, sampler)
play(1)
run(2000)
check(#opened == 2 and font_of[1] == 2, "and it is read again for one that comes back later")
check(warned == 0, "no problem said")
os.exit(failed and 1 or 0)
