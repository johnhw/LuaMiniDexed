-- Test of the synth asked over MIDI (remote.lua; upload.lua's GET 1 and 2, and ASK), with
-- whichever synth core the kernel has: "test remote". Its hash is of what was checked, so it
-- is the same for each core.
--
--   The description, read in pieces: every parameter in it can be asked for, and set to its
--   least, its most and each of its choices, and the answer is the value it then has. What is
--   refused, and how it is said. A set is a step to undo in the menus. A watch: the values
--   now, then each change whatever makes it, but for the link's own; renewed, ended, over by
--   itself, and at a reset; a value that a route moves is told as it was set. The answers
--   are JSON in 7 bits, each within a message's size. Leaves the synthesizer as it found it.

local ffi = require "ffi"
local N = require "native"
local checkpoint = require "checkpoint"
local core = require("cores").first
local fault = require "fault"
local fx = require "fx"
local json = require "json"
local menu = require "menu"
local midi = require "midi"
local modmatrix = require "modmatrix"
local remote = require "remote"
local sched = require "sched"
local upload = require "upload"
local synth = require "synth"
local targets = require "targets"
local util = require "util"
local hash = require "tests.hash"

local M = {}

local Header = { 0xF0, 0x7D, 0x4D, 0x44 }
local St, C = upload.Status, upload.Commands

local settle = require("tests.pump").settle

function M.run(log)
  local h, failed = hash.new(), 0
  local problems = fault.problem_count
  local function check(ok, what, more)
    h:add(what)
    if not ok then
      failed = failed + 1
      log(("FAILED %s: %s"):format(what, tostring(more)))
    end
    return ok
  end

  -- what is sent, in place of a device's: each message as a text of bytes, with its link
  local real_send, sent, gone = midi.send, {}, false
  local longest = 0
  midi.send = function(device, data, n, cable)
    if gone then return nil, "no device" end
    longest = math.max(longest, n)
    sent[#sent + 1] = { device = device, cable = cable, bytes = ffi.string(data, n) }
    return true
  end
  local function message(device, cable, ...)
    local t = {}
    for _, part in ipairs { ... } do
      if type(part) == "string" then for i = 1, #part do t[#t + 1] = part:byte(i) end
      else for _, b in ipairs(part) do t[#t + 1] = b end end
    end
    t[#t + 1] = 0xF7
    return upload.sysex(device, ffi.new("uint8_t[?]", #t, t), #t, cable)
  end
  -- one ASK: its answer's table, or the status it was refused with
  local number = 200                    -- (past 7 bits)
  local function answer_of(m)
    if m.bytes:byte(5) ~= C.send or m.bytes:byte(6) ~= C.ask then return nil end
    return json.decode(m.bytes:sub(9, -2)), m.bytes:byte(7) + 128 * m.bytes:byte(8), m
  end
  local passes = 0                      -- how many more passes the last answer took (a large watch)
  local early = {}
  local function ask(request, device, cable, during)       -- (during(passes): called before each of them)
    sent, number, early = {}, number + 1, {}
    local text = type(request) == "string" and request or json.ascii(json.encode(request))
    message(device or "test", cable or 0, Header, { C.ask, number % 128, math.floor(number / 128) }, text)
    passes = 0
    local from = N.md_clock_us()
    while not sent[1] and type(request) == "table" and request.watch and N.md_clock_us() - from < 30000000 do
      N.md_watchdog_kick()
      if during then during(passes) end
      sched.run()
      passes = passes + 1
    end
    local m = sent[1]
    if not m then return nil end
    early = {}                  -- (a watch's first values, if they came in the same pass: told's)
    for i = 2, #sent do early[i - 1] = sent[i] end
    if m.bytes:byte(5) == C.reply then return m.bytes:byte(7) end
    local a, n = answer_of(m)
    if n ~= number then return nil end
    return a
  end
  local function get(path)
    local a = ask { get = { path } }
    if type(a) ~= "table" then return nil, a end
    return (a.values or {})[path], (a.errors or {})[path], a
  end
  local function set(path, v)
    local a = ask { set = { path, v } }
    if type(a) ~= "table" then return nil, a end
    return (a.values or {})[path], (a.errors or {})[path], a
  end
  -- a GET's text, read in pieces
  local function fetch(...)
    sent = {}
    message("test", 0, Header, { C.get }, { ... })
    local from = N.md_clock_us()        -- (it is made in several passes of the main loop)
    while not sent[1] and N.md_clock_us() - from < 5e6 do sched.run() end
    local head = sent[1] and sent[1].bytes
    if not head or head:byte(5) ~= C.send then return nil, head and head:byte(7) end
    local size = head:byte(7) + 128 * head:byte(8) + 16384 * head:byte(9)
    local out, seq = {}, 0
    local got = 0
    while got < size do
      sent = {}
      message("test", 0, Header, { C.read, seq % 128, math.floor(seq / 128) })
      local b = sent[1].bytes
      for i = 9, #b - 1, 8 do
        local high = b:byte(i)
        for k = 1, 7 do
          if i + k > #b - 1 then break end
          out[#out + 1] = string.char(b:byte(i + k) + (math.floor(high / 2 ^ (k - 1)) % 2) * 128)
          got = got + 1
        end
      end
      seq = seq + 1
      if #b < 10 then break end
    end
    return table.concat(out)
  end

  settle()
  remote.reset()
  local cp = checkpoint.take()
  menu.undo_clear()

  -- what there is
  local t0 = N.md_clock_us()
  local text = fetch(1)
  local took = tonumber(N.md_clock_us() - t0)
  local d = text and json.decode(text)
  if not check(d and d.kind == "description" and d.format == "minidexed" and d.core.name == core.Name
               and d.tgs == N.md_tg_count(), "the description", text and text:sub(1, 80)) then
    midi.send = real_send
    return false
  end
  log(("%d bytes, %d us"):format(#text, took))
  check(fetch(1) == text, "the same again")

  local rows, count = {}, 0             -- { path, row }: TG 1's, and each of a group's first and last
  local bad
  local moved_only = 0
  for _, g in ipairs(d.groups) do
    if g.of == "moved" then moved_only = moved_only + 1 goto next end
    for _, n in ipairs(g.count and { 1, g.count } or { 1 }) do
      for _, r in ipairs(g.rows) do
        local path = g.prefix:gsub("{tg}", 1):gsub("{n}", n) .. r.path
        rows[#rows + 1] = { path = path, row = r, of = g.of, synth = g.synth }
        if not (r.label and #r.label > 0) or r.default == nil then bad = path end
        if r.list and not d.lists[r.list] then bad = path .. ": no list" end
      end
    end
    count = count + #g.rows
    ::next::
  end
  check(moved_only > 0 and #d.mod.sources > 20 and #d.mod.shapes == 6, "what a route can name")
  check(not bad and count > 50, "each parameter has a label and a default", bad)

  -- each asked for, and set: to its ends and its choices
  local function is_value(r, v)
    if r.kind == "bool" then return type(v) == "boolean"
    elseif r.kind == "string" then return type(v) == "string"
    elseif r.kind == "lfo" or r.kind == "eg" or r.kind == "route" then return v == false or type(v) == "table"
    elseif r.kind == "choice" then
      for _, c in ipairs(r.choices) do if c == v then return true end end
      return false
    end
    return type(v) == "number" and (r.kind == "real" or v % 1 == 0)
  end
  local wrong, unset, looked
  local function near(a, b)
    return a == b or type(a) == "number" and type(b) == "number" and math.abs(a - b) <= 1e-6 * math.max(1, math.abs(b))
  end
  for _, x in ipairs(rows) do
    N.md_watchdog_kick()
    local path, r = x.path, x.row
    -- (several synths: what is one's own is asked of a TG that plays it)
    if x.synth and x.synth ~= synth.synth(1) then set("tg1.synth", x.synth) end
    local was, why, a = get(path)
    if not is_value(r, was) then wrong = wrong or ("%s: %s (%s)"):format(path, tostring(was), tostring(why)) end
    if a and a.texts and a.texts[path] and a.texts[path]:find("[%c\128-\255]") then looked = path end
    local try = r.choices or r.kind == "bool" and { true, false } or r.min and { r.min, r.max } or {}
    if r.list then try = { d.lists[r.list][1], d.lists[r.list][#d.lists[r.list]] } end
    -- (a voice or a bank picked: bank 1 is there; the channel "omni" and all)
    if path == "tg1.bank" then try = { 1 } end
    for _, v in ipairs(try) do
      local now, err, all = set(path, v)
      -- (one whose range another value sets may be kept to less, and says so)
      local range = all and all.ranges and all.ranges[path]
      if err or not (near(now, v) or range and (now == range.min or now == range.max)) then
        unset = unset or ("%s = %s: %s (%s)"):format(path, tostring(v), tostring(now), tostring(err))
      end
    end
    if was ~= nil and path ~= "tg1.bank" and path ~= "tg1.voice" then set(path, was) end
  end
  if d.synths then set("tg1.synth", core.Name) end
  check(not wrong, "each one's value", wrong)
  check(not unset, "each one set", unset)
  check(not looked, "how they show", looked)
  synth.load_bank_voice(1, 1, 1)
  menu.undo_clear()

  -- kept to the range, and refused
  check(set("tg1.volume", 500) == 127 and set("tg1.volume", -1) == 0 and set("tg1.volume", 63.6) == 64, "kept to its range")
  local function refused(path, v)
    local before = v ~= nil and get(path)
    local now, why = nil, nil
    if v == nil then now, why = get(path) else now, why = set(path, v) end
    return type(why) == "string" and #why > 5 and (v == nil and now == nil or util.same(now, before))
  end
  check(refused("tg1.volume", "loud") and refused("tg1.volume", true) and refused("tg1.channel", 17)
        and refused("tg1.channel", "none") and refused("tg1.mono", 1), "not a value of it")
  check(refused("reverb.enabled", 3) and refused("reverb.type", 1) and refused("reverb.type", "wet"), "an effect's")
  check(refused("volume") and refused("tg99.volume") and refused("tg0.volume") and refused("tg1.volumes")
        and refused("all.volume") and refused("tg1.reverb.size") and refused(""), "not a name")
  check(refused("network.hostname") and refused("tg1.voice_data") and refused("tg1.sustain")
        and refused("network.hostname", "x") and refused("tg1.voice_data", 3), "not asked for over MIDI")
  check(refused("tg1.bank", core.MaxBank) or core.MaxBank == 1 or synth.bank_valid(core.MaxBank), "a bank that is not there")
  check(ask("{") == St.bad_message and ask("7") == St.bad_message and ask("") == St.bad_message, "not JSON")
  local a = ask { be = 1 }
  check(type(a) == "table" and a.error, "not a request")
  local many = {}
  for i = 1, remote.MostPaths + 1 do many[i] = "tg1.volume" end
  check(ask({ get = many }).error and ask({ get = {} }).error and ask({ get = 5 }).error
        and ask({ set = { "tg1.volume" } }).error and ask({ set = {} }).error and ask({ get = { 5 } }).errors["5"],
        "a request that is wrong")
  a = ask { set = { "tg1.pan", 10, "tg1.nothing", 1, "tg1.pan", 20, "delay.level", 0.25 } }
  check(a.values["tg1.pan"] == 20 and near(a.values["delay.level"], 0.25) and a.errors["tg1.nothing"]
        and synth.get(1, "pan") == 20, "several, in order")
  upload.sysex_enabled = false
  check(ask { get = { "tg1.pan" } } == St.disabled, "off")
  upload.sysex_enabled = true
  local network = upload.sysex_network
  upload.sysex_network = false
  check(ask({ get = { "tg1.pan" } }, "udp") == St.disabled, "from the network")
  check(ask({ get = { "tg1.pan" } }, "web").values["tg1.pan"] == 20 and ask({ set = { "tg1.pan", 21 } }, "ble").values["tg1.pan"] == 21,
        "but a page's own ways may look and set")
  synth.set(1, "pan", 20)
  upload.sysex_network = network

  -- the name; a voice picked
  check(set("tg1.voice_name", "Remote") == "Remote" and synth.voice_name(1):match("^Remote *$"), "the voice's name")
  -- (every bank's file read for the list of them held up the notes for seconds, with many)
  local open, opened = io.open, 0
  io.open = function(...) opened = opened + 1 return open(...) end
  local ok, listed = pcall(remote.bank, 1)
  io.open = open
  check(ok and #listed.banks == #synth.bank_numbers() and opened <= 1, "the banks listed, their files not read", opened)
  local bank = json.decode(fetch(2, 1, 0, 0) or "")
  check(bank and bank.bank == 1 and #bank.voices == core.PerBank and #bank.voices[2] > 0
        and bank.banks[1][1] == 1 and bank.name == bank.banks[1][2], "a bank's voices")
  check(select(2, fetch(2, 127, 127, 127)) == St.not_loaded and select(2, fetch(2)) == St.bad_message
        and select(2, fetch(3)) == St.bad_message and select(2, fetch(1, 1)) == St.bad_message, "none such")
  set("tg1.bank", 1)
  set("tg1.voice", 1)
  set("tg1.voice_name", "Remote")
  menu.undo_clear()
  check(set("tg1.voice", 2) == 2 and get("tg1.voice_name") == bank.voices[2], "a voice picked", get("tg1.voice_name"))
  check(menu.undo_count() == 1 and menu.undo() and get("tg1.voice") ~= 2 and get("tg1.voice_name") == "Remote",
        "undone", get("tg1.voice_name"))

  -- the matrix, a part at a time
  local route = { source = "macro1", target = "tg1.pan", depth = -20, by = "lfo1" }
  a = ask { set = { "mod.lfo1", { rate = 2 }, "mod.route1", route, "mod.eg2", { rates = { 1, 2 } }, "macro1", 90,
                    "macro1.name", "Swell", "mod.level_release", 80, "mod.route99", false } }
  check(a.values["mod.lfo1"].rate == 2 and util.same(a.values["mod.route1"], route) and a.values["mod.eg2"] == false
        and a.errors["mod.eg2"] and a.errors["mod.route99"] and a.values["macro1"] == 90
        and a.values["macro1.name"] == "Swell" and a.values["mod.level_release"] == 80, "the matrix set")
  check(#modmatrix.routes() == 1 and modmatrix.get().macros[1].name == "Swell", "as it is")
  check(refused("mod.route1", 5) and refused("mod.route1", { source = "lfo1", target = "tg1.mono" })
        and refused("macro1", "x") and refused("macro1.name", 3) and refused("tg1.pitch_bend"), "none of it")
  set("mod.route1", false)
  check(#modmatrix.routes() == 0 and get("mod.route1") == false, "a route taken out")
  modmatrix.set(nil)

  -- a step to undo
  menu.undo_clear()
  local first
  for _, x in ipairs(rows) do if x.of == "voice" and x.row.min and not first then first = x end end
  local voice = synth.voice_hash(1)
  set("tg1.volume", 100) menu.undo_clear()
  local to = get(first.path) == first.row.max and first.row.min or first.row.max
  local shown = menu.path()
  set("tg1.volume", 20)
  set(first.path, to)
  check(menu.undo_count() == 2 and menu.path() == shown, "steps to undo", menu.undo_count())
  check(menu.undo() and synth.voice_hash(1) == voice and menu.undo() and synth.get(1, "volume") == 100
        and menu.path() == shown, "undone, in order")
  check(menu.redo() and synth.get(1, "volume") == 20, "and again")
  menu.undo_clear()

  -- a watch. told(ms): what comes in that time, together
  local function told(ms, device, cable)
    local values, texts, n = {}, {}, 0
    local limit = N.md_clock_us() + ms * 1000
    sent, early = early, {}
    while N.md_clock_us() < limit do
      N.md_watchdog_kick()
      sched.run()
    end
    for _, m in ipairs(sent) do
      local x, request = answer_of(m)
      if x and m.device == (device or "test") and m.cable == (cable or 0) then
        for k, v in pairs(x.values or {}) do values[k], n = v, n + 1 end
        for k, v in pairs(x.texts or {}) do texts[k] = v end
        values.number = request
      end
    end
    return values, n, texts
  end
  set("tg1.volume", 100)
  local watch = { watch = { "tg1.", "delay.level", "master_volume" }, text = true, seconds = 60 }
  a = ask(watch)
  local asked, watching = number, a and a.watching
  check(watching and watching > 40, "watching", watching)
  local now, n = told(1500)
  for _ = 1, 5 do               -- (a voice of many values, on a slow computer: until all have come)
    if not watching or n >= watching then break end
    local more, count = told(500)
    for k, v in pairs(more) do now[k] = v end
    n = n + count
  end
  check(n == watching and now["tg1.volume"] == 100 and near(now["delay.level"], 0.25) and now["tg1.voice_name"]
        and now[first.path] ~= nil and now.number == asked, "the values now", n)
  now, n = told(300)
  check(n == 0, "then nothing", n)
  synth.set(1, "volume", 33)
  targets.find(first.path).set(1, to)
  fx.set("delay", "level", 0.5)
  now, n = told(300)
  check(now["tg1.volume"] == 33 and now[first.path] ~= nil and near(now["delay.level"], 0.5), "each change", n)
  synth.set(2, "volume", 34)
  now, n = told(200)
  check(n == 0, "not another TG's", n)
  set("tg1.volume", 44)
  now, n = told(200)
  check(n == 0, "nor the link's own", n)
  ask({ set = { "tg1.volume", 45 } }, "other")
  now = told(200)
  check(now["tg1.volume"] == 45, "another link's", now["tg1.volume"])
  for v = 46, 90 do synth.set(1, "volume", v) end
  now, n = told(200)
  check(n == 1 and now["tg1.volume"] == 90, "the last value only", n)
  -- a route moves it in steps: told as it is set
  modmatrix.route { source = "lfo1", target = "note_shift", tg = 1, depth = 12 }
  modmatrix.lfo(1, { rate = 5 })
  local moved, limit = false, N.md_clock_us() + 1500000
  while not moved and N.md_clock_us() < limit do
    N.md_watchdog_kick()
    modmatrix.run()
    moved = synth.applied(1, "note_shift") ~= 0
  end
  now, n = told(200)
  log(("a route: %s, %d told, %s asked, %s now"):format(tostring(moved), n, tostring(get("tg1.note_shift")),
    tostring(synth.applied(1, "note_shift"))))
  check(moved and n == 0 and get("tg1.note_shift") == 0 and synth.get(1, "note_shift") == 0, "as it is set, not as a route moves it", n)
  modmatrix.clear()
  -- a performance loaded
  checkpoint.restore(cp)
  settle()
  told(500)
  check(get("tg1.volume") == synth.get(1, "volume"), "a performance loaded")
  -- the same again: it goes on; another: from the start; of another link: its own
  told(2000)
  ask(watch)
  now, n = told(200)
  check(n == 0, "asked again, it goes on", n)
  ask({ watch = { "tg2.volume" } }, "other", 3)
  now, n = told(200, "other", 3)
  check(n == 1 and now["tg2.volume"], "a second link's", n)
  synth.set(2, "volume", 70)
  now, n = told(200, "other", 3)
  check(now["tg2.volume"] == 70 and now.number == number, "has its own")
  do    -- two links that read at once: each is answered, with its own text
    sent = {}
    message("one", 0, Header, { C.get, upload.Texts.description })
    message("two", 0, Header, { C.get, upload.Texts.performance })
    local from = N.md_clock_us()
    while #sent < 2 and N.md_clock_us() - from < 5e6 do sched.run() end
    local first = {}
    for _, device in ipairs { "one", "two" } do
      sent = {}
      message(device, 0, Header, { C.read, 0, 0 })
      first[device] = sent[1] and sent[1].bytes:byte(5) == C.send and sent[1].bytes
    end
    check(first.one and first.two and first.one ~= first.two, "two links: each its own text")
  end
  do    -- two links that send at once: each has its own transfer
    local function begun(device, name)
      message(device, 0, Header, { C.begin, 0, 1, 0, 0 }, name)
      return sent[#sent].bytes:byte(7)
    end
    sent = {}
    check(begun("one", "t_a") == 0 and begun("two", "t_b") == 0, "two links: both begin")
    message("one", 0, Header, { C.data, 0, 0, 0, 0x41 })
    message("two", 0, Header, { C.data, 0, 0, 0, 0x42 })
    check(sent[3].bytes:byte(7) == 0 and sent[4].bytes:byte(7) == 0, "two links: both are sent to")
    upload.reset()
  end
  -- two pages on one link: each its own, and neither begins again as the other goes on
  ask { watch = {} }
  ask { watch = { "tg1.volume" }, page = 1 }
  now = told(100)
  local first_has = now["tg1.volume"] ~= nil
  ask { watch = { "tg1.volume", "tg2.volume" }, page = 2 }
  now = told(200)
  check(first_has and now["tg2.volume"] == 70, "a second page's")
  ask { watch = { "tg1.volume" }, page = 1 }
  ask { watch = { "tg1.volume", "tg2.volume" }, page = 2 }
  now, n = told(200)
  check(n == 0, "both asked again: they go on", n)
  ask { set = { "tg1.volume", 69 }, page = 1 }
  now, n = told(200)
  check(n == 1 and now["tg1.volume"] == 69, "what one page sets, the other is told", n)
  for page = 3, 6 do ask { watch = { "tg3.volume" }, page = page } end
  told(200)
  synth.set(3, "volume", 51)
  synth.set(1, "volume", 68)
  now, n = told(300)
  check(n == remote.MostPages and now["tg1.volume"] == nil, "of too many the first end", n)
  for page = 3, 6 do ask { watch = {}, page = page } end
  ask { watch = {} }
  synth.set(1, "volume", 71)
  now, n = told(200)
  check(n == 0, "ended", n)
  ask { watch = { "tg1.volume" }, seconds = 1 }
  told(1100)
  synth.set(1, "volume", 72)
  now, n = told(100)
  check(n == 0, "over by itself", n)
  ask { watch = { "tg1.volume" } }
  told(100)
  gone = true
  synth.set(1, "volume", 73)
  told(100)
  gone = false
  synth.set(1, "volume", 74)
  now, n = told(100)
  check(n == 0, "and when its device is gone", n)
  ask { watch = { "tg1.volume" } }
  told(100)
  sched.reset()
  remote.reset()
  synth.set(1, "volume", 75)
  now, n = told(100)
  check(n == 0, "and at a reset", n)
  ask { watch = { "tg1.volume" } }
  now, n = told(100)
  check(n == 1 and now["tg1.volume"] == 75, "then as before", n)
  check(ask({ watch = { "tg1.nothing" } }).error and ask({ watch = 5 }).error, "no such name to watch")
  -- its own answers, come back
  sent = {}
  upload.sysex("test", ffi.new("uint8_t[12]", { 0xF0, 0x7D, 0x4D, 0x44, C.send, C.ask, 0, 0, 0x7B, 0x7D, 0xF7 }), 11, 0)
  check(#sent == 0, "an answer is not answered")

  -- everything, as fast as a USB link has it
  remote.reset()
  local step_us = sched.StepUs          -- (in short parts: a small synth's would be there in one pass)
  sched.StepUs = 100
  a = ask { watch = { "" }, seconds = 60 }
  sched.StepUs = step_us
  check(passes > 0, "looked up over several passes", passes)
  local all, first_at = a and a.watching, N.md_clock_us()
  n = 0
  while all and n < all and N.md_clock_us() - first_at < 40000000 do n = n + select(2, told(100)) end
  log(("everything: %s values, %d ms"):format(tostring(all), tonumber(N.md_clock_us() - first_at) / 1000))
  check(all and all > watching and n == all or a.error, "everything there is", n)
  check(longest <= 4104, "within a message", longest)
  remote.reset()

  -- the same request again while what is watched is looked up again (a TG got another synth): answered once, and it goes on
  -- for its seconds; if what it names has gone, the error; if another watch takes its place meanwhile, that one's answer
  -- (cores.on_change is what a TG's change of synth runs)
  do
    local step_us, stale = sched.StepUs, remote.look_again
    local everything = { watch = { "tg1.", "tg2." }, seconds = 20 }
    local function rebuilding()           -- asked for, told, and being looked up again
      remote.reset()
      sched.StepUs = 1e6
      ask(everything)
      told(1500)
      sched.StepUs = 1
      stale()
      N.md_clock_us()
      local t0 = N.md_clock_us()
      while N.md_clock_us() - t0 < 30000 do sched.run() end
      sent = {}
    end
    local function answers()              -- the answers to requests now: { [number] = watching or error }, how many
      sched.StepUs = 1e6
      local got, n = {}, 0
      local t0 = N.md_clock_us()
      while N.md_clock_us() - t0 < 300000 do sched.run() end
      for _, m in ipairs(sent) do
        local a, k = answer_of(m)
        if a and (a.watching or a.error) then got[k], n = a, n + 1 end
      end
      return got, n
    end
    local function send(request)
      number = number + 1
      message("test", 0, Header, { C.ask, number % 128, math.floor(number / 128) }, json.ascii(json.encode(request)))
      return number
    end
    rebuilding()
    local first = send(everything)
    check(#sent == 0, "renewed as it is looked up again: not answered yet", #sent)
    local got, n = answers()
    check(n == 1 and got[first] and got[first].watching, "... then once", n)
    told(500)
    for _ = 1, 60 do if select(2, told(200)) == 0 then break end end    -- (all of their values: a kit's are many)
    synth.set(1, "volume", 61)
    local volume
    for _ = 1, 15 do volume = volume or told(200)["tg1.volume"] end     -- (they are looked at in turn)
    check(volume == 61, "... and it goes on for its seconds", volume)
    stale()
    got, n = answers()
    check(n == 0, "looked up again with nothing asked: no answer", n)
    rebuilding()
    local most = remote.MostWatched
    first = send(everything)
    remote.MostWatched = 1
    got, n = answers()
    remote.MostWatched = most
    check(n == 1 and got[first] and got[first].error, "renewed, and it fails: the error", n)
    rebuilding()
    send(everything)
    local other = send { watch = { "tg1.volume" }, seconds = 2 }
    got, n = answers()
    check(n == 1 and got[other] and got[other].watching == 1, "another in its place: its answer alone", n)
    sched.StepUs = step_us
    remote.reset()
  end

  -- a TG given another synth while what is watched is looked up late, once the synths' own names have been: what
  -- is watched is the new one's, all of it, with no other request
  if d.synths and all then
    local other
    for _, s in ipairs(d.synths) do if s.name ~= core.Name then other = s.name end end
    local mine, theirs, shared = {}, {}, {}
    for _, g in ipairs(d.groups) do
      local of = g.synth == core.Name and mine or g.synth == other and theirs or not g.synth and shared
      if of and g.of == "voice" then
        for _, r in ipairs(g.rows) do of[g.prefix:gsub("{tg}", 1):gsub("{n}", 1) .. r.path] = true end
      end
    end
    -- (its steps counted: how many passes they take is not twice the same in QEMU)
    local work, steps = sched.work, 0
    sched.work = function(fn, ...)
      return work(function(step) return fn(function() steps = steps + 1 step() end) end, ...)
    end
    sched.StepUs = 100                  -- (in short parts, as above)
    ask { watch = { "" }, seconds = 60 }
    local late, changed = math.floor(steps * 0.9), nil
    remote.reset()
    steps = 0
    a = ask({ watch = { "" }, seconds = 60 }, nil, nil, function()
      if steps >= late and not changed then changed = synth.play_synth(1, other) end
    end)
    sched.StepUs, sched.work = step_us, work
    check(late > 5 and changed and a and a.watching, "a synth changed as a watch is looked up", late)
    local has, quiet = {}, 0
    for _ = 1, 400 do
      local some, count = told(100)
      quiet = count == 0 and quiet + 1 or 0
      for k in pairs(some) do has[k] = true end
      if quiet > 10 then break end
    end
    local missing, old
    for path in pairs(theirs) do if not has[path] then missing = path end end
    for path in pairs(mine) do if has[path] and not theirs[path] and not shared[path] then old = path end end
    check(next(theirs) and not missing, "... has all of the new one's", missing)
    check(next(mine) and not old, "... and none of the old one's", old)
    synth.play_synth(1, core.Name)
    settle()
    remote.reset()
  end

  midi.send = real_send
  checkpoint.restore(cp)
  settle()
  menu.undo_clear()
  check(fault.problem_count == problems, "no problem reported",
        fault.problems[#fault.problems] and fault.problems[#fault.problems].text)
  check(util.same(checkpoint.take().performance, cp.performance), "as it was")
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
