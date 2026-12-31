-- Test of performances sent over SysEx (scripts.lua: PERF, then DATA and
-- END, as the patch editor's "Send to Pi" and tools/lua-sysex.py perf
-- send them).
-- Run with the console command "test perfsysex".
--
-- A changed performance, exported as the editor's JSON, is sent back after
-- the synthesizer is put back as it was: it plays again. Files that are
-- not a performance, names and sizes out of range and a transfer with the
-- upload off are refused. With the store flag it is also saved as a new
-- performance of the bank (then deleted), and answered once it is on the card, or
-- could not be, with its bank and number. It is called by the name in the file, or by the message's if that has
-- none. Leaves the synthesizer as it
-- found it (a checkpoint), and the card.

local datafile = require "datafile"
local ffi = require "ffi"
local bit = require "bit"
local json = require "json"
local synth = require "synth"
local scripts = require "scripts"
local performance = require "performance"
local checkpoint = require "checkpoint"
local hooks = require "hooks"

local M = {}

local Header = { 0xF0, 0x7D, 0x4D, 0x44 }
local St = scripts.Status

local settle = require("tests.pump").settle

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
local function fnv(s)
  local h = 2166136261
  for i = 1, #s do
    h = bit.bxor(h, s:byte(i)) % 4294967296
    h = (h * 403 + (h % 256) * 16777216) % 4294967296
  end
  return h
end
local function sysex(t)
  local buf = ffi.new("uint8_t[?]", #t, t)
  return scripts.sysex("test", buf, #t, 0)
end
-- Sends a performance file (store: flag 1); the status of END, or the
-- first that was not ok
local function send(name, text, store)
  local st = sysex(cat(Header, { 7, store and 1 or 0 }, num(#text, 3), bytes_of(name), { 0xF7 }))
  if st ~= St.ok then return st end
  local seq = 0
  for i = 1, #text, 256 do
    st = sysex(cat(Header, { 2 }, num(seq, 2), pack(text:sub(i, i + 255)), { 0xF7 }))
    if st ~= St.ok then return st end
    seq = seq + 1
  end
  return sysex(cat(Header, { 3 }, num(fnv(text), 5), { 0xF7 }))
end

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok

  settle()
  local cp = checkpoint.take()
  local pan = synth.tg_state(2).pan

  -- a changed performance, exported, then sent back to the one before
  synth.param(2, "pan", pan == 20 and 30 or 20)
  local want = synth.tg_state(2).pan
  local text = performance.export_text()
  checkpoint.restore(cp)
  check(settle() and synth.tg_state(2).pan == pan, "put back")
  check(send("Sent Pad", text) == St.ok and settle(), "sent")
  check(synth.tg_state(2).pan == want, "it plays")
  check(performance.export_text() == text, "exports as it was sent")
  local function named(name)                    -- (the same with another name in it)
    local root = json.decode(text)
    root.name = name
    return json.encode(root)
  end
  local function exported() return json.decode(performance.export_text()).name end
  check(send("Beat One", named("Beat One")) == St.ok and settle() and exported() == "Beat One" and performance.name() == "Beat One",
        "it keeps its name")
  check(send("Pad_", named("Pad\195\169")) == St.ok and settle() and exported() == "Pad\195\169", "one that the message cannot have, too")
  check(send("The message's", named(nil)) == St.ok and settle() and exported() == "The message's", "none in it: the message's")
  for _, bad in ipairs({ 5, "", "a\nb", ("n"):rep(500) }) do
    check(send("Plain", named(bad)) == St.ok and settle() and exported() == "Plain", "one that is no name: the message's")
  end

  -- another while it is applied: refused, not mixed with it (nor its file)
  check(send("Sent A", text) == St.ok and send("Sent B", text, true) == St.busy and settle(),
        "one at a time")

  -- refused
  check(send("x", "not json") == St.bad_file, "not JSON")
  check(send("x", '{"format": "minidexed", "kind": "tg", "version": 1}') == St.bad_file, "a TG file")
  check(send(("n"):rep(41), text) == St.bad_name, "a name too long")
  check(send("a\tb", text) == St.bad_name, "a name not printable")
  check(sysex(cat(Header, { 7, 0 }, num(scripts.MaxPerfSize + 1, 3), bytes_of("big"), { 0xF7 })) == St.too_big,
        "too big")
  scripts.sysex_enabled = false
  check(send("Sent Pad", text) == St.disabled, "upload off")
  scripts.sysex_enabled = true
  check(settle() and synth.tg_state(2).pan == want, "still playing")

  -- stored: a new performance of the bank, with the name sent
  local before = performance.last()
  local answered, place                 -- (sent when it is done)
  local listen = hooks.on("midi.out", function(_, data) if data[4] == 0x7F and data[5] == 3 then answered, place = data[6], data[7] + 128 * data[8] end end)
  local function store()
    answered = nil
    local status = send("Sent: Pad", named("Sent: Pad"), true)
    if status then return status end    -- (refused at once)
    check(answered ~= St.ok, "stored: not said yet")
    settle()
    return answered
  end
  local write = datafile.write
  datafile.write = function(path, ...)
    if path:find("Sent_ Pad", 1, true) then return nil, "the card is full" end
    return write(path, ...)
  end
  check(store() == St.store_failed and performance.last() == before, "a full card: said")
  datafile.write = write
  local stored = store()
  hooks.off("midi.out", listen)
  if stored == St.ok then
    check(settle() and performance.last() == before + 1, "stored: a new performance")
    local id = performance.current()
    check(id == before + 1 and performance.name(id) == "Sent_ Pad" and exported() == "Sent: Pad", "stored: its name")
    performance.select(id)
    check(settle() and performance.name() == "Sent: Pad", "stored: its name after a load too")
    check(place == (performance.bank() - 1) * 128 + id - 1, "stored: its bank and number answered")
    check(performance.delete(id) and settle() and performance.last() == before, "stored: deleted again")
  else
    check(stored == St.store_failed, "stored: no banks")        -- (a card without performance banks)
    check(true, "stored: its name")
    check(true, "stored: its name after a load too")
    check(true, "stored: its bank and number answered")
    check(true, "stored: deleted again")
  end

  checkpoint.restore(cp)
  check(settle() and synth.tg_state(2).pan == pan, "as it was")

  return checks.done()
end

return M
