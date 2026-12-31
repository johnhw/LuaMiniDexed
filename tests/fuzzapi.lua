-- Fuzz the interfaces in QEMU (tests/run-fuzz.sh api puts this on the card
-- as SD:/lua/tests/fuzzapi.lua): hostile input where text and values come
-- in from outside, a few every main-loop pass from a timed task:
--
--   console    commands with odd arguments (an error is logged, not
--              thrown: the log is searched for Lua's own errors after)
--   config     every setting given values of every kind, then put back
--   targets    actions.set on names a script or OSC could give
--   osc        packets: random, made and then damaged
--   voices     patch.from_sysex, patch.bank, patch.set on damaged data
--   json       perfjson.read on damaged files, and the TGs it gives
--              loaded (performance.apply_table)
--   screen     the HDMI screen (screen.lua): layouts made at random, the
--              panes' calls, lines, boxes, pictures and colours given odd
--              places, sizes and text, and the natives (md_pane_*,
--              md_screen_layout, md_screen_log_colours) any numbers, and
--              NULL for their pointers; screen.lua's own errors
--              ("screen: ...", a bad argument) are not throws
--   scripts    scripts made at random (fzg1..3): hooks and tasks that throw, return
--              odd values, change the message, unload their script, start tasks,
--              send MIDI; loaded, replaced, unloaded, and MIDI played through them.
--              Their own errors are as meant: the rest must still be right
--   sysex      the script SysEx protocol (scripts.lua), through midi.input:
--              uploads of scripts and performances with a step damaged,
--              GET and READ (what comes back must be the performance's
--              text), UNLOAD, and random bytes after the header
--
-- A function documented to return nil and why must not throw: each throw
-- is counted, by where and message. Then the checks fuzz.lua makes: no
-- errors caught, no note held after a panic, the memory as it was.
--
--   fuzzapi.start(seconds, seed, per_tick)
--   fuzzapi.report()   logs the results, last "fuzzapi: verdict PASS" or
--                      "fuzzapi: verdict FAIL (why)"

local N = require "native"
local ffi = require "ffi"
local S = require "synth"
local fault = require "fault"
local sched = require "sched"
local fuzzlib = require "tests.fuzzlib"
local config = require "config"
local util = require "util"
local screentest = require "tests.screentest"

local M = {}

local r
local function pick(list) return list[r(1, #list)] end

local Words = { "", "0", "1", "-1", "2", "8", "16", "17", "127", "128", "255", "256", "65536",
  "999999999", "-999999999", "1e309", "-1e309", "nan", "inf", "1.5", "-0.5", "0x10", "x",
  "on", "off", "all", "default", "F0", "F7", "90", "7F", "FF", "100", "tg1", "tg0", "tg99",
  "tg1.volume", "reverb.level", "/TG1", "/", "select", "back", "..", "SD:/nope",
  "SD:/nope/x.json", "clear", "add", "lfo", "set", "load", "bank", "save", "export", "import",
  "stats", "reset", "dump", "list", "status", "cw", "ccw", "ttyS1", "umidi1", "ukbd1",
  "down", "up", "start", "stop", "continue", "120", "0b", "4b", "sine", "{", "}", "\"",
  "%s", "%d", "nil", "true", "false", ("x"):rep(300) }

-- Not sent: those that restart or stop (reset, reboot, quit, watchdog,
-- test, run), wait (the task would stall), lua (any code), net (the link),
-- trace (floods the log), log (its level would hide the errors), demo
local Commands = { "help", "echo", "midi", "sysex", "stats", "boot", "faults", "sched", "tempo",
  "mod", "raw", "packet", "menu", "encoder", "pin", "latency", "perf", "synth",
  "set", "script", "hooks", "gen" }

local Values = { 0, 1, -1, 0.5, 127, 128, -128, 1e9, -1e9, 1/0, -1/0, 0/0, 2^53, "", "x", "on",
  "off", "1", "omni", true, false, {}, { 1, 2, 3 }, { x = 1 }, ("x"):rep(300) }

-- One of them. (A table is a copy: a setting may keep the one it is given, and what is written into that later is in
-- the setting too)
local function value() return util.copy(pick(Values)) end

local Names = { "volume", "pan", "cutoff", "resonance", "detune", "channel", "voice", "bank",
  "transpose", "note_low", "note_high", "velocity_low", "velocity_high", "polyphony",
  "note_fade.width", "note_fade.curve", "velocity_fade.width", "velocity_fade.curve",
  "mono", "portamento_time", "pitch_bend_range", "master_volume", "reverb.level",
  "reverb.size", "delay.time", "delay.feedback", "chorus.depth", "sustain", "algorithm",
  "feedback", "op1.level", "op6.ratio", "op3.wave", "op2.detune", "op7.level", "op0.level",
  "lfo.speed", "lfo.wave", "transpose_voice", "name", "ops_on", "no.such", "", "." }

local Addresses = { "/midi/note", "/midi/note_off", "/midi/cc", "/midi/program", "/midi/bend",
  "/midi/aftertouch", "/midi/poly_aftertouch", "/midi/raw", "/tg/1/cutoff", "/tg/all/volume",
  "/tg/*/pan", "/tg/99/volume", "/tg/0/volume", "/tg/1/op3/level", "/tg/1/op3.level",
  "/param/reverb/size", "/param/master_volume", "/param/cutoff/norm", "/action/mute",
  "/action/perf/3", "/action", "/tempo/bpm", "/tempo/start", "/tempo/stop", "/get/tg/1/volume",
  "/get/param/reverb/size", "/ping", "/", "/tg", "/tg/1", "/get", "/action/no_such" }

local stats = { console = 0, config = 0, targets = 0, osc = 0, voices = 0, json = 0, sysex = 0,
                screen = 0, scripts = 0, screen_refused = 0, ticks = 0 }
local throws = {}               -- ["where: message"] = count
local nthrows = 0               -- all of them
local task, memory0, faults0, stop_at, paths, perf_text
local finished                  -- the task came to its end

local slow = {}                 -- [what] = the longest it took, us

local function try(where, fn, ...)
  local t0 = fault.clock()
  local ok, err, what = pcall(fn, ...)
  local us = fault.clock() - t0
  what = where .. " " .. tostring(what or "")
  if us > (slow[what] or 0) then slow[what] = us end
  if not ok then
    local key = where .. ": " .. tostring(err):gsub("\n.*", "")
    throws[key] = (throws[key] or 0) + 1
    nthrows = nthrows + 1
  end
end

-- A string's bytes damaged: flipped, cut short, grown or a run repeated
local function damage(s)
  for _ = 1, r(1, 4) do
    local x = r(1, 4)
    local i = r(1, math.max(1, #s))
    if x == 1 and #s > 0 then
      s = s:sub(1, i - 1) .. string.char(r(0, 255)) .. s:sub(i + 1)
    elseif x == 2 then
      s = s:sub(1, i)
    elseif x == 3 then
      s = s:sub(1, i) .. string.char(r(0, 255)):rep(r(1, 8)) .. s:sub(i + 1)
    else
      s = s:sub(1, i) .. s:sub(i, math.min(#s, i + r(1, 16))) .. s:sub(i + 1)
    end
  end
  return s
end

local function random_bytes(n, max)
  local t = {}
  for i = 1, n do t[i] = string.char(r(0, max or 255)) end
  return table.concat(t)
end

local Do = {}
local steps, run                -- fuzzlib's: each step from a seed of its own
local function say(...)         -- (each call logged before it is made, from run.verbose's step: to find a hang)
  if run.verbose and steps.count >= run.verbose then print("fuzzapi: do " .. table.concat({ ... }, " ")) end
end

function Do.console()
  local line = { pick(Commands) }
  for _ = 1, r(0, 4) do line[#line + 1] = pick(Words) end
  say("console", table.concat(line, " "))
  require("console").execute(table.concat(line, " "))
  return nil, line[1]
end

function Do.config()
  local p = pick(paths)
  local v = value()
  say("config", p, type(v) == "table" and "{table}" or tostring(v))
  config.set(p, v)
  if r(1, 3) == 1 then config.set(p, nil) end   -- (back to as loaded)
  return nil, p
end

function Do.targets()
  local name = pick(Names)
  local x = r(1, 4)
  if x == 1 then name = "tg" .. pick({ 0, 1, 2, 8, 9, 99, -1 }) .. "." .. name
  elseif x == 2 then name = "all." .. name end
  local step = r(1, 3) == 1 and value() or nil
  local v = value()
  say("targets", name, type(v) == "table" and "{table}" or tostring(v), tostring(step))
  require("actions").set(name, v, type(step) == "number" and step or nil)
  return nil, name
end

function Do.osc()
  local osc = require "osc"
  local x = r(1, 3)
  local packet
  if x == 1 then
    packet = random_bytes(4 * r(0, 16))
  else
    local args = {}
    for i = 1, r(0, 4) do
      local y = r(1, 4)
      args[i] = y == 1 and r(-200, 200) or y == 2 and osc.float(r() * 4 - 2)
        or y == 3 and pick({ "x", "", "on" }) or pick({ true, false })
    end
    local ok, msg = pcall(osc.message, pick(Addresses), unpack(args))
    packet = ok and msg or random_bytes(8)
    if x == 3 then packet = damage(packet) end
    if r(1, 6) == 1 then                -- in a bundle
      packet = "#bundle\0" .. ("\0"):rep(8) .. string.char(0, 0, 0, #packet % 256) .. packet
    end
  end
  say("osc", (packet:gsub("[^%w/]", ".")))
  osc.handle(packet, 0x7F000001, 9000)
  return nil, x
end

function Do.voices()
  local patch = require "patch"
  local x = r(1, 3)
  say("voices", x)
  if x == 1 then
    local sysex = random_bytes(r(0, 170), 127)
    if r(1, 2) == 1 then sysex = "\xF0\x43\x00\x00\x01\x1B" .. sysex .. "\xF7" end
    local v = patch.from_sysex(sysex)
    if v and r(1, 2) == 1 then patch.set(r(1, N.md_tg_count()), v) end
  elseif x == 2 then
    local size = pick({ 0, 4096, 4104, 4103, 4105, r(0, 5000) })
    local data = random_bytes(size, 127)
    if size >= 6 and r(1, 2) == 1 then data = "\xF0\x43\x00\x09\x20\x00" .. data:sub(7) end
    patch.bank(data)
  else
    local t = patch.get(r(1, N.md_tg_count()))
    -- a field or two of the table given a value of the wrong kind or range
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    for _ = 1, r(1, 3) do
      local k = pick(keys)
      if type(t[k]) == "table" and r(1, 2) == 1 then
        local sub = {}
        for k2 in pairs(t[k]) do sub[#sub + 1] = k2 end
        if #sub > 0 then t[k][pick(sub)] = value() end
      else
        t[k] = value()
      end
    end
    patch.set(r(1, N.md_tg_count()), t)
  end
  return nil, x
end

function Do.json()
  local perfjson = require "perfjson"
  local text = damage(perf_text)
  say("json")
  local t = perfjson.read(text, "performance")
  if t and r(1, 4) == 1 then require("performance").apply_table(t) end
end

-- The HDMI screen: places near and far, text of any bytes
local Places = { 0, 1, 2, 5, 9, 10, 50, 59, 60, 61, 100, 191, 192, 193, 255, 256, 65535, 65536,
  2^31, 2^32, 2^32 + 3, 2^53, -1, 0.5, 0 / 0, 1 / 0, "3", true }
local Colours = { "red", "bright_white", "dim", "grey", 0, 7, 15, 16, 255, 256, -1, 0.5, "puce", true, {} }
local function place(most)
  return r(1, 3) == 1 and pick(Places) or r(0, most)
end
local function text()
  local x = r(1, 5)
  return x == 1 and random_bytes(r(0, 300)) or x == 2 and "┌─╥╬ é→♪ \t\n" .. random_bytes(r(0, 8))
    or x == 3 and ("x"):rep(r(0, 1000)) or x == 4 and value() or "status"
end
local function random_pane()
  local p = {}
  for _, k in ipairs { "x", "y", "w", "h" } do
    if r(1, 12) > 1 then p[k] = place(k == "x" and 191 or k == "y" and 59 or 80) end
  end
  if r(1, 2) == 1 then p.kind = pick({ "log", "text", "text", "picture", 1 }) end
  if r(1, 2) == 1 then p.border = pick({ "single", "double", "none", "thick", 2 }) end
  if r(1, 3) == 1 then p.name = pick({ "a", "b", "log", "", 7 }) end
  if r(1, 3) == 1 then p.title = text() end
  if r(1, 4) == 1 then p.level = pick({ "none", "error", "debug", "loud", 3, 9, -1 }) end
  if r(1, 4) == 1 then p.source = pick({ "lua", { "lua", "midi" }, ("s"):rep(30), { 1, {} }, 5 }) end
  if r(1, 4) == 1 then p.fg = pick(Colours) end
  if r(1, 4) == 1 then p.bg = pick(Colours) end
  if r(1, 6) == 1 then p.wrap = pick({ true, false, "no" }) end
  if r(1, 8) == 1 then p.align = pick({ "left", "centre", "right", "up" }) end
  if r(1, 20) == 1 then p[pick({ "colour", 1, "border_width" })] = 1 end
  return p
end

local function screen_call()
  local screen = require "screen"
  local panes = screen.panes
  local p = r(1, 6) == 1 and screen.background or panes[r(1, math.max(1, #panes))] or screen.background
  local x = r(1, 16)
  say("screen", x)
  if x == 1 then
    local list = {}
    for i = 1, pick({ 0, 1, 1, 2, 3, 4, 8, 17 }) do list[i] = random_pane() end
    screen.layout(r(1, 20) == 1 and value() or list)
  elseif x == 2 then p:put(place(200), place(60), text(), pick(Colours), r(1, 2) == 1 and pick(Colours) or nil)
  elseif x == 3 then p:put(place(200), place(60), { text(), pick(Colours), text(), { pick(Colours), pick(Colours) } })
  elseif x == 4 then p:print(text(), r(1, 2) == 1 and pick(Colours) or nil)
  elseif x == 5 then p:clear(pick(Colours), pick(Colours))
  elseif x == 6 then p:page(pick({ 1, -1, 10, -10, 1000, -1000, 2^40, 0.5, 0 / 0, "x" }))
  elseif x == 7 then p:read(place(200), place(60), place(300))
  elseif x == 8 then p:field(place(60), text(), text(), pick(Colours))
  elseif x == 9 then p:bar(place(200), place(60), place(300), pick({ 0, 0.5, 1, -1, 2, 0 / 0, "x" }))
  elseif x == 10 then p:back()
  elseif x == 11 then
    screen.box(place(191), place(59), place(80), place(40), { style = pick({ "single", "double", "none", "x" }),
      fill = r(1, 2) == 1, title = r(1, 2) == 1 and text() or nil, align = pick({ "left", "right", "centre", "up" }),
      fg = pick(Colours) })
  elseif x == 12 then
    local f = pick({ screen.hline, screen.vline })
    f(place(191), place(59), place(300), pick({ "single", "double", "none", "x" }), pick(Colours))
  elseif x == 13 then
    local rows = {}
    for i = 1, r(0, 30) do
      local s = random_bytes(r(0, 100))
      rows[i] = r(1, 10) == 1 and value() or { s, r(1, 10) == 1 and "" or random_bytes(#s) }
    end
    screen.blit(r(1, 2) == 1 and p or nil, place(191), place(59), r(1, 10) == 1 and value() or { rows = rows },
      r(1, 3) == 1 and place(40) or nil)
  elseif x == 14 then
    if r(1, 2) == 1 then
      screen.palette(pick(Colours), pick({ 0, 0xFFFFFF, 0x123456, 0x1000000, -1, 0.5, "x" }))
    else
      screen.define(pick({ "panel", "menu", "x", "", 5 }), pick({ 0x1A1A1A, 0x002040, r(0, 0xFFFFFF), -1, "x" }))
    end
  elseif x == 15 then
    local pic = screen.picture(pick({ "SD:/pictures/banner.lua", "SD:/nope.lua", "SD:/", "SD:/minidexed.lua" }))
    if pic then screen.blit(p, place(100), place(60), pic, r(1, 10)) end
  else                          -- the natives: any numbers (u32 as the FFI takes them)
    local function u32() return pick({ 0, 1, 2, 16, 17, 191, 192, 255, 65535, 0x7FFFFFFF, 0xFFFFFFFF, r(0, 300) }) end
    local y = r(1, 7)
    if y == 1 then
      local s = random_bytes(r(0, 64))
      local a = ffi.new("uint16_t[?]", #s + 1)
      for i = 0, #s - 1 do a[i] = r(0, 0xFFFF) end
      N.md_pane_put(u32(), u32(), u32(), s, #s, r(1, 2) == 1 and a or nil, u32())
    elseif y == 2 then
      local n = r(0, 300)
      local c, a = ffi.new("char[?]", n + 1), ffi.new("uint16_t[?]", n + 1)
      N.md_pane_read(u32(), u32(), u32(), c, r(1, 2) == 1 and a or nil, n)
    elseif y == 3 then N.md_pane_print(u32(), random_bytes(r(0, 300)), u32(), u32())
    elseif y == 4 then N.md_pane_scroll(u32(), pick({ 0x7FFFFFFF, -0x80000000, 1, -1, r(-100, 100) }))
    elseif y == 5 then N.md_pane_clear(u32(), u32())
    elseif y == 6 then
      local a = ffi.new("uint16_t[8]")   -- (more than it reads, whatever the count)
      for i = 0, 7 do a[i] = r(0, 0xFFFF) end
      N.md_screen_log_colours(r(1, 10) > 1 and a or nil, r(1, 2) == 1 and r(0, 8) or u32())
    else
      local n = r(0, 18)
      local specs = ffi.new("md_pane_spec[?]", math.max(n, 1))
      local raw = ffi.cast("uint8_t *", specs)
      for i = 0, ffi.sizeof(specs) - 1 do raw[i] = r(0, 255) end
      for i = 0, n - 1 do       -- some near enough to be taken
        if r(1, 2) == 1 then
          specs[i].x, specs[i].y, specs[i].w, specs[i].h = r(0, 191), r(0, 59), r(1, 50), r(1, 20)
          specs[i].kind = r(1, 2)
        end
      end
      N.md_screen_layout(r(1, 20) > 1 and specs or nil, n)
      screen.panes = {}         -- (screen.lua's panes are not C++'s now: the rest
    end                         -- of this tick draws on the background)
  end
end

function Do.screen()
  local ok, err = pcall(screen_call)
  if not ok then
    if not tostring(err):find("^screen: ") then error(err, 0) end
    stats.screen_refused = stats.screen_refused + 1
  end
  return nil, "screen"
end

-- The script SysEx protocol (scripts.lua), as tools/lua-sysex.py sends it
local Head = "\xF0\x7D\x4D\x44"
local function num(v, k)
  local t = {}
  for i = 1, k do t[i] = string.char(v % 128) v = math.floor(v / 128) end
  return table.concat(t)
end
local function pack(s)
  local out = {}
  for g = 1, #s, 7 do
    local high, body = 0, {}
    for k = 0, math.min(6, #s - g) do
      local b = s:byte(g + k)
      if b >= 128 then high = high + 2 ^ k end
      body[#body + 1] = string.char(b % 128)
    end
    out[#out + 1] = string.char(high) .. table.concat(body)
  end
  return table.concat(out)
end
local function unpack7(s)
  local out, i = {}, 1
  while i <= #s do
    local high = s:byte(i)
    i = i + 1
    for k = 0, 6 do
      if i > #s then break end
      local b = s:byte(i)
      if bit.band(bit.rshift(high, k), 1) ~= 0 then b = b + 128 end
      out[#out + 1] = string.char(b)
      i = i + 1
    end
  end
  return table.concat(out)
end
local function fnv(s)
  local h = 2166136261
  for i = 1, #s do
    h = bit.bxor(h, s:byte(i)) % 4294967296
    h = (h * 403 + bit.lshift(h, 24) % 4294967296) % 4294967296
    h = h < 0 and h + 4294967296 or h
  end
  return h
end
-- (a sender's messages come a pass each, so the watchdog's time is each one's: a whole performance sent in one step
-- took 1.4 s in QEMU)
local function sx(...)
  N.md_watchdog_kick()
  require("midi").input("virtual", Head .. table.concat({ ... }) .. "\xF7")
  N.md_watchdog_kick()
end

local Sources = { "local n = 0\n", "error('fuzz')\n", "local = 1\n", "return 1\n",
  "local hooks = require 'hooks'\nhooks.on('midi.note_on', function() end)\n" }
local FuzzNames = { "fzs1", "fzs2", "fzs3" }
local GenNames = { "fzg1", "fzg2", "fzg3" }     -- (scripts made at random: Do.scripts)
local made_loads = 0                            -- how many of them were loaded
-- Could a made script have had its midi.out hook since the GET began (and used up the answer)?
local function meddled(get)
  for _, name in ipairs(GenNames) do
    if require("scripts").is_loaded(name) then return true end
  end
  return get.made or made_loads ~= get.loads
end

local sent = nil                -- what midi.out saw on "virtual", while capturing
local getting = nil             -- the GET on its way: { hook, left = how many more times to look }
local function capture(device, data, n)
  if sent and device == "virtual" then sent[#sent + 1] = ffi.string(data, n) end
end

local function upload(command, flags, name, source)
  local spoil = r(1, 3) == 1 and pick({ "seq", "drop", "dup", "hash", "size", "cut", "noend",
    "twice", "nobegin" }) or nil
  local size = #source + (spoil == "size" and r(-3, 3) or 0)
  if spoil ~= "nobegin" then sx(string.char(command, flags), num(math.max(0, size), 3), name) end
  if spoil == "twice" then sx(string.char(command, flags), num(#source, 3), name) end
  local chunk = command == 7 and r(200, 256) or r(1, 120)
  local seq, i = 0, 1
  while i <= #source do
    local piece = source:sub(i, i + chunk - 1)
    local s = seq
    if spoil == "seq" and r(1, 3) == 1 then s = r(0, 16383) end
    local msg = string.char(2) .. num(s, 2) .. pack(piece)
    if spoil == "cut" and r(1, 3) == 1 then msg = msg:sub(1, r(1, #msg)) end
    if not (spoil == "drop" and r(1, 3) == 1) then sx(msg) end
    if spoil == "dup" and r(1, 3) == 1 then sx(msg) end
    seq, i = seq + 1, i + chunk
  end
  local h = fnv(source)
  if spoil == "hash" then h = (h + 1) % 4294967296 end
  if spoil ~= "noend" then sx(string.char(3), num(h, 5)) end
  return spoil
end

function Do.sysex()
  -- (a performance's upload or GET takes a while in QEMU: less often)
  local x = pick({ 1, 1, 1, 1, 2, 3, 4, 4, 5, 5, 6, 6, 6, 6 })
  say("sysex", x)
  if x == 1 then                        -- a script
    local src = pick(Sources)
    if r(1, 4) == 1 then src = random_bytes(r(0, 300)) end
    upload(1, pick({ 0, 0, 1, 3 }), pick(FuzzNames), src)
  elseif x == 2 then            -- a performance, damaged or not (never stored)
    local text = r(1, 2) == 1 and perf_text or damage(perf_text)
    upload(7, 0, "fuzz", text)
  elseif x == 3 and not getting then    -- GET: answered some passes later (made in steps)
    local hooks = require "hooks"
    sent = {}
    -- (globals: a System Reset makes a new table, and drops the GET; OSC's /midi/raw sends one)
    getting = { hook = hooks.on("midi.out", capture), left = 40, globals = require("scripts").globals,
                loads = made_loads }
    getting.made = meddled(getting)
    sx("\x08\x00")
  elseif x == 3 then            -- its answer, then every READ: the text must come back
    local head                  -- (among the answers to what was sent since)
    for _, m in ipairs(sent) do
      if m:byte(6) == 8 and (m:byte(5) == 0x7F or #m == 15 and not head) then head = m end
    end
    if not head and getting.left > 0 then
      getting.left = getting.left - 1
      return
    end
    if head and #head == 15 and head:byte(5) == 0x7E then
      local function number(from, n)
        local v = 0
        for k = n - 1, 0, -1 do v = v * 128 + head:byte(from + k) end
        return v
      end
      local size, hash = number(7, 3), number(10, 5)
      local pieces, length = {}, 0
      local seq = 0
      while length < size and seq < 4000 do
        sent = {}
        sx("\x09", num(seq, 2))
        local m = sent[1]
        if not m or m:byte(5) ~= 0x7E then break end
        pieces[#pieces + 1] = unpack7(m:sub(9, -2))
        length = length + #pieces[#pieces]
        seq = seq + 1
      end
      local got = table.concat(pieces)
      local reset = require("scripts").globals ~= getting.globals       -- (the GET dropped: refused)
        or meddled(getting)
      if not reset and (#got ~= size or fnv(got) ~= hash) then error(("GET gave %d bytes, not the %d it said, or others"):format(#got, size)) end
      sent = {}
      sx("\x09", num(seq + r(0, 3), 2)) -- past the end: refused
      if sent[1] and sent[1]:byte(5) == 0x7E and not meddled(getting) then error("READ past the end answered") end
    elseif not head and not meddled(getting) then
      error("GET not answered")
    end                         -- (else refused: a performance was loading)
    require("hooks").off("midi.out", getting.hook)
    sent, getting = nil, nil
  elseif x == 4 then            -- UNLOAD, maybe deleting
    sx(string.char(4, r(0, 1)), pick(FuzzNames))
  elseif x == 5 then            -- READ, at random
    sx("\x09", num(r(0, 16383), 2))
  else                          -- anything after the header (but a reboot: not sent, above)
    local body = random_bytes(r(0, 40), r(1, 2) == 1 and 127 or 255) .. (r(1, 2) == 1 and "\xF7" or "")
    if body == string.char(require("scripts").Commands.reboot, 0xF7) then body = "\xF7" end
    require("midi").input("virtual", Head .. body)
  end
  return nil, x
end

-- Scripts made of parts: a hook's or a task's body, each a line or two (NAME: the script's)
local Points = { "midi.note_on", "midi.note_off", "midi.cc", "midi.pitch_bend", "midi.program", "midi.panic",
  "midi.out", "tick", "ui.event", "osc.message", "performance.applied", "menu.build", "screen.layout" }
local Bodies = {
  "error('gen')", "error({})", "error(nil)", "return true", "return false", "return 0/0", "return {}",
  "if type(msg) == 'table' and msg.data then msg.data[1] = %d end",
  "if type(msg) == 'table' and msg.data then msg.data[2] = %d end",
  "if type(msg) == 'table' then msg.data = nil end", "if type(msg) == 'table' then msg.status = %d end",
  "require('scripts').unload(NAME)", "require('hooks').off(POINT, me)",
  "require('midi').note_on(%d, %d, 100)", "require('midi').note_off(%d, %d)", "require('midi').panic()",
  "require('sched').after(%d, function() error('later') end)",
  "require('sched').every(%d, function() n = n + 1 if n > 50 then return false end end)",
  "local t = {} for i = 1, 2000 do t[i] = { i } end", "collectgarbage('step')",
  "require('performance').set_setting(1, 'transpose', %d)",
}
local Numbers = { 0, 1, 16, 60, 127, 128, -1, 255, 1e9 }

local function generated(name)
  local lines = { "local n = 0", ("local NAME = %q"):format(name) }
  local function body()        -- (in a block of its own: a return before other parts compiled not at all)
    local b = pick(Bodies):gsub("%%d", function() return tostring(pick(Numbers)) end)
    return "do " .. b .. " end"
  end
  for _ = 1, r(1, 4) do
    local point = pick(Points)
    local parts = {}
    for k = 1, r(1, 3) do parts[k] = body() end
    lines[#lines + 1] = ("do local POINT = %q local me me = require('hooks').on(POINT, function(ch, a, b, msg) %s end%s) end")
      :format(point, table.concat(parts, " "), r(1, 3) == 1 and (", { order = %d }"):format(r(-5, 20)) or "")
  end
  if r(1, 3) == 1 then lines[#lines + 1] = ("require('sched').every(%d, function() %s end)"):format(r(1, 50), body()) end
  if r(1, 4) == 1 then lines[#lines + 1] = ("return { unload = function() %s end }"):format(body())
  elseif r(1, 8) == 1 then lines[#lines + 1] = body() end
  return table.concat(lines, "\n") .. "\n"
end

function Do.scripts()
  local scripts = require "scripts"
  local name = pick(GenNames)
  local x = r(1, 4)
  say("scripts", name, x)
  if x == 1 then scripts.unload(name)
  else
    made_loads = made_loads + 1
    scripts.load(name, generated(name))
    local midi = require "midi"
    for _ = 1, r(1, 6) do
      local ch, note = r(0, 15), r(0, 127)
      midi.input("virtual", string.char(0x90 + ch, note, r(1, 127)))
      if r(1, 4) == 1 then midi.input("virtual", string.char(0xB0 + ch, r(0, 127), r(0, 127))) end
      midi.input("virtual", string.char(0x80 + ch, note, 0))
    end
  end
end

-- The faults that count: not the made scripts' own, whose place or text names them (fuzzlib.meant:
-- a message a hook broke is reported at the MIDI point, the hook named in the text)
local function our_faults() return fuzzlib.faults() end

local function unload_generated()
  for _, name in ipairs(GenNames) do require("scripts").unload(name) end
end

local Kinds = { "console", "config", "config", "targets", "targets", "osc", "osc", "voices",
  "voices", "json", "sysex", "sysex", "screen", "screen", "scripts", "scripts" }

local function one()
  local kind = pick(Kinds)
  try(kind, Do[kind])
  stats[kind] = stats[kind] + 1
end

-- What it makes go wrong on purpose, as run-fuzz.sh finds it in the log (plain text): set's error for a
-- value that is not Lua, as typed ("value:1:"); mod's for an expression of words; the scripts it uploads
M.Expected = { "value:1:", "mod:1:", "fzs1", "fzs2", "fzs3", "fzg1", "fzg2", "fzg3" }

-- The failures that count: the errors caught, and what was thrown
local function failures() return our_faults() + nthrows end

-- Steps played again, as the report gives them (a test of a failure)
function M.replay(list) run:replay(list) end

-- verbose: a step number, from which each is logged (true: from the first)
function M.start(seconds, seed, per_tick, verbose)
  steps = fuzzlib.steps(seed or 1)
  r = steps.r
  run = fuzzlib.runner("fuzzapi", steps, one, failures)
  run.verbose = verbose == true and 1 or verbose
  paths = {}
  for _, s in ipairs(config.schema) do
    -- not the Lua watchdog's, the network's or the log's (the run needs
    -- them: with the log off, the test runner sends no more commands)
    local top = s[1]:match("^[^.]+")
    if top ~= "lua" and top ~= "network" and top ~= "debug" then paths[#paths + 1] = s[1] end
  end
  local perf = require("performance")
  perf_text = require("perfjson").text("performance",
    require("perfjson").performance(perf.capture(), nil, N.md_tg_count(), "fuzz"))
  collectgarbage()
  memory0 = collectgarbage("count")
  faults0 = 0
  for _, n in pairs(fault.counts) do faults0 = faults0 + n end
  fuzzlib.meant(M.Expected)
  stop_at = sched.now() + (seconds or 60) * 1e6
  finished = false
  -- (its own task: a System Reset, which OSC's /midi/raw can send, does not stop it, and is fuzzed too)
  task = sched.own.every(5, function()
    if sched.now() >= stop_at then finished = true unload_generated() return false end
    run:tick(per_tick or 2)
    stats.ticks = stats.ticks + 1
  end)
end

local function down_notes()
  local n = 0
  for tg = 1, N.md_tg_count() do n = n + select(2, S.voice_count(tg)) end
  return n
end

function M.report(log)
  log = log or print
  local fails = {}
  local function need(ok, what) if not ok then fails[#fails + 1] = what end end
  local why = run:report(log)    -- (first: what it watched, and a failure made short)
  need(why == nil, why)
  for _, kind in ipairs(Kinds) do
    need(stats.ticks < 1000 or stats[kind] > 0, "no " .. kind .. " step played")
  end
  -- (done: it came to its end; one that was cancelled, by a System Reset say, played on no more)
  local state = finished and "done" or sched.now() >= stop_at and "cancelled before its end" or "still running"
  need(finished, "the task " .. state)
  log(("fuzzapi: %d ticks; console %d, config %d, targets %d, osc %d, voices %d, json %d, sysex %d, screen %d (%d refused), scripts %d; task %s")
    :format(stats.ticks, stats.console, stats.config, stats.targets, stats.osc, stats.voices,
      stats.json, stats.sysex, stats.screen, stats.screen_refused, stats.scripts, state))
  for _, name in ipairs(FuzzNames) do   -- the scripts the SysEx fuzz loaded or stored
    require("scripts").unload(name)
    require("scripts").delete(name)
  end
  local n = 0
  for key, count in pairs(throws) do
    n = n + count
    log(("fuzzapi: throw x%d %s"):format(count, key))
  end
  log(("fuzzapi: throws: %d"):format(n))
  need(n == 0, "throws")
  local kinds = {}
  for what in pairs(slow) do kinds[#kinds + 1] = what end
  table.sort(kinds, function(a, b) return slow[a] > slow[b] end)
  for i = 1, math.min(10, #kinds) do log(("fuzzapi: slowest %s: %d us"):format(kinds[i], slow[kinds[i]])) end
  unload_generated()
  local faults = our_faults()
  for where, count in pairs(fault.counts) do log(("fuzzapi: errors at %s: %d"):format(where, count)) end
  log(("fuzzapi: of them made on purpose: %d"):format(fuzzlib.meant_count()))
  log(("fuzzapi: errors caught: %d (before: %d)"):format(faults, faults0))
  need(faults == 0, "errors caught")
  for _, s in ipairs(config.schema) do config.set(s[1], nil) end
  local screen = require "screen"
  screen.reset()                -- (the colours too)
  if screen.stats().available == 1 then   -- every cell drawn right
    screentest.settled(function(ok, what)
      log("fuzzapi: screen: " .. what)
      need(ok, "screen cells wrong")
    end)
  end
  N.md_mute_set(0)
  require("actions").run("panic")
  require("menu").event("home")
  local down = down_notes()
  log(("fuzzapi: notes down after panic: %d"):format(down))
  need(down == 0, "notes down after panic")
  collectgarbage()
  log(("fuzzapi: Lua memory %d KB, was %d KB"):format(collectgarbage("count"), memory0))
  log("fuzzapi: verdict " .. (#fails == 0 and "PASS" or "FAIL (" .. table.concat(fails, "; ") .. ")"))
end

return M
