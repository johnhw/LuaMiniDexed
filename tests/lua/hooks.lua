-- Test of the hook registry (lua/hooks.lua), user scripts and their SysEx
-- upload (lua/scripts.lua) and the MIDI hook points (lua/midi.lua). Run
-- with the console command "test hooks".
--
-- Each check logs a line only if it fails; the hash covers every check's
-- name and result, so it changes if any check does.
-- lualint: globals test_spin test_runs test_log (its scripts set them)

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local events = require "events"
local hooks = require "hooks"
local scripts = require "scripts"
local hash = require "tests.hash"

local M = {}

-- Injects a message on umidi1 and handles it at once
local function inject(...)
  local bytes = { ... }
  local buf = ffi.new("uint8_t[?]", #bytes, bytes)
  assert(native.md_midi_inject("umidi1", buf, #bytes, 0) ~= 0)
  events.drain()
end

-- The SysEx messages of tools/lua-sysex.py, made here
local function num(v, k)
  local t = {}
  for i = 0, k - 1 do t[#t + 1] = bit.band(bit.rshift(v, 7 * i), 0x7F) end
  return t
end
local function cat(...)
  local t = {}
  for _, part in ipairs { ... } do
    for _, b in ipairs(part) do t[#t + 1] = b end
  end
  return t
end
local Header = { 0xF0, 0x7D, 0x4D, 0x44 }
local function pack(s)
  local t = {}
  for i = 1, #s, 7 do
    local high, group = 0, {}
    for k = 0, 6 do
      local b = s:byte(i + k)
      if not b then break end
      high = bit.bor(high, bit.lshift(bit.rshift(b, 7), k))
      group[#group + 1] = bit.band(b, 0x7F)
    end
    t[#t + 1] = high
    for _, b in ipairs(group) do t[#t + 1] = b end
  end
  return t
end
local function bytes_of(s)
  local t = {}
  for i = 1, #s do t[i] = s:byte(i) end
  return t
end
local function fnv(s)
  local h = 2166136261
  for i = 1, #s do
    h = bit.bxor(h, s:byte(i)) % 4294967296
    h = (h * 403 + (h % 256) * 16777216) % 4294967296
  end
  return h
end
local function sysex(t, device)
  local buf = ffi.new("uint8_t[?]", #t, t)
  return scripts.sysex(device or "test", buf, #t, 0)
end
local function upload(name, source, chunk, flags, wrong_hash)
  local st = { sysex(cat(Header, { 1, flags or 0 }, num(#source, 3), bytes_of(name), { 0xF7 })) }
  local seq = 0
  for i = 1, #source, chunk do
    st[#st + 1] = sysex(cat(Header, { 2 }, num(seq, 2), pack(source:sub(i, i + chunk - 1)), { 0xF7 }))
    seq = seq + 1
  end
  local h = fnv(source)
  if wrong_hash then h = (h + 1) % 4294967296 end
  st[#st + 1] = sysex(cat(Header, { 3 }, num(h, 5), { 0xF7 }))
  return table.concat(st, ",")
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

  -- 1. The registry: order, replacing by name, owners, errors
  for _, p in ipairs { "t.a", "t.b", "t.c", "t.s", "t.x", "t.slow" } do hooks.point(p) end
  do    -- a point nothing runs is warned of (a typo), and taken all the same
    local fault = require "fault"
    local problems = fault.problem_count
    local fn = function() end
    hooks.on("t.typo", fn, { owner = "t" })
    hooks.on("t.typo", function() end, { owner = "t" }) -- once only
    hooks.on("midi.pitch_bend", fn, { owner = "t" })    -- a built-in point
    hooks.point("t.mine")
    hooks.on("t.mine", fn, { owner = "t" })                     -- declared
    hooks.run("t.ran")
    hooks.on("t.ran", fn, { owner = "t" })                      -- run before
    local last = fault.problems[#fault.problems]
    check("unknown point warned", fault.problem_count - problems, 1)
    check("warning names it", last and last.text:find("t: t.typo: no such hook point", 1, true) ~= nil, true)
    check("unknown point taken", #hooks.lists["t.typo"], 2)
    hooks.remove_owner("t")
  end
  do    -- true ends the run at a "used" point, and means nothing at a "tell" one
    local n = 0
    local function used() n = n + 1 return true end
    for _, kind in ipairs { "used", "tell" } do
      hooks.point("t." .. kind, kind)
      hooks.on("t." .. kind, used, { owner = "t", name = "1" })
      hooks.on("t." .. kind, function() return used() end, { owner = "t", name = "2" })
      n = 0
      check(kind .. ": run", hooks.run("t." .. kind), kind == "used" and true or nil)
      check(kind .. ": handlers run", n, kind == "used" and 1 or 2)
    end
    for _, p in ipairs { "performance.save", "midi.panic", "tick" } do
      check(p .. " only tells", hooks.Points[p], "tell")
    end
    hooks.remove_owner("t")
  end
  local out = {}
  local function rec(s) return function() out[#out + 1] = s end end
  hooks.on("t.a", rec("b"), { name = "b", order = 5, owner = "o1" })
  hooks.on("t.a", rec("a"), { name = "a", order = -1, owner = "o1" })
  hooks.on("t.a", rec("c"), { name = "c", owner = "o2" })
  hooks.on("t.a", rec("c2"), { name = "c", owner = "o2" })      -- replaces c
  hooks.on("t.a", rec("d"), { name = "c", owner = "o1" })               -- other owner
  hooks.run("t.a")
  check("order", table.concat(out, " "), "a c2 d b")
  hooks.remove_owner("o1")
  out = {}
  hooks.run("t.a")
  check("remove owner", table.concat(out, " "), "c2")
  check("off", hooks.off("t.a", "c"), true)
  check("empty point has no list", hooks.lists["t.a"], nil)
  local shared = rec("s")                       -- (one function, two scripts')
  hooks.on("t.a", shared, { owner = "o1" })
  hooks.on("t.a", shared, { owner = "o2" })
  hooks.on("t.a", shared, { owner = "o2" })     -- (the same again: replaces it)
  check("one function, two scripts'", #hooks.lists["t.a"], 2)
  hooks.off("t.a", shared, "o2")
  check("off takes the script's own", #hooks.lists["t.a"] .. hooks.lists["t.a"][1].owner, "1o1")
  hooks.off("t.a", shared, "o2")
  check("off by function: anyone's if it has none", hooks.lists["t.a"], nil)

  out = {}
  hooks.on("t.b", function() error("boom") end, { name = "bad", owner = "t" })
  hooks.on("t.b", function(x) out[#out + 1] = x; return "used" end, { name = "ok", owner = "t" })
  hooks.on("t.b", rec("never"), { name = "late", owner = "t", order = 9 })
  local errors = hooks.errors
  check("error: run goes on", hooks.run("t.b", "x"), "used")
  check("error counted", hooks.errors - errors, 1)
  check("error: handler removed", #hooks.lists["t.b"], 2)
  check("true ends the run", table.concat(out, " "), "x")
  hooks.remove_owner("t")

  local watched = 0
  hooks.watch("t.c", function() watched = watched + 1 end)
  hooks.on("t.c", rec("w"), { owner = "t" })
  hooks.remove_owner("t")
  check("watch", watched, 2)

  -- 2. Scripts: load, replace, unload, errors
  -- one of MiniDexed's modules that a script loads first is not the script's
  local perfjson, preload = package.loaded.perfjson, package.preload.perfjson
  package.loaded.perfjson = nil
  package.preload.perfjson = function()
    hooks.on("t.x", function() end, "t_module")
    return {}
  end
  check("load a module", scripts.load("t_req", [[ require "perfjson" ]]), true)
  scripts.unload("t_req")
  package.loaded.perfjson, package.preload.perfjson = perfjson, preload
  check("a module of MiniDexed's keeps what it made", hooks.lists["t.x"] and #hooks.lists["t.x"], 1)
  check("and it has no owner", hooks.lists["t.x"] and hooks.lists["t.x"][1].owner, nil)
  hooks.off("t.x", "t_module")

  _G.test_log = {}
  local src = [[
		local hooks = require "hooks"
		local name = ...
		hooks.on("t.s", function() test_log[#test_log + 1] = name .. "-v1" end)
		return { unload = function() test_log[#test_log + 1] = "unload-v1" end }
	]]
  check("load", scripts.load("t_one", src), true)
  hooks.run("t.s")
  check("replace", scripts.load("t_one", (src:gsub("v1", "v2"))), true)
  hooks.run("t.s")
  check("replaced", table.concat(test_log, " "), "t_one-v1 unload-v1 t_one-v2")
  check("unload", scripts.unload("t_one"), true)
  check("unload removes hooks", hooks.lists["t.s"], nil)
  check("unload twice", scripts.unload("t_one"), nil)
  check("syntax error", scripts.load("t_bad", "this is not Lua"), nil)
  check("runtime error", scripts.load("t_bad", [[
		require("hooks").on("t.s", function() end)
		error("fails while loading")
	]]), nil)
  check("failed script leaves no hooks", hooks.lists["t.s"], nil)
  check("bad name", scripts.load("../x", "return 1"), nil)
  check("nothing left loaded", #scripts.list(), 0)

  -- 3. MIDI hook points: midi.in, per type, after, in-place changes (and
  -- broken ones)
  local seen = {}
  local function note(s) seen[#seen + 1] = s end
  hooks.on("midi.in", function(dev, data, n)
    note(("in %s %02X/%d"):format(dev, data[0], n))
    if data[0] == 0xB0 and data[1] == 99 then return true end   -- used up
  end, { owner = "t" })
  hooks.on("midi.note_on", function(ch, n, v, msg)
    note(("on %d %d %d"):format(ch, n, v))
    msg.data[1] = n + 12
  end, { owner = "t" })
  hooks.on("midi.note_off", function(ch, n, v) note(("off %d %d %d"):format(ch, n, v)) end, { owner = "t" })
  hooks.on("midi.pitch_bend", function(ch, v) note(("pb %d %d"):format(ch, v)) end, { owner = "t" })
  hooks.on("midi.program", function(ch, p) note(("pc %d %d"):format(ch, p)); return true end, { owner = "t" })
  hooks.on("midi.after", function(_, data) note(("after %02X %d"):format(data[0], data[1])) end, { owner = "t" })
  inject(0x91, 60, 100)
  inject(0x91, 60, 0)
  inject(0xE2, 0x00, 0x40)
  inject(0xE2, 0x00, 0x00)
  inject(0xB0, 99, 1)
  inject(0xC0, 5)
  hooks.remove_owner("t")
  check("midi hooks", table.concat(seen, "; "),
        "in umidi1 91/3; on 2 60 100; after 91 72; " ..
        "in umidi1 91/3; off 2 60 0; after 91 60; " ..
        "in umidi1 E2/3; pb 3 0; after E2 0; " ..
        "in umidi1 E2/3; pb 3 -8192; after E2 0; " ..
        "in umidi1 B0/3; " ..
        "in umidi1 C0/2; pc 1 5")

  -- a hook that leaves a message that is not one (F5, a note of 200): the
  -- message plays as it came, and the fault is reported
  local fault_counts = require("fault").counts
  local faults_in, faults_on = fault_counts["midi.in"] or 0, fault_counts["midi.note_on"] or 0
  seen = {}
  hooks.on("midi.in", function(_, data) if data[0] == 0x92 then data[0], data[1] = 0xF5, 200 end end,
     { owner = "t" })
  hooks.on("midi.note_on", function(_, n, _, msg) if n == 61 then msg.data[1] = 200 end end,
     { owner = "t" })
  hooks.on("midi.after", function(_, data) note(("after %02X %d"):format(data[0], data[1])) end,
     { owner = "t" })
  inject(0x92, 60, 100)
  inject(0x92, 60, 0)
  inject(0x91, 61, 100)
  inject(0x91, 61, 0)
  inject(0x91, 62, 100)         -- (changed, but still a message: as changed)
  hooks.remove_owner("t")
  check("broken messages played as they came", table.concat(seen, "; "),
        "after 92 60; after 92 60; after 91 61; after 91 61; after 91 62")
  check("broken: reported", (fault_counts["midi.in"] or 0) - faults_in, 2)
  check("broken: reported (typed)", (fault_counts["midi.note_on"] or 0) - faults_on, 1)
  inject(0x81, 62, 0)

  -- midi.out: drop the messages sent to one device
  local midi = require "midi"
  hooks.on("midi.out", function(dev) return dev == "nowhere" end, { owner = "t" })
  local ok, why = midi.send("nowhere", "\240\67\16\0\247")
  check("midi.out drops", why, "dropped")
  ok, why = midi.send("nodevice", "\240\67\16\0\247")
  check("no device", why, "no device")
  hooks.remove_owner("t")

  -- 4. SysEx upload: in chunks, replace, errors, unload
  local St = scripts.Status
  local sx = [[
		local hooks = require "hooks"
		local name = ...
		hooks.on("t.x", function() return "sysex " .. name .. " ü" end)
	]]
  -- "0,0,...": BEGIN, each DATA and END all answered ok
  local function oks(source, chunk, last)
    return ("0,"):rep(1 + math.ceil(#source / chunk)) .. (last or 0)
  end
  check("upload", upload("t_sx", sx, 16), oks(sx, 16))
  check("upload: hook", hooks.run("t.x"), "sysex t_sx ü")
  local sx2 = sx:gsub("sysex", "SYSEX")
  check("upload: one chunk", upload("t_sx", sx2, 1000), oks(sx2, 1000))
  check("upload: replaced", hooks.run("t.x"), "SYSEX t_sx ü")
  check("upload: wrong hash", upload("t_sx2", sx, 50, 0, true), oks(sx, 50, St.bad_data))
  check("upload: Lua error", upload("t_sx2", "error('x')", 50), "0,0," .. St.lua_error)
  check("upload: bad name", upload("a b", "return", 50), St.bad_name .. ",2,2")
  check("data without begin", sysex(cat(Header, { 2, 0, 0, 0, 0x41, 0xF7 })), St.no_transfer)
  check("unload", sysex(cat(Header, { 4, 0 }, bytes_of("t_sx"), { 0xF7 })), St.ok)
  check("unload: hook gone", hooks.lists["t.x"], nil)
  check("unload again", sysex(cat(Header, { 4, 0 }, bytes_of("t_sx"), { 0xF7 })), St.not_loaded)
  check("too big", sysex(cat(Header, { 1, 0 }, num(scripts.MaxSize + 1, 3), bytes_of("big"), { 0xF7 })),
        St.too_big)
  scripts.sysex_enabled = false
  check("disabled", sysex(cat(Header, { 4, 0 }, bytes_of("t_sx"), { 0xF7 })), St.disabled)
  scripts.sysex_enabled = true
  local unload_none = cat(Header, { 4, 0 }, bytes_of("t_none"), { 0xF7 })
  local function from_net(t) return sysex(t, "udp") end
  check("network: refused", from_net(unload_none), St.disabled)
  check("network: reboot refused", from_net(cat(Header, { 6, 0xF7 })), St.disabled)
  scripts.sysex_network = true
  check("network: allowed", from_net(unload_none), St.not_loaded)
  scripts.sysex_network = false

  -- ... through the MIDI input, which answers on the same device
  inject(unpack(cat(Header, { 4, 0 }, bytes_of("t_none"), { 0xF7 })))

  -- 5. Store, load from the SD card, delete; System Reset
  local saved = scripts.Dir
  scripts.Dir = "SD:/lua/testscripts"
  check("upload and store", upload("t_st", sx, 64, 1), oks(sx, 64))
  check("stored", #scripts.files(), 1)
  scripts.unload("t_st")
  check("load_all", scripts.load_all(), 1)
  check("loaded from SD", hooks.run("t.x"), "sysex t_st ü")
  check("unload and delete", sysex(cat(Header, { 4, 1 }, bytes_of("t_st"), { 0xF7 })), St.ok)
  check("deleted", #scripts.files(), 0)

  -- System Reset (FF): the scripts as at boot. One loaded since goes; the
  -- SD card's are loaded again (if the boot loads them)
  check("upload and store (boot)", upload("t_boot", sx, 64, 1), oks(sx, 64))
  check("load (since boot)", scripts.load("t_since", "require('hooks').on('t.y', function() return 1 end)"),
        true)
  inject(0xFF)
  check("System Reset: the one since boot gone", scripts.is_loaded("t_since"), false)
  check("System Reset: its hook gone", hooks.lists["t.y"], nil)
  check("System Reset: the card's again", scripts.is_loaded("t_boot"), scripts.boot_loads)
  check("delete (boot)", scripts.delete("t_boot"), true)
  scripts.unload("t_boot")
  scripts.Dir = saved
  scripts.reset()                       -- (the card's own scripts again)
  _G.test_log = nil

  -- 6. Too slow, time after time: a script's handler and periodic task go;
  -- a built-in one stays (fault.slow; the limit lowered for the test)
  local fault = require("fault")
  local sched = require("sched")
  local slow_ms, slow_times = fault.SlowMs, fault.SlowTimes
  fault.SlowMs, fault.SlowTimes = 2, 3
  _G.test_spin = function()
    local t = fault.clock()
    while fault.clock() - t < 4000 do end
  end
  check("slow script", scripts.load("t_slow", [[
		local hooks = require "hooks"
		hooks.on("t.slow", function() test_spin() end)
		hooks.on("t.slow", function() return "fast" end)
	]]), true)
  hooks.on("t.slow", function() test_spin() end, { name = "builtin", order = -1 })      -- no owner
  check("slow 1", hooks.run("t.slow"), "fast")
  check("slow 2", hooks.run("t.slow"), "fast")
  check("slow 3", hooks.run("t.slow"), "fast")
  check("the script's went, the built-in stays", #hooks.lists["t.slow"], 2)
  check("the others still run", hooks.run("t.slow"), "fast")
  -- a periodic task of the script's, on a scheduler of the test's own
  local now = 0
  local s2 = sched.new(function() return now end)
  hooks.current = "t_slow"
  s2:every(1, function() test_spin() end)
  hooks.current = nil
  for _ = 1, 3 do now = now + 1000; s2:run() end
  check("slow task cancelled", #s2:list(), 0)
  hooks.off("t.slow", "builtin")
  scripts.unload("t_slow")
  fault.SlowMs, fault.SlowTimes = slow_ms, slow_times
  _G.test_spin = nil

  -- a script's console command that fails goes, and the one it replaced
  -- is back (console.execute runs commands through fault.call)
  local console = require "console"
  _G.test_runs = {}
  console.add("t_cmd", function() test_runs[#test_runs + 1] = "base" end)
  check("console: a script's command", scripts.load("t_cmd", [[
		require("console").add("t_cmd", function()
		  test_runs[#test_runs + 1] = "script"
		  error("broken")
		end)
	]]), true)
  console.execute("t_cmd")
  console.execute("t_cmd")
  check("console: failed, gone, the base back", table.concat(test_runs, " "), "script base")
  scripts.unload("t_cmd")
  _G.test_runs = nil

  -- midi.panic: only when notes were ended
  local config = require "config"
  local ran = {}
  local fn = hooks.on("midi.panic", function(ch, cc) ran[#ran + 1] = tostring(ch) .. ":" .. tostring(cc) end)
  local ignore = config.get("midi.ignore_all_notes_off")
  config.set("midi.ignore_all_notes_off", false)
  for _, cc in ipairs { 120, 121, 123 } do inject(0xB2, cc, 0) end
  check("panic: notes ended", table.concat(ran, " "), "3:120 3:123")
  config.set("midi.ignore_all_notes_off", true)
  ran = {}
  for _, cc in ipairs { 120, 121, 123 } do inject(0xB2, cc, 0) end
  check("panic: All Notes Off ignored", table.concat(ran, " "), "3:120")
  config.set("midi.ignore_all_notes_off", ignore)
  hooks.off("midi.panic", fn)

  -- a message played while one goes round the TGs does not change it
  local midi, synth = require "midi", require "synth"
  local was = {}
  for t = 1, 3 do
    was[t] = { synth.get(t, "channel"), synth.get(t, "volume") }
    synth.set(t, "channel", 10)
  end
  local moved = hooks.on("target.moved", function() midi.play(0x8F, 0, 0) end)
  midi.play(0xB9, 7, 99)
  check("play in a play: every TG", ("%d %d %d"):format(synth.get(1, "volume"), synth.get(2, "volume"),
                                                        synth.get(3, "volume")), "99 99 99")
  hooks.off("target.moved", moved)
  for t = 1, 3 do
    synth.set(t, "channel", was[t][1])
    synth.set(t, "volume", was[t][2])
  end

  -- a recorder's capture that fails is taken off, and the message handled
  local capture = midi.capture
  local seen = 0
  local on = hooks.on("midi.cc", function() seen = seen + 1 end)
  midi.capture = function() error("broken on purpose") end
  inject(0xBF, 3, 1)
  midi.input(nil, 0xBF, 3, 1)
  check("a broken capture: the messages handled", seen .. " " .. tostring(midi.capture), "2 nil")
  midi.capture = capture
  hooks.off("midi.cc", on)

  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
