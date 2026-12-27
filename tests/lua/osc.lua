-- Test of OSC (lua/osc.lua): parsing every argument type and bundles,
-- making messages, and what the addresses do: MIDI, settings (in their
-- units and 0-1), actions, the tempo, answers, osc.map's controls and the
-- osc.message hook. The packets go to osc.handle as the socket would give
-- them (QEMU's network does not receive). Run with the console command
-- "test osc".
--
-- Each check logs a line only if it fails; the hash covers every check's
-- name and result, so it changes if any check does.

local osc = require "osc"
local config = require "config"
local hooks = require "hooks"
local actions = require "actions"
local targets = require "targets"
local tempo = require "tempo"
local hash = require "tests.hash"

local M = {}

local function be32(v)
  v = v % 4294967296
  return string.char(math.floor(v / 16777216) % 256, math.floor(v / 65536) % 256,
         math.floor(v / 256) % 256, v % 256)
end
local function pad(s) return s .. ("\0"):rep(4 - #s % 4) end

-- A message of raw parts: address, type tags (without ","), the data
local function raw(address, types, data)
  return pad(address) .. pad("," .. types) .. (data or "")
end

local function bundle(...)
  local t = { "#bundle\0", be32(0), be32(1) }
  for _, m in ipairs { ... } do t[#t + 1] = be32(#m) .. m end
  return table.concat(t)
end

function M.run(log)
  local h = hash.new()
  local count, failed = 0, 0
  local function check(name, got, want)
    count = count + 1
    local ok = got == want
    if not ok then
      failed = failed + 1
      log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
    h:add(name):add(tostring(got))
  end
  local function near(a, b) return type(a) == "number" and math.abs(a - b) < 1e-4 end

  -- 1. Parsing
  local m = osc.parse(osc.message("/a/b", 1, -2, 0.5, "hi", true, false))
  check("round trip: one message", m and #m, 1)
  m = m[1]
  check("address", m.address, "/a/b")
  check("types", m.types, "iifsTF")
  check("int", m.args[1], 1)
  check("negative int", m.args[2], -2)
  check("float", m.args[3], 0.5)
  check("a whole float", osc.parse(osc.message("/f", osc.float(2)))[1].types, "f")
  check("string", m.args[4], "hi")
  check("true", m.args[5], true)
  check("false", m.args[6], false)
  check("count", m.args.n, 6)

  local blob = be32(3) .. "xyz\0"
  local h64 = be32(1) .. be32(2)                                        -- 2^32 + 2
  local d64 = be32(0x3FF80000) .. be32(0)                       -- 1.5
  local midi = string.char(0, 0x90, 60, 100)
  m = osc.parse(raw("/t", "bhdmNIc", blob .. h64 .. d64 .. midi .. be32(65)))
  m = m and m[1]
  check("blob", m and m.args[1], "xyz")
  check("int64", m and m.args[2], 4294967298)
  check("double", m and m.args[3], 1.5)
  check("midi", m and table.concat(m.args[4], ","), "0,144,60,100")
  check("nil", m and m.args[5], nil)
  check("impulse", m and m.args[6], true)
  check("char", m and m.args[7], "A")
  check("args.n with a nil", m and m.args.n, 7)
  check("no type tags", osc.parse(pad("/x"))[1].args.n, 0)

  local b = osc.parse(bundle(osc.message("/one", 1), bundle(osc.message("/two", 2))))
  check("bundle in a bundle", b and #b, 2)
  check("bundle order", b and (b[1].address .. b[2].address), "/one/two")

  check("not a multiple of 4", osc.parse("/ab"), nil)
  check("not an address", osc.parse(pad("ab")), nil)
  check("unknown type", osc.parse(raw("/x", "Q")), nil)
  check("cut short", osc.parse(raw("/x", "i")), nil)
  check("blob too long", osc.parse(raw("/x", "b", be32(100))), nil)
  check("bundle element cut short", osc.parse("#bundle\0" .. be32(0) .. be32(1) .. be32(64)), nil)

  -- 2. MIDI: as from the device "osc"
  local heard = {}
  local function listen(point)
    hooks.on(point, function(...)
      local a = { ... }
      local msg = a[#a]
      heard[#heard + 1] = point:sub(6) .. " " .. table.concat(a, " ", 1, #a - 1) .. " " .. msg.device
      return true               -- used up: the TGs do not play it
    end, { owner = "t_osc", name = point })
  end
  for _, p in ipairs { "midi.note_on", "midi.note_off", "midi.cc", "midi.program",
           "midi.pitch_bend", "midi.aftertouch", "midi.poly_aftertouch" } do
    listen(p)
  end
  local function send(address, ...) osc.handle(osc.message(address, ...)) end
  local function sent(...)
    heard = {}
    send(...)
    return table.concat(heard, "; ")
  end
  check("note", sent("/midi/note", 1, 60, 100), "note_on 1 60 100 osc")
  check("note, default velocity", sent("/midi/note", 2, 61), "note_on 2 61 100 osc")
  check("note, float velocity", sent("/midi/note", 1, 60, 0.5), "note_on 1 60 64 osc")
  check("note, velocity 0", sent("/midi/note", 1, 60, 0), "note_off 1 60 0 osc")
  check("note_off", sent("/midi/note_off", 16, 60), "note_off 16 60 0 osc")
  check("cc, an int", sent("/midi/cc", 1, 74, 99), "cc 1 74 99 osc")
  check("cc, a float", sent("/midi/cc", 1, 74, 0.25), "cc 1 74 32 osc")
  check("cc, past the top", sent("/midi/cc", 1, 74, 300), "cc 1 74 127 osc")
  check("program", sent("/midi/program", 3, 5), "program 3 5 osc")
  check("bend, a float", sent("/midi/bend", 1, osc.float(-1)), "pitch_bend 1 -8192 osc")
  check("bend, an int", sent("/midi/bend", 1, 100), "pitch_bend 1 100 osc")
  check("aftertouch", sent("/midi/aftertouch", 1, osc.float(1)), "aftertouch 1 127 osc")
  check("poly aftertouch", sent("/midi/poly_aftertouch", 1, 60, 50), "poly_aftertouch 1 60 50 osc")
  heard = {}
  osc.handle(raw("/midi/raw", "m", string.char(0, 0xB1, 7, 90)))
  check("raw, an m", table.concat(heard), "cc 2 7 90 osc")
  check("raw, ints", sent("/midi/raw", 0xC0, 9), "program 1 9 osc")
  check("channel 0: not taken", sent("/midi/note", 0, 60), "")
  check("bundle: both", (function()
    heard = {}
    osc.handle(bundle(osc.message("/midi/cc", 1, 1, 10), osc.message("/midi/cc", 1, 1, 20)))
    return table.concat(heard, "; ")
  end)(), "cc 1 1 10 osc; cc 1 1 20 osc")

  -- 3. Settings
  local cutoff = targets.find("tg1.cutoff")
  local saved_cutoff, saved_cutoff2 = cutoff.get(1), targets.find("tg2.cutoff").get(2)
  send("/tg/1/cutoff", 70)
  check("a TG setting", cutoff.get(1), 70)
  send("/tg/1/cutoff/norm", 0.5)
  check("0-1 over its range", cutoff.get(1), 50)
  send("/tg/1/cutoff", 33.3)            -- (a fader in the setting's own units)
  check("a float, to a whole number", cutoff.get(1), 33)
  send("/tg/all/cutoff", 40)
  check("every TG", targets.find("tg2.cutoff").get(2), 40)
  send("/tg/*/cutoff", 41)
  check("every TG (*)", targets.find("tg2.cutoff").get(2), 41)
  send("/tg/1/cutoff", saved_cutoff)
  send("/tg/2/cutoff", saved_cutoff2)
  local level = targets.find("tg1.op3.level")
  local saved_level = level.get(1)
  send("/tg/1/op3/level", 50)
  check("a voice parameter, by segments", level.get(1), 50)
  send("/tg/1/op3.level", 51)
  check("a voice parameter, dotted", level.get(1), 51)
  send("/tg/1/op3/level", saved_level)
  local rlevel = targets.find("reverb.level")
  local saved_rlevel = rlevel.get()
  send("/param/reverb/level/norm", osc.float(1))
  check("an effect's, 0-1", rlevel.get(), rlevel.max)
  send("/param/reverb/level", saved_rlevel)
  check("an effect's, back", near(rlevel.get(), saved_rlevel), true)
  -- (a range in octaves: the middle is the geometric one, as a CC's)
  local low = targets.find("eq.low_freq")
  local saved_low, middle = low.get(), (low.min * low.max) ^ 0.5
  send("/param/eq/low_freq/norm", osc.float(0.5))
  check("a frequency's middle", math.abs(low.get() / middle - 1) < 0.02, true)
  send("/param/eq/low_freq", saved_low)
  -- a switch and a choice from numbers (a surface's toggle: 1/0, 1.0/0.0)
  local mono, saved_mono = targets.find("tg1.mono"), targets.find("tg1.mono").get(1)
  send("/tg/1/mono", 1)
  check("a switch, int 1", mono.get(1), true)
  send("/tg/1/mono", 0)
  check("a switch, int 0", mono.get(1), false)
  send("/tg/1/mono", osc.float(1))
  check("a switch, float 1", mono.get(1), true)
  send("/tg/1/mono", 0.25)
  check("a switch, float below 0.5", mono.get(1), false)
  send("/tg/1/mono", true)
  check("a switch, true", mono.get(1), true)
  send("/tg/1/mono", saved_mono)
  local pmode = targets.find("tg1.portamento.mode")
  local saved_pmode, choices = pmode.get(1), pmode.row.choices
  send("/tg/1/portamento/mode", 1)
  check("a choice, its place", pmode.get(1), choices[2])
  send("/tg/1/portamento/mode", osc.float(0))
  check("a choice, a float", pmode.get(1), choices[1])
  send("/tg/1/portamento/mode", 9)
  check("a choice, no such place", pmode.get(1), choices[1])
  send("/tg/1/portamento/mode", saved_pmode)
  -- (a voice's and an effect's too: they reached the first two only)
  for _, x in ipairs { { "tg1.voice.lfo.wave", "/tg/1/voice/lfo/wave" }, { "delay.sync_left", "/param/delay/sync_left" } } do
    local t = targets.find(x[1])
    local was = t.get(1)
    for _, v in ipairs { 0, 0.5, 1 } do
      send(x[2], osc.float(v))
      check(("%s, a float: %g"):format(x[1], v), t.get(1), math.floor(v * t.max + 0.5))
    end
    send(x[2], osc.float(1))
    send(x[2] .. "/norm", osc.float(0))
    check(x[1] .. "/norm", t.get(1), 0)
    send(x[2], 2)
    check(x[1] .. ", its place", t.get(1), 2)
    send(x[2], osc.float(3))
    check(x[1] .. ", its place as a float", t.get(1), 3)
    t.set(1, was)
  end

  -- ... of two synths that have one of the same name: each TG's in its own range
  local real = { targets.find, targets.at }
  local became = {}
  local function variant(max, value)
    return { name = "depth", per_tg = true, min = 0, max = max, get = function() return value end,
             set = function(tg, v) became[tg] = v return true end }
  end
  local first, second = variant(10, 4), variant(200, 50)
  first.variants = {}
  targets.find = function(path)
    local n = tonumber(path:match("^tg(%d+)%."))
    if not n then return first end
    local t = {}
    for k, v in pairs(n == 1 and second or first) do t[k] = v end
    t.tg, t.variants = n, {}
    return t
  end
  targets.at = function(t, tg) return tg == 1 and second or first end
  local answer
  local send__ = osc.send
  osc.send = function(_, _, _, v) answer = v return true end
  osc.handle(osc.message("/get/tg/all/depth/norm"), 1, 9001)
  send("/tg/all/depth/norm", 0.5)
  osc.send, targets.find, targets.at = send__, real[1], real[2]
  check("two synths: get 0-1 of all is TG 1's", answer, 0.25)
  check("two synths: 0-1 for all", tostring(became[1]) .. " " .. tostring(became[2]), "100 5")

  -- 4. Answers (osc.send caught)
  local answers = {}
  local send_ = osc.send
  osc.send = function(ip, port, address, ...)
    answers[#answers + 1] = ("%s:%d %s %s"):format(tostring(ip), port, address,
                     table.concat({ tostring((...)) }, " "))
    return true
  end
  osc.handle(osc.message("/get/tg/1/cutoff"), 1234, 9001)
  check("get", answers[1], ("1234:9001 /tg/1/cutoff %s"):format(tostring(saved_cutoff)))
  osc.handle(osc.message("/ping"), 1234, 9001)
  check("ping", answers[2], "1234:9001 /pong nil")
  osc.reply_port = 9000
  osc.handle(osc.message("/get/tg/1/cutoff/norm"), 1234, 9001)
  check("get 0-1, to the reply port", answers[3], ("1234:9000 /tg/1/cutoff/norm %s"):format(
    tostring(saved_cutoff / 99)))
  osc.reply_port = 0
  osc.send = send_

  -- 5. Actions and the tempo
  local ran = {}
  hooks.current = "t_osc"
  actions.register("t_act", function(amount) ran[#ran + 1] = tostring(amount) end)
  hooks.current = nil
  send("/action/t_act")
  send("/action/t_act", osc.float(1))
  send("/action/t_act", osc.float(0))           -- let go: nothing
  send("/action/t_act/7")
  send("/action", "t_act:9")
  check("actions", table.concat(ran, " "), "nil nil 7 9")
  local bpm = tempo.bpm()
  send("/tempo/bpm", 93)
  check("tempo", tempo.bpm(), 93)
  local unknown0 = osc.counts.unknown
  send("/tempo/bpm", 0 / 0)
  check("tempo: NaN refused", tempo.bpm(), 93)
  check("tempo: NaN is not those arguments", osc.counts.unknown - unknown0, 1)
  tempo.set_bpm(bpm)

  -- 6. osc.map: controls of the user's
  ran = {}
  osc.map["/1/fader1"] = { target = "tg1.cutoff", norm = true }
  osc.map["/1/rotary1"] = { cc = 71, channel = 2 }
  osc.map["/1/push1"] = { note = 48 }
  osc.map["/1/push2"] = { action = "t_act:3" }
  osc.map["/1/xy"] = function(args) ran[#ran + 1] = args[1] + args[2] end
  send("/1/fader1", osc.float(1))
  check("map: a setting", cutoff.get(1), 99)
  send("/tg/1/cutoff", saved_cutoff)
  check("map: a CC", sent("/1/rotary1", 0.5), "cc 2 71 64 osc")
  check("map: a note, pressed", sent("/1/push1", osc.float(1)), "note_on 1 48 127 osc")
  check("map: a note, let go", sent("/1/push1", osc.float(0)), "note_off 1 48 0 osc")
  check("map: a note, an int press", sent("/1/push1", 1), "note_on 1 48 100 osc")
  send("/1/push1", 0)
  send("/1/push2", 1)
  send("/1/push2", 0)
  send("/1/xy", 0.25, 0.5)
  check("map: an action, a function", table.concat(ran, " "), "3 0.75")
  osc.map["/midi/cc"] = { cc = 1 }              -- the map before the built-in ones
  check("map first", sent("/midi/cc", 1, 74, 99), "cc 1 1 1 osc")
  osc.map["/midi/cc"] = nil

  -- ... what is held is let go when the network goes, or the socket closes
  local function hold()
    send("/midi/note", 1, 60, 100)
    send("/midi/note", 1, 62, 100)
    send("/midi/note_off", 1, 62)
    send("/midi/cc", 2, 64, 127)
    send("/midi/cc", 2, 1, 90)
    osc.handle(raw("/midi/raw", "m", string.char(0, 0x92, 70, 90)))
    heard = {}
  end
  hooks.run("net.down")                 -- (what the checks above left on)
  hold()
  hooks.run("net.down")
  local gone = "note_off 1 60 0 osc; cc 2 64 0 osc; note_off 3 70 0 osc"
  check("the network down: let go", table.concat(heard, "; "), gone)
  heard = {}
  hooks.run("net.down")
  check("once", table.concat(heard, "; "), "")
  hold()
  local net = config.current.network
  osc.handle_ = -1                      -- (as if open)
  osc.configure({ network = { osc = false, osc_port = net.osc_port, osc_reply_port = 0 } })
  check("OSC off: let go", table.concat(heard, "; "), gone)
  osc.configure(config.current)

  -- 7. The osc.message hook: true, used up
  hooks.on("osc.message", function(address, args)
    if address == "/midi/note" then return true end
  end, { owner = "t_osc", name = "eat" })
  check("hook: used up", sent("/midi/note", 1, 60), "")
  check("hook: the others go on", sent("/midi/cc", 1, 74, 1), "cc 1 74 1 osc")

  -- 8. Unknown: counted, nothing done
  local unknown = osc.counts.unknown
  send("/no/such")
  send("/midi/cc", "x")
  send("/tg/x/cutoff", 1)
  check("unknown", osc.counts.unknown - unknown, 3)
  local errors = osc.counts.errors
  osc.handle("/ab")
  check("a bad packet counted", osc.counts.errors - errors, 1)

  -- Clean up
  for k in pairs(osc.map) do osc.map[k] = nil end
  hooks.release("t_osc")
  check("the test's action gone", actions.run("t_act") and true or false, false)

  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
