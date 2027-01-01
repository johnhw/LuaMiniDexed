-- upload.lua: what comes over MIDI SysEx, and goes back: scripts and performances sent to the Pi, its performance and
-- what the synth has read from it, values asked for by name (remote.lua). midi.lua gives the messages to it; the patch
-- editor and tools/lua-sysex.py speak it.
--
--   upload.sysex(device, data, n, cable)   a message: the status sent back
--   upload.configure(cfg)         the settings (live)
--   upload.reset()                what was on its way is forgotten (scripts.reset)
--   upload.Header                 F0 7D 4D 44, MiniDexed's SysEx (below; the operators' extension's too)
--   upload.put_header(buf)        writes it into buf[0..3]
--   upload.is_ours(data, n)       true if data begins with it (and has a command and F7)
--   upload.Commands, Texts, Status   the commands', a GET's and the answers' numbers by name (the patch editor's schema
--                                 and tools/lua-sysex.py take them from here)
--   upload.MaxSize, MaxPerfSize   the largest script, performance (bytes)
--   upload.MaxNameLength          the longest performance name
--
-- (lua.script_sysex = false turns it off; from network MIDI,
-- M.NetworkDevices, only with lua.script_sysex_network on). The messages are
-- F0 7D 4D 44 <command> ... F7 (7D: the non-commercial manufacturer ID,
-- 4D 44: "MD"); numbers are 7 bits a byte, least significant first:
--
--   01 BEGIN   flags(1) size(3) name...   flags: 1 store on the SD card
--                                         (in scripts.Dir; with 2, in scripts.LibraryDir)
--   02 DATA    seq(2) data...             data packed 7 in 8: a byte with
--                                         the top bits of the next (up to)
--                                         7 bytes, bit 0 for the first
--   03 END     hash(5)                    FNV-1a of the source: load it
--   04 UNLOAD  flags(1) name...           flags: 1 also delete the file
--                                         (from scripts.Dir and .LibraryDir)
--   05 RESET   flags(1)                   a full reset; flags: 1 in safe
--                                         mode (C++ takes it, not
--                                         answered: see luaengine.h; as
--                                         REBOOT, with lua.script_sysex
--                                         off too, not from the network
--                                         unless allowed)
--   06 REBOOT                             restart the Pi (not answered;
--                                         works with lua.script_sysex off
--                                         too, but not from the network
--                                         unless allowed, as the others)
--   0A REBOOT  mode(1)                    into a mode, for the next boot only
--                                         (bootmode.h's number; 0 opens a locked
--                                         card). C++ takes it, in a lockdown too
--   07 PERF    flags(1) size(3) name...   BEGIN of a performance, not a
--                                         script (then DATA and END); flags:
--                                         1 save it on the SD card
--   08 GET     what(1)                    the current performance as the
--                                         patch editor's JSON (what: 0),
--                                         answered with
--                                         7E 08 size(3) hash(5); what 1: what
--                                         the synth has, its parameters; what
--                                         2, bank(3): that bank's voices
--                                         (remote.lua; before them only 0, and
--                                         bad_message for the others)
--   09 READ    seq(2)                     its seq'th M.SendChunk bytes,
--                                         answered with 7E 09 seq(2)
--                                         data... (packed 7 in 8, as DATA)
--   0B ASK     number(2) text...          values asked for, set or watched, by
--                                         name (remote.lua): the text is JSON,
--                                         in ASCII; answered with
--                                         7E 0B number(2) text...: number is
--                                         the asker's own, any
--
-- Each message is answered on the device it came from with
-- F0 7D 4D 44 7F <command> <status> seq(2) F7 (status: M.Status), but a
-- GET, READ or ASK that is done with its 7E answer instead (ASK's seq: its
-- number). The reader asks for
-- each piece in turn, so a slow link is not overrun; GET keeps the text
-- until the next GET. tools/lua-sysex.py makes the messages from a file.
--
-- A performance (PERF) is the patch editor's JSON file (perfjson.lua), up
-- to M.MaxPerfSize bytes. At END it is played at once, as the console's "perf
-- import" does, and is called by the "name" in it, which GET gives back (it has none that
-- will do: the message's name, up to 40 printable characters). With flag 1 it is also saved as a new
-- performance of the current bank, in a file of the message's name, and the answer's seq is where:
-- (bank - 1) * 128 + number - 1, both from 1 (0, bank 1's first, is no new one's: a kernel that does
-- not tell). Not a performance file: status bad_file.
-- (The patch editor's "Send to Pi" and tools/lua-sysex.py perf send it.)
-- Commands 0x10-0x13 are the operators' extension's (synth.ExtSysEx), not
-- this module's: midi.lua gives them to the TGs, as a DX7 voice dump.

local ffi = require "ffi"
local bit = require "bit"
local card = require "card"
local config = require "config"
local fault = require "fault"
local hooks = require "hooks"
local native = require "native"
local sched = require "sched"
local scripts = require "scripts"
local util = require "util"
-- Midi and performance are required where used, as they require this module; perfjson and remote too, as the boot
-- does not load them.

local log = util.logger("upload")
local band, bor, rshift, lshift = bit.band, bit.bor, bit.rshift, bit.lshift

local M = {}

M.Header = { 0xF0, 0x7D, 0x4D, 0x44 }   -- (7D: non-commercial; 4D 44: "MD")

function M.put_header(buf)
  local h = M.Header
  buf[0], buf[1], buf[2], buf[3] = h[1], h[2], h[3], h[4]
end

function M.is_ours(data, n)
  local h = M.Header
  return n >= 6 and data[0] == h[1] and data[1] == h[2] and data[2] == h[3] and data[3] == h[4]
end

M.MaxSize = 65536               -- the largest script accepted over SysEx
M.MaxNameLength = 40            -- a performance's name sent over SysEx
M.MaxPerfSize = 262144          -- the largest performance file
M.SendChunk = 256               -- bytes of a READ's answer
M.Fixed = { SendChunk = true }          -- (it sizes send_buf: modules may not set it)

---------------------------------------------------------------------------
-- The numbers of its messages

M.Status = {
  ok = 0, bad_message = 1, no_transfer = 2, too_big = 3, bad_data = 4,
  lua_error = 5, store_failed = 6, disabled = 7, bad_name = 8, not_loaded = 9,
  bad_file = 10, busy = 11,
}
local St = M.Status
-- The commands (the byte after the header), by name; the patch editor's
-- schema and tools/lua-sysex.py take them from here (reset and reboot_mode: C++ takes
-- them, mididevice.cpp; 0x10 to 0x13 are the operators' extension's)
M.Commands = { begin = 1, data = 2, ["end"] = 3, unload = 4, reset = 5, reboot = 6, reboot_mode = 0x0A, perf = 7, get = 8,
  read = 9, ask = 0x0B, send = 0x7E, reply = 0x7F }
-- What a GET asks for (its what), by name
M.Texts = { performance = 0, description = 1, bank = 2 }
local C = M.Commands
local Begin, Data, End, Unload, Reboot, Perf, Get, Read, Ask = C.begin, C.data, C["end"], C.unload,
  C.reboot, C.perf, C.get, C.read, C.ask
local Send, Reply = C.send, C.reply

M.sysex_enabled = true
M.sysex_network = false         -- from M.NetworkDevices too
M.NetworkDevices = { rtp = true, udp = true, osc = true, ble = true, web = true }   -- (RTP-MIDI, UDP MIDI, OSC's /midi/raw, Bluetooth, a browser's page: anyone on the network, or near)
-- Those of them that the live page comes by, and are off until they are set: they may look, and set parameters, as
-- they may play. Not load or store
M.LookDevices = { ble = true, web = true }
-- STEPS: 1 begin, 2 data by number, 3 end: all there and its sum right, then loaded and stored; cut before 3: nothing has changed; retry: a new begin drops the old
-- What each link (a device and its cable) has under way, so that two do not disturb each other: { transfer = { name, size, store,
-- library, performance, buf, got, seq }: what comes; text =: what a GET made; making =: the work that makes it }
local links = {}
local function link_of(device, cable)
  local key = tostring(device) .. " " .. tostring(cable or 0)
  links[key] = links[key] or {}
  return links[key]
end

local fnv1a = util.fnv1a         -- (as tools/lua-sysex.py computes it)
-- A number of k 7-bit bytes from data[i]
local function number(data, i, k)
  local v = 0
  for j = k - 1, 0, -1 do v = v * 128 + band(data[i + j], 0x7F) end
  return v
end

local function text(data, i, j)
  local t = {}
  for k = i, j do t[#t + 1] = string.char(band(data[k], 0x7F)) end
  return table.concat(t)
end

local reply = ffi.new("uint8_t[10]")
M.put_header(reply)
reply[4], reply[9] = Reply, 0xF7
local function answer(device, cable, command, status, seq)
  seq = seq or 0
  reply[5], reply[6] = band(command, 0x7F), status
  reply[7], reply[8] = band(seq, 0x7F), band(rshift(seq, 7), 0x7F)
  require("midi").send(device, reply, 10, cable)
  return status
end

local function begin(link, data, n, performance)
  if n < 11 then return St.bad_message end
  local flags, size = data[5], number(data, 6, 3)
  local name = text(data, 9, n - 2)
  if performance then
    if #name > M.MaxNameLength or name:find("[^\32-\126]") then return St.bad_name end
    if size > M.MaxPerfSize then return St.too_big end
  else
    if not scripts.valid_name(name) then return St.bad_name end
    if size > M.MaxSize then return St.too_big end
  end
  link.transfer = { name = name, size = size, store = band(flags, 1) ~= 0, library = band(flags, 2) ~= 0,
         performance = performance,
         buf = ffi.new("uint8_t[?]", size + 1), got = 0, seq = 0 }
  return St.ok
end

-- Unpacks 7-in-8 data into the transfer buffer
local function data_message(link, data, n)
  local t = link.transfer
  if not t then return St.no_transfer end
  if n < 8 then return St.bad_message end
  local seq = number(data, 5, 2)
  if seq ~= t.seq then return St.no_transfer, seq end
  local i, last = 7, n - 2
  while i <= last do
    local high = data[i]
    i = i + 1
    for k = 0, 6 do
      if i > last then break end
      if t.got >= t.size then link.transfer = nil return St.too_big, seq end
      t.buf[t.got] = bor(band(data[i], 0x7F), lshift(band(rshift(high, k), 1), 7))
      t.got = t.got + 1
      i = i + 1
    end
  end
  t.seq = band(seq + 1, 0x3FFF)
  return St.ok, seq
end

-- What a performance received is called: the name in its file, or else its message's
local function name_of(t, root)
  local name = root.name
  if type(name) == "string" and name ~= "" and #name <= M.MaxNameLength * 4 and not name:find("%c") then return name end
  return t.name                         -- (4 bytes a character at most, in UTF-8)
end

-- A performance file received: played, and saved as a new performance
-- if asked. Nil: it is answered once that is done
local function performance_received(t, text, device, cable)
  local root, err = require("perfjson").read(text, "performance")
  if not root then
    log("performance %s: %s", t.name, err)
    return St.bad_file
  end
  local performance = require "performance"
  -- (one still being applied or saved: this one's sound would go into its
  -- file, or be taken for it)
  if performance.busy() then return St.busy end
  root.name = name_of(t, root)
  log("performance %s received (%d bytes)", t.name, t.size)
  if not t.store then
    performance.apply_table(root)
    return St.ok
  end
  local function stored(saved)
    local seq
    if saved then
      local at = performance.where()
      -- (14 bits: a drive's bank, 129 and up, has no place in them. 0: none is said)
      seq = at.bank <= 128 and (at.bank - 1) * 128 + at.id - 1 or 0
    end
    answer(device, cable, End, saved and St.ok or St.store_failed, seq)
  end
  -- (saved once it plays: one that did not load would give its name to what played before)
  performance.apply_table(root, nil, function(ok)
    if not (ok and performance.save_new(t.name, stored)) then stored(false) end
  end)
end

local function finish(link, data, n, device, cable)
  local t = link.transfer
  link.transfer = nil
  if not t then return St.no_transfer end
  if n < 11 then return St.bad_message end
  local hash = bit.tobit(number(data, 5, 5) % 4294967296)
  if t.got ~= t.size or fnv1a(t.buf, t.size) ~= hash then
    log.warn("%s: wrong size or checksum (%d of %d bytes)", t.name, t.got, t.size)
    return St.bad_data
  end
  local source = ffi.string(t.buf, t.size)
  if t.performance then return performance_received(t, source, device, cable) end
  if not scripts.load(t.name, source, "SysEx") then return St.lua_error end
  if t.store then
    if not scripts.store(t.name, source, t.library) then return St.store_failed end
    if not t.library then scripts.keep_good(t.name, source) end
  end
  return St.ok
end

local function unload(data, n)
  if n < 8 then return St.bad_message end
  local name = text(data, 6, n - 2)
  if not scripts.valid_name(name) then return St.bad_name end
  local was_loaded = scripts.unload(name)
  if band(data[5], 1) ~= 0 then
    if scripts.delete(name) then
      log("deleted %s from the card", name)
      return St.ok
    end
  end
  return was_loaded and St.ok or St.not_loaded
end

-- Sending the performance, or another text (GET, then READ for each piece)
local send_buf = ffi.new("uint8_t[?]", math.max(15, 12 + math.ceil(M.SendChunk * 8 / 7)))       -- (GET's answer: 15)

local function put_number(buf, i, v, k)
  for j = 0, k - 1 do
    buf[i + j] = v % 128
    v = math.floor(v / 128)
  end
  return i + k
end

local function send_head(command)
  M.put_header(send_buf)
  send_buf[4], send_buf[5] = Send, command
  return 6
end

-- What GET may ask for, by its name: fn(data, how many bytes follow the what, step) gives a
-- text, or nil and a status. It calls step() now and then: a text that takes long (32 TGs'
-- performance: 50 to 100 ms on a Pi 4) is made in several passes of the main loop, the notes
-- played between
local make = {}
function make.performance(_, more, step)
  if more > 0 then return nil end
  local performance = require "performance"
  if performance.busy() then return nil, St.busy end
  return performance.export_text(nil, step)
end
function make.description(_, more, step)
  if more > 0 then return nil end
  return require("json").encode(require("remote").description(step), nil, step)
end
function make.bank(data, more)
  if more ~= 3 and more ~= 4 then return nil end        -- (and which synth's: remote.lua)
  local bank = require("remote").bank(number(data, 6, 3), more == 4 and number(data, 9, 1) or nil)
  if not bank then return nil, St.not_loaded end
  return require("json").encode(bank)
end

-- text made, and said how long it is
local function announce(link, what, device, cable, text)
  link.text = text
  local hash = fnv1a(ffi.cast("const uint8_t *", text), #text)
  if hash < 0 then hash = hash + 4294967296 end
  local i = send_head(Get)
  i = put_number(send_buf, i, #text, 3)
  i = put_number(send_buf, i, hash, 5)
  send_buf[i] = 0xF7
  require("midi").send(device, send_buf, i + 1, cable)
  log("%s sent (%d bytes)", what, #text)
end

local function get(link, device, cable, data, n)
  local what
  for name, k in pairs(M.Texts) do if k == data[5] then what = name end end
  if not what or n < 7 then return St.bad_message end
  if link.making then link.making:cancel() end
  link.text = nil
  local later, status = false, St.ok            -- (later: the answer to this message has gone)
  local performance = what == "performance" and require "performance"
  local gone = false                            -- (another performance: the text would be of two)
  link.making = select(2, hooks.as(false, sched.work, function(step)
    -- (data is gone after the first pass: only a bank's number is in it, and is read at once)
    return make[what](data, n - 7, function()
      step()
      gone = performance and performance.busy()
      if gone then error("busy", 0) end
    end)
  end, function(ok, text, why)
    link.making = nil
    if ok and text then
      announce(link, what, device, cable, text)
      return
    end
    if not ok and not gone then fault.report("GET", text) end
    status = gone and St.busy or ok and why or St.bad_message
    if later then answer(device, cable, Get, status) end
  end))
  link.making:go()
  later = true
  return status
end

local function read(link, device, cable, data, n)
  if n ~= 8 then return St.bad_message end
  local seq = number(data, 5, 2)
  local text = link.text
  local from = seq * M.SendChunk
  if not text or from >= #text then return St.no_transfer, seq end
  local i = send_head(Read)
  i = put_number(send_buf, i, seq, 2)
  local last = math.min(from + M.SendChunk, #text)
  for g = from + 1, last, 7 do
    local high, at = 0, i
    i = i + 1
    for k = 0, math.min(6, last - g) do
      local b = text:byte(g + k)
      high = bor(high, lshift(rshift(b, 7), k))
      send_buf[i] = band(b, 0x7F)
      i = i + 1
    end
    send_buf[at] = high
  end
  send_buf[i] = 0xF7
  require("midi").send(device, send_buf, i + 1, cable)
  return St.ok, seq
end

local function ask(_, device, cable, data, n)
  if n < 9 then return St.bad_message end
  local seq = number(data, 5, 2)
  local why = require("remote").ask(device, cable, seq, text(data, 7, n - 2))
  return St[why or "ok"], seq
end

-- A script SysEx message (midi.lua passes F0 7D 4D 44 ... here, before
-- the hooks see it). Returns the status sent back (nil: it comes later, or none does).
local network_warned = false
function M.sysex(device, data, n, cable)
  local command = data[4]
  if command == Reply or command == Send then return end        -- our own answer, echoed
  local looks = M.LookDevices[device] and (command == Get or command == Read or command == Ask)
  if M.NetworkDevices[device] and not M.sysex_network and not looks then
    if not network_warned then
      network_warned = true
      log("script SysEx from %s refused (lua.script_sysex_network)", device)
    end
    return answer(device, cable, command, St.disabled)
  end
  if command == Reboot and n == 6 and data[5] == 0xF7 then
    log("reboot (SysEx)")
    card.reboot()
    return
  end
  if data[n - 1] ~= 0xF7 then
    return answer(device, cable, command, St.bad_message)
  end
  if not M.sysex_enabled then
    return answer(device, cable, command, St.disabled)
  end
  local link, status, seq = link_of(device, cable), nil, nil
  if command == Begin or command == Perf then
    status = begin(link, data, n, command == Perf)
  elseif command == Data then
    status, seq = data_message(link, data, n)
  elseif command == End then
    status = finish(link, data, n, device, cable)
    if not status then return nil end           -- (answered later)
  elseif command == Unload then
    status = unload(data, n)
  elseif command == Get or command == Read or command == Ask then
    status, seq = (command == Get and get or command == Read and read or ask)(link, device, cable, data, n)
    if status == St.ok then return status end   -- (answered with the data)
  else
    status = St.bad_message
  end
  return answer(device, cable, command, status, seq)
end

---------------------------------------------------------------------------
-- The settings, live
function M.configure(cfg)
  M.sysex_enabled, M.sysex_network = cfg.lua.script_sysex, cfg.lua.script_sysex_network
  native.md_midi_network_reset(M.sysex_network and 1 or 0)    -- (RESET: C++ takes it)
end
config.on_change({ "lua.script_sysex", "lua.script_sysex_network" }, M.configure)

function M.reset()
  for _, link in pairs(links) do if link.making then link.making:cancel() end end
  links = {}
end

return M
