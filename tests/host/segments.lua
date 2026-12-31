-- The real driver and scheduler callback, with a clock and wire we control.
package.path = arg[1] .. "/src/lua/?.lua"
local loaded = package.loaded
local writes, now, broken, owner, release, refresh, warnings = {}, 0, false, nil, nil, nil, 0
loaded.i2c = { write = function(a, bytes)
  if broken then return nil, "no answer" end
  writes[#writes + 1] = { a, type(bytes) == "string" and bytes or string.char(unpack(bytes)) }
  return true
end }
loaded.sched = { now = function() return now end, every = function(_, fn)
  refresh = fn
  return { cancel = function() refresh = nil end }
end }
loaded.sched.own = loaded.sched
loaded.hooks = { on_release = function(_, fn) release = fn end, owner_now = function() return owner end }
loaded.fault = { problems = {}, call = function(_, fn, ...) fn(...) return true end,
                 warn = function() warnings = warnings + 1 end }
local cfg = { display = { type = "none" }, sound = {} }
loaded.config = { current = cfg }
local r = { label = "Volume", p = { min = 0, max = 127 }, value = 64 }
loaded.menu = { target_value = function() return r end, current = function() return { name = r.label } end,
  value = function() return r end, tg = function() return 2 end }
loaded.display = { edit = function() end }
loaded.synth = { get = function() return 32 end }
loaded.performance = { current = function() return 42 end, loading = function() return false end,
                       busy = function() return false end }
loaded.tempo = { bpm = function() return 120.5 end }
loaded.record = { status = function() return { state = "idle" } end }
local segments = require "segments"
local board = require "segments.board"
local number = require("segments.format").number
local function eq(a, b)
  assert(a == b, ("got %q, expected %q"):format(tostring(a), tostring(b)))
end
for _, s in ipairs { { digits = 3 }, { brightness = -1 }, { address = 0x69 },
    { digits = 8, address = 0x77 }, { kind = "unknown" }, { map = {0,1,1,2} } } do
  assert(not board.valid { s })
end
assert(not board.valid { { digits = 8 }, { address = 0x71 } })
assert(board.valid { { digits = 8, second = 0x73 }, { address = 0x71 } })
for _, kind in ipairs { "seven", "alpha" } do
  for _, n in ipairs { 2, 4, 8 } do
    writes = {}
    local d = assert(segments.open { digits = n, kind = kind })
    assert(d:text("12.345678"):flush())
    eq(#writes, n == 8 and 8 or 4)
    eq(writes[1][2]:byte(), 0x21)
    eq(writes[2][2]:byte(), 0xe5)
    eq(writes[4][2]:byte(), 0x81)
    local frame = writes[3][2]
    eq(#frame, 17)
    eq(frame:byte(1), 0)
    eq(frame:byte(2), 6)
    if kind == "seven" then
      eq(frame:byte(4), 0xdb)
      eq(frame:byte(6), 0)
      if n >= 4 then eq(frame:byte(8), 0x4f) end
    else
      eq(frame:byte(5), 0x40)
      if n >= 4 then eq(frame:byte(6), 0x8f) end
    end
    if n == 8 then eq(writes[7][1], 0x71) eq(writes[7][2]:byte(2), kind == "seven" and 0x6d or 0xed) end
    local count = #writes
    assert(d:flush())
    eq(#writes, count)
    assert(not d:raw(n + 1, 1))
    assert(not d:brightness(16))
    if kind == "seven" and n >= 4 then
      assert(d:colon(true):flush())
      eq(writes[#writes][2]:byte(6), 2)
    else assert(not d:colon(true)) end
  end
end
local custom = assert(segments.open { digits = 2, map = { 7, 0 } })
assert(custom:hex(255):flush())
eq(writes[#writes - 1][2]:byte(16), 0x71)
eq(number(64, 2, {}, r.p), "50")
eq(number(127, 2, {}, r.p), "99")
eq(number(255, 2, { format = "hex" }), "FF")
eq(number(256, 2, { format = "hex" }), "--")
eq(number(-12, 2, {}), "--")
eq(number(-3, 2, {}), "-3")
eq(number(1, 2, { format = "normalised" }, { min = 0, max = 2 }), "50")
eq(number(120.5, 4, {}), "120.5")
eq(number(12, 4, { zeros = true }), "0012")

local function tick(ms) now = now + ms * 1000 refresh() end
local function first()
  for i = #writes, 1, -1 do if #writes[i][2] == 17 then return writes[i][2]:byte(2) end end
end
cfg.display.segments = { {} }
segments.start(cfg)
tick(40)
eq(first(), board.glyph(false, "V"))
tick(600)
eq(first(), 0)
r.label = "Cutoff"
tick(40)
eq(first(), board.glyph(false, "C"))
r.value = 100
tick(40)
eq(first(), 0)
assert(segments.status(42))
tick(40)
eq(first(), 0x66)
tick(1600)
eq(first(), 0)
owner = "one"
local held = assert(segments.take(1))
held:text("8888")
tick(40)
eq(first(), 0x7f)
owner = "two"
assert(not segments.take(1) and not segments.release(1))
release("one")
assert(not held:flush())
tick(40)
eq(first(), 0)
broken = true
segments.message("TEST", 5000)
tick(40)
tick(2000)
eq(warnings, 1)
broken = false
local count = #writes
tick(100)
eq(#writes, count)
tick(2000)
eq(#writes, count + 4)
eq(writes[count + 1][2]:byte(), 0x21)
cfg.display.segments = nil
segments.start(cfg)
eq(refresh, nil)

-- Asking about an unknown address must not write until a positive answer.
local steps = require "pinsafe.steps"
local values = { ["display.type"] = "none", ["sound.master_volume"] = 50 }
local preview, changes = false, 0
local env = { get = function(k) return values[k] end,
  set = function(k, v) changes = changes + 1 values[k] = v return true end,
  segment_addresses = function() return { 0x27, 0x70 } end,
  segment_test = function(_, on) preview = on return true end }
local list = steps.build(env)
local step = list[#list - 2]
eq(step.title, "LED 0x70")
step:start()
step:again()
eq(changes, 0)
eq(step:yes(), false)
eq(preview, true)
step:again()
eq(values["display.segments"][1].kind, "alpha")
step:finish()
eq(preview, false)
eq(values["display.segments"], nil)
step:start()
step:yes()
step:yes()
step:finish()
eq(values["display.segments"][1].address, 0x70)
-- Independent views of the same number, including a number with a point,
-- and restoration after an idle power loss (no intervening NACK).
local view = require "segments.view"
local function picture(s)
  local d = assert(segments.open(s))
  local v = { device = d, settings = s }
  view.draw(v, 0)
  return v.text
end
eq(picture { mode = "voice" }, "  32")
eq(picture { mode = "performance" }, "  42")
eq(picture { mode = "tempo" }, "120.5")
eq(picture { mode = "status", digits = 2 }, "01")
eq(picture { mode = "name", target = "tg1.cutoff" }, "Cut")
eq(picture { digits = 8, kind = "alpha" }, "Cut  100")
loaded.display.edit = function() return { label = "Pan", value = 6 } end
eq(picture { digits = 2 }, "06")
eq(picture { digits = 2, target = "tg1.cutoff", format = "hex" }, "64")
loaded.display.edit = function() end
cfg.display.segments = { { mode = "tg", idle_ms = 100, dim = 1 } }
segments.start(cfg)
tick(40)
tick(150)
eq(writes[#writes][2]:byte(), 0xe1)
count = #writes
tick(500)
eq(#writes, count)
tick(10000)
eq(#writes, count + 4)
cfg.display.segments = nil
segments.start(cfg)
eq(writes[#writes][2]:byte(), 0x80)
