-- Test of the Pi over MIDI, beyond sending a performance (perfsysex.lua):
-- what it says it is (the Identity Request), the performance read back (GET, then READ for each piece), scripts kept
-- in the library (BEGIN's flag 2), and the scripts a performance needs
-- (its load_scripts: scripts.need).
-- Run with the console command "test pimidi".
--
-- Identity Request: answered once, to where it came from, for any device ID,
-- with lua.script_sysex off and from the network too; a reply, or a message
-- that is not quite a request, is not answered; a midi.in hook may take it.
-- GET and READ: the pieces, put together, are performance.export_text();
-- what is asked out of turn, or while a performance loads, or with the
-- upload off, is refused; the Pi's own answers echoed back are ignored.
-- load_scripts: each script named is loaded from the library before the
-- performance.load hook (so it sees its data), saved with the performance,
-- and unloaded when the next one does not name it; a script loaded or
-- replaced another way stays; a missing, broken or badly named one is
-- said, and the performance still plays. Leaves the synthesizer as it
-- found it (a checkpoint), and the card.

local ffi = require "ffi"
local bit = require "bit"
local N = require "native"
local events = require "events"
local hooks = require "hooks"
local datafile = require "datafile"
local lfs = require "lfs"
local scripts = require "scripts"
local midi = require "midi"
local performance = require "performance"
local checkpoint = require "checkpoint"
local hash = require "tests.hash"

local M = {}

local Header = { 0xF0, 0x7D, 0x4D, 0x44 }
local St = scripts.Status
local Names = { "tneed_a", "tneed_b", "tneed_c", "tneed_d", "tneed_e", "tneed_bad" }

local function settle()
  local limit = N.md_clock_us() + 5000000
  while performance.busy() and N.md_clock_us() < limit do
    N.md_watchdog_kick()
    performance.tick()
  end
  return not performance.busy()
end

local function cat(...)
  local t = {}
  for _, part in ipairs({ ... }) do
    for _, b in ipairs(part) do t[#t + 1] = b end
  end
  return t
end
local function num(v, k)
  local t = {}
  for i = 1, k do t[i] = v % 128; v = math.floor(v / 128) end
  return t
end
local function number(t, i, k)
  local v = 0
  for j = k - 1, 0, -1 do v = v * 128 + t[i + j] end
  return v
end
local function bytes_of(s)
  local t = {}
  for i = 1, #s do t[i] = s:byte(i) end
  return t
end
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
-- t[from..to], packed 7 in 8, as text
local function unpack_(t, from, to)
  local out = {}
  local i = from
  while i <= to do
    local high = t[i]
    for k = 0, 6 do
      if i + 1 + k > to then break end
      out[#out + 1] = string.char(t[i + 1 + k] + bit.lshift(bit.band(bit.rshift(high, k), 1), 7))
    end
    i = i + 8
  end
  return table.concat(out)
end
local function fnv(s)
  local h = 2166136261
  for i = 1, #s do
    h = bit.bxor(h, s:byte(i)) % 4294967296
    h = (h * 403 + (h % 256) * 16777216) % 4294967296
  end
  return h
end

-- What the Pi sends back to the "test" device, kept, not sent
local out = {}
local function catch(device, data, n)
  if device ~= "test" then return end
  local t = {}
  for i = 0, n - 1 do t[i + 1] = data[i] end
  out[#out + 1] = t
  return true
end

local function sysex(t)
  local buf = ffi.new("uint8_t[?]", #t, t)
  return scripts.sysex("test", buf, #t, 0)
end

-- Sends a script (flags: BEGIN's); the status of END, or the first not ok
local function send_script(name, text, flags)
  local st = sysex(cat(Header, { 1, flags }, num(#text, 3), bytes_of(name), { 0xF7 }))
  if st ~= St.ok then return st end
  local seq = 0
  for i = 1, #text, 256 do
    st = sysex(cat(Header, { 2 }, num(seq, 2), pack(text:sub(i, i + 255)), { 0xF7 }))
    if st ~= St.ok then return st end
    seq = seq + 1
  end
  return sysex(cat(Header, { 3 }, num(fnv(text), 5), { 0xF7 }))
end

-- The Identity Request, as it comes in: through the MIDI input's queue
local function identity(check)
  local answers, device, cable = {}, nil, nil
  local function keep(dev, data, n, cab)
    device, cable = dev, cab
    answers[#answers + 1] = ffi.string(data, n)
    return true
  end
  hooks.on("midi.out", keep)
  local function ask(dev, bytes, cab)
    answers, device, cable = {}, nil, nil
    N.md_midi_inject(dev, ffi.new("uint8_t[?]", #bytes, bytes), #bytes, cab or 0)
    events.drain()
    return #answers == 1 and answers[1] or nil
  end
  local function request(id) return { 0xF0, 0x7E, id, 0x06, 0x01, 0xF7 } end
  local function reply(id)
    local v = midi.version_bytes(require "buildinfo")
    return string.char(0xF0, 0x7E, id, 0x06, 0x02, 0x7D, 0x4D, 0x44, 0, 0, v[1], v[2], v[3], v[4], 0xF7)
  end

  check(ask("umidi1", request(0x7F), 2) == reply(0x7F), "identity: the reply, once")
  check(device == "umidi1" and cable == 2, "identity: to the port and cable it came from")
  check(ask("umidi1", request(0)) == reply(0) and ask("umidi1", request(0x10)) == reply(0x10),
        "identity: any device ID, given back")
  local data = answers[1] or "\255\255"
  check(not data:sub(2, -2):find("[\128-\255]"), "identity: 7 bits a byte")
  answers = {}
  midi.input("udp", string.char(unpack(request(0x7F))))         -- (no such device here to inject it on)
  check(#answers == 1 and answers[1] == reply(0x7F) and device == "udp", "identity: from the network")
  local enabled = scripts.sysex_enabled
  scripts.sysex_enabled = false
  check(ask("umidi1", request(0x7F)) == reply(0x7F), "identity: with script SysEx off")
  scripts.sysex_enabled = enabled

  local quiet = true
  for _, bytes in ipairs {
    { reply(0x7F):byte(1, -1) },                -- (another synth's answer, or our own echoed)
    { 0xF0, 0x7E, 0x7F, 0x06, 0xF7 },           -- short
    { 0xF0, 0x7E, 0x7F, 0x06, 0x01 },           -- no end
    { 0xF0, 0x7E, 0x7F, 0x06, 0x01, 0, 0xF7 },  -- long
    { 0xF0, 0x7F, 0x7F, 0x06, 0x01, 0xF7 },     -- real time: MMC's stop
    { 0xF0, 0x7E, 0x7F, 0x06, 0x03, 0xF7 },
  } do
    ask("umidi1", bytes)
    quiet = quiet and #answers == 0
  end
  check(quiet, "identity: a reply, or not quite a request: no answer")

  local seen
  local function take(_, bytes, n)
    seen = n == 6 and bytes[3] == 6
    return true
  end
  hooks.on("midi.in", take)
  check(ask("umidi1", request(0x7F)) == nil and #answers == 0 and seen, "identity: a midi.in hook may take it")
  hooks.off("midi.in", take)

  local function version(tag, describe)
    return table.concat(midi.version_bytes(tag and { tag = tag, describe = describe }), ".")
  end
  check(version("lua-1.6", "lua-1.6") == "1.6.0.0" and version("lua-1.4.1", "lua-1.4.1") == "1.4.1.0",
        "identity: a release's version")
  check(version("lua-1.6", "lua-1.6-8-g9f480619-dirty") == "1.6.0.1" and version("lua-1.6", "lua-1.6-dirty") == "1.6.0.1",
        "identity: a build after it")
  check(version("", "9f48061") == "0.0.0.1" and version() == "0.0.0.1" and version("v2026.1.2.3", "") == "127.1.2.1",
        "identity: no tag, no build information, a number too large")
  hooks.off("midi.out", keep)
end

-- A test script: counts its loads and unloads, and keeps the x of its
-- data in the performance, as the performance.load hook gives it
local function source(name)
  return ([[
local hooks = require "hooks"
local T = rawget(_G, "TNEED") or {}
rawset(_G, "TNEED", T)
local me = %q
T[me .. ".loads"] = (T[me .. ".loads"] or 0) + 1
hooks.on("performance.load", function(p)
	T[me .. ".seen"] = type(p.scripts) == "table" and type(p.scripts[me]) == "table" and p.scripts[me].x or false
end)
return { unload = function() T[me .. ".unloads"] = (T[me .. ".unloads"] or 0) + 1 end }
]]):format(name)
end

local function exists(path) return lfs.attributes(path) ~= nil end
local function library(name) return scripts.LibraryDir .. "/" .. name .. ".lua" end
local function dir(name) return scripts.Dir .. "/" .. name .. ".lua" end

-- Applies the performance root with load_scripts = names (and data for
-- tneed_a)
local function apply(root, names, x)
  local r = {}
  for k, v in pairs(root) do r[k] = v end
  r.load_scripts = names
  r.scripts = x and { tneed_a = { x = x } } or nil
  performance.apply_table(r)
  return settle()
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

  settle()
  local cp = checkpoint.take()
  rawset(_G, "TNEED", {})
  local T = rawget(_G, "TNEED")
  identity(check)
  hooks.on("midi.out", catch)

  -- GET, then READ each piece
  local text = performance.export_text()
  out = {}
  check(sysex(cat(Header, { 8, 0, 0xF7 })) == St.ok, "GET")
  local from = require("native").md_clock_us()  -- (it is made in several passes of the main loop)
  while not out[1] and require("native").md_clock_us() - from < 5e6 do require("sched").run() end
  local head = out[1]
  check(#out == 1 and head[5] == 0x7E and head[6] == 8 and #head == 15 and head[15] == 0xF7, "GET: its answer")
  check(number(head, 7, 3) == #text, "GET: the size")
  check(number(head, 10, 5) == fnv(text), "GET: the hash")
  local parts, pieces, seq = {}, math.ceil(#text / scripts.SendChunk), 0
  local in_turn = true
  while seq < pieces do
    out = {}
    if sysex(cat(Header, { 9 }, num(seq, 2), { 0xF7 })) ~= St.ok or #out ~= 1 then break end
    local m = out[1]
    in_turn = in_turn and m[5] == 0x7E and m[6] == 9 and number(m, 7, 2) == seq and m[#m] == 0xF7
    parts[#parts + 1] = unpack_(m, 9, #m - 1)
    seq = seq + 1
  end
  check(seq == pieces and in_turn, "READ: every piece, in turn")
  check(table.concat(parts) == text, "READ: the performance")
  out = {}
  check(sysex(cat(Header, { 9 }, num(pieces, 2), { 0xF7 })) == St.no_transfer and #out == 1
        and out[1][5] == 0x7F and out[1][6] == 9 and out[1][7] == St.no_transfer, "READ past the end: refused")
  check(sysex(cat(Header, { 8, 5, 0xF7 })) == St.bad_message, "GET of something else: refused")
  check(sysex(cat(Header, { 9, 0, 0xF7 })) == St.bad_message, "READ cut short: refused")
  out = {}
  check(sysex(cat(Header, { 0x7E, 9, 0, 0, 1, 2, 0xF7 })) == nil and #out == 0, "an answer echoed: ignored")
  performance.apply_table(cp.performance)
  check(sysex(cat(Header, { 8, 0, 0xF7 })) == St.busy, "GET while a performance loads: busy")
  check(settle(), "loaded")
  scripts.sysex_enabled = false
  check(sysex(cat(Header, { 8, 0, 0xF7 })) == St.disabled, "GET with the upload off: refused")
  scripts.sysex_enabled = true

  -- a script sent to the library: loaded, kept there only; deleted
  check(send_script("tneed_e", source("tneed_e"), 3) == St.ok, "to the library: sent")
  check(scripts.is_loaded("tneed_e") and exists(library("tneed_e")) and not exists(dir("tneed_e"))
        and not exists(dir("tneed_e") .. ".bak"), "to the library: loaded, kept there")
  check(sysex(cat(Header, { 4, 1 }, bytes_of("tneed_e"), { 0xF7 })) == St.ok
        and not scripts.is_loaded("tneed_e") and not exists(library("tneed_e")), "to the library: deleted")

  -- the scripts a performance needs
  for _, name in ipairs({ "tneed_a", "tneed_b", "tneed_c" }) do scripts.store(name, source(name), true) end
  scripts.store("tneed_bad", "this is not Lua (", true)
  local root = performance.capture()
  check(apply(root, "tneed_a", 5) and scripts.is_loaded("tneed_a") and T["tneed_a.loads"] == 1,
        "need: loaded from the library")
  check(T["tneed_a.seen"] == 5, "need: loaded before the performance.load hook")
  check(performance.load_scripts == "tneed_a" and performance.capture().load_scripts == "tneed_a",
        "need: saved with the performance")
  check(performance.export_text():find('"load_scripts": "tneed_a"', 1, true) ~= nil, "need: exported")
  check(apply(root, "tneed_a", 6) and T["tneed_a.loads"] == 1 and T["tneed_a.seen"] == 6,
        "need: named again, kept (not loaded again)")
  check(apply(root, "tneed_b  tneed_b") and not scripts.is_loaded("tneed_a") and T["tneed_a.unloads"] == 1
        and scripts.is_loaded("tneed_b") and T["tneed_b.loads"] == 1, "need: the next one's, the last one's gone")
  check(apply(root, "") and not scripts.is_loaded("tneed_b"), "need: none")

  scripts.load("tneed_c", source("tneed_c"), "console")
  check(apply(root, "tneed_c") and apply(root, "") and scripts.is_loaded("tneed_c"),
        "need: one loaded another way stays")
  scripts.unload("tneed_c")
  check(apply(root, "tneed_a") and scripts.load("tneed_a", source("tneed_a"), "SysEx")
        and apply(root, "") and scripts.is_loaded("tneed_a"), "need: one replaced another way stays")
  scripts.unload("tneed_a")

  local problems = scripts.need("tneed_missing tneed_bad a.b")
  check(#problems == 3 and problems[1] == "a.b: not a script name"
        and problems[2]:find("^tneed_missing: not on the card") ~= nil and problems[3]:find("^tneed_bad: ") ~= nil,
        "need: missing, broken, badly named: said")
  check(not scripts.is_loaded("tneed_bad") and not scripts.is_loaded("tneed_missing"), "need: and not loaded")
  scripts.errors.tneed_bad = nil
  check(apply(root, "tneed_missing tneed_b") and scripts.is_loaded("tneed_b"), "need: the others still load")

  scripts.store("tneed_d", source("tneed_d"))           -- (lua/scripts, not the library)
  check(#performance.set_load_scripts("  tneed_d ") == 0 and performance.load_scripts == "tneed_d"
        and scripts.is_loaded("tneed_d") and not scripts.is_loaded("tneed_b"), "need: from lua/scripts, set by hand")
  check(#performance.set_load_scripts("") == 0 and not scripts.is_loaded("tneed_d"), "need: none, set by hand")

  -- as it was
  hooks.off("midi.out", catch)
  for _, name in ipairs(Names) do
    if scripts.is_loaded(name) then scripts.unload(name) end
    scripts.delete(name)
    scripts.errors[name] = nil
  end
  checkpoint.restore(cp)
  check(settle() and performance.load_scripts == (cp.performance.load_scripts or ""), "as it was")
  local left = false
  for _, name in ipairs(Names) do
    left = left or exists(library(name)) or exists(dir(name)) or scripts.is_loaded(name)
  end
  check(not left, "the card as it was")
  rawset(_G, "TNEED", nil)

  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
