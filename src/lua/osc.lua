-- osc.lua: Open Sound Control over UDP (network.osc, port network.osc_port,
-- 8000 by default), for control surfaces (TouchOSC, Open Stage Control),
-- live-coding systems and other programs. C++ only moves the datagrams
-- (md_udp_*); the parsing and what each address does are here.
--
-- What an address does, in order:
--   1. the hook point osc.message (address, args, msg): true, used up
--   2. osc.map[address]: a control of the user's (below)
--   3. the built-in address space (below)
-- An address that none of these takes is logged, once. What a sender can
-- make it log (bad packets, values, actions) is at most M.LogRate lines a
-- second; the rest are counted, and the count logged.
--
-- The built-in addresses. Channels are 1-16, as everywhere in Lua. For
-- MIDI values a float is 0-1 (a fader's) and an int is MIDI's own 0-127,
-- so both kinds of controller work. A setting takes its own units (as a
-- performance file has them); with /norm at the end, 0-1 over its range.
-- A switch (mono) is on for a number not 0 (a float: from 0.5), or true;
-- a choice takes its name, a float 0-1 over the choices or an int, its
-- place from 0 (a voice's and an effect's a float above 1 as its place too).
--
--   /midi/note ch note [vel]      note on (vel: default 100; 0: off)
--   /midi/note_off ch note
--   /midi/cc ch cc value
--   /midi/program ch program      0-127, as MIDI sends it
--   /midi/bend ch value           a float -1 to 1, an int -8192 to 8191
--   /midi/aftertouch ch value
--   /midi/poly_aftertouch ch note value
--   /midi/raw bytes...            a MIDI message: ints, or an OSC MIDI (m)
--       Each plays as MIDI from the device "osc": the hooks, the CC map,
--       MIDI learn and the modulation matrix see it as any other. (No MIDI
--       clock: Start, Stop and Clock bytes here do not move the beat.) The
--       notes and pedals it holds are let go when the network goes down,
--       and when OSC is turned off or moved (their ends would not come).
--       A sender that vanishes while the network stays up is not noticed:
--   /midi/release [press]         lets go what OSC holds (all its senders'),
--                                 and nothing that came another way
--   /tg/N/PATH value              a TG's setting, voice parameter or
--                                 control, as targets.lua names them
--                                 ("/tg/1/cutoff 70", "/tg/2/op3/level",
--                                 "/tg/1/op3.level"); N: 1-, all or *
--                                 ("/tg1/cutoff" is "/tg/1/cutoff")
--   /param/PATH value             any target ("/param/reverb/size",
--                                 "/param/master_volume"; "/param/cutoff":
--                                 every TG)
--   .../norm value                either, 0-1 over the range
--   /action/NAME [press]          an action (actions.lua): "/action/panic",
--   /action/NAME/ARG [press]      "/action/perf/3" (perf:3), "/action/mute";
--   /action "name:arg"            a press of 0 or false does nothing (a
--                                 button let go)
--   /tempo/bpm value, /tempo/start, /tempo/stop, /tempo/continue
--   /get/tg/N/PATH, /get/param/PATH (and .../norm)
--                                 answered with the address without /get
--                                 and the value now
--   /ping                         answered with /pong
--
-- Answers go to the sender's address, to its port, or to
-- network.osc_reply_port if set (TouchOSC listens on 9000).
--
-- A control of your own: osc.map[address] = one of
--   { target = "tg1.cutoff" [, norm = true] }   a setting (as /param)
--   { cc = 74 [, channel = 1] }                 a CC (float 0-1, int 0-127)
--   { note = 60 [, channel = 1, velocity = 100] }  a button: on while held
--                                 (a value above 0), off when let go (0);
--                                 no value: on, then off after osc.NoteMs
--   { action = "perf:3" }                       an action, on a press
--   function(args, msg)                         anything
-- What a script puts there is its own: when it is unloaded, its addresses go, and
-- those it replaced or took away are back; its functions run as its own code (what they start
-- goes with it). What the console or startup.lua puts there stays. Write
-- osc.map[address] in full each time: whose an entry is, is seen by who asked for
-- osc.map last. msg is { address, args, types, ip, port }, the last two its sender's.
-- For example, a TouchOSC page in SD:/lua/scripts/touchosc.lua:
--   local osc = require "osc"
--   osc.map["/1/fader1"] = { target = "tg1.cutoff", norm = true }
--   osc.map["/1/push1"] = { action = "panic" }
--   osc.map["/1/toggle1"] = { note = 48, channel = 1 }
--
-- Timing: each message is acted on as it is read (the main loop, every
-- pass); a bundle's time tag is not waited for.
--
--   osc.parse(packet)             the messages in a packet (a bundle's,
--                                 in order): { { address, args (args.n),
--                                 types }, ... }, or nil and why
--   osc.message(address, ...)     a message's bytes: a number is an int if
--                                 whole (else a float), osc.float(v) a
--                                 float always, a string a string, a
--                                 boolean T or F
--   osc.send(ip, port, address, ...)   sends one from network.osc_port (network.osc must be on);
--                                 ip: "192.0.2.5", or a number as msg.ip: true, or nil and why.
--                                 (True: sent. UDP does not say whether it arrived)
--   osc.reply(msg, address, ...)  the same to who sent msg: its address, and its port or
--                                 network.osc_reply_port. A script may keep msg, to tell
--                                 that tablet later what happened
--   osc.release()                 lets go the notes and pedals that came by OSC and are held (/midi/release)
--   osc.addresses()               those there are (for Tab: complete.lua), but the
--                                 settings' and the actions'
--   osc.run(address, ...)         what a message from outside with these
--                                 arguments (as osc.message's) would do,
--                                 done now: true, or nil and why (send.lua's
--                                 send.osc)
--   osc.handle(packet, ip, port)  what poll does with a datagram
--   osc.poll()                    the main loop

local ffi = require "ffi"
local native = require "native"
local hooks = require "hooks"
local util = require "util"
local actions = require "actions"
local fault = require "fault"
local kinds = require "kinds"
local net = require "net"
local sched = require("sched").own
local targets = require "targets"
local tempo = require "tempo"
local config = require "config"
local midi = require "midi"

local M = {}

M.enabled = false
-- (mirrors of network.osc_port and network.osc_reply_port: M.configure;
-- reply_port 0: the sender's port)
M.port = config.default("network.osc_port")
M.reply_port = config.default("network.osc_reply_port")
M.MaxPackets = 32               -- a main-loop pass reads at most these
M.MaxUnknown = 64               -- the unknown addresses logged (each once)
M.LogRate = 5                   -- lines a second, at most, of the sender's errors
M.MaxDepth = 8                  -- bundles in bundles
M.NoteMs = 200                  -- a note button without a value
M.handle_ = nil                 -- the socket (md_udp_open), once open
M.counts = { packets = 0, messages = 0, errors = 0, unknown = 0 }

local log = util.logger("osc")
local MaxSize = 2048            -- the longest datagram read or sent (the buffers')
local floor, byte, char, sub = math.floor, string.byte, string.char, string.sub

-- The sender's errors: at most M.LogRate lines a second (a flood of bad
-- packets must not flood the log), bytes that are not text shown as "?"
-- While osc.run runs one, its complaint is kept for it instead (asked)
local second, in_second, dropped = -1, 0, 0
local asked, refused = false, nil
local function complain(fmt, ...)
  if asked then refused = refused or fmt:format(...) return end
  local now = floor(sched.now() / 1e6)
  if now ~= second then
    if dropped > 0 then log("(%d more not shown)", dropped) end
    second, in_second, dropped = now, 0, 0
  end
  if in_second >= M.LogRate then dropped = dropped + 1; return end
  in_second = in_second + 1
  log("%s", (fmt:format(...):gsub("[%z\1-\31\127-\255]", "?")))
end


---------------------------------------------------------------------------
-- Parsing

local f32 = ffi.new("union { uint32_t u; float f; }")
local f64 = ffi.new("union { uint64_t u; double d; }")
-- (a NaN from outside, with a payload, is not read through f or d: LuaJIT does not make it its own NaN
-- (lj_cconv.c: "Numbers are NOT canonicalized"), and with GC64 the bits were taken for a pointer:
-- tonumber or print of it crashed the kernel. The fuzz's OSC packets found it. Lua's own NaN instead)
local NaN = 0 / 0

local function pad4(n) return n + (4 - n % 4) % 4 end

local function u32(s, i)
  local a, b, c, d = byte(s, i, i + 3)
  if not d then return nil end
  return ((a * 256 + b) * 256 + c) * 256 + d
end

local function i32(s, i)
  local v = u32(s, i)
  if v and v >= 0x80000000 then v = v - 0x100000000 end
  return v
end

-- A string from i, padded to 4: it, and where the next thing starts
local function str(s, i, last)
  local z = s:find("\0", i, true)
  if not z or z > last then return nil end
  return sub(s, i, z - 1), i + pad4(z - i + 1)
end

-- The argument readers: (s, i) -> value, next i; nil if s is too short
local Read = {
  i = function(s, i)
    local v = i32(s, i)
    if v == nil then return nil end
    return v, i + 4
  end,
  f = function(s, i)
    local v = u32(s, i)
    if not v then return nil end
    if v % 0x80000000 >= 0x7F800001 then return NaN, i + 4 end     -- (exponent all ones, a mantissa)
    f32.u = v
    return tonumber(f32.f), i + 4
  end,
  h = function(s, i)
    local hi, lo = i32(s, i), u32(s, i + 4)
    if not lo then return nil end
    return hi * 4294967296 + lo, i + 8
  end,
  d = function(s, i)
    local hi, lo = u32(s, i), u32(s, i + 4)
    if not lo then return nil end
    local high = hi % 0x80000000                -- (as for f)
    if high > 0x7FF00000 or high == 0x7FF00000 and lo ~= 0 then return NaN, i + 8 end
    f64.u = ffi.new("uint64_t", hi) * 4294967296ULL + lo
    return tonumber(f64.d), i + 8
  end,
  t = function(s, i)            -- a time tag: seconds since 1900
    local hi, lo = u32(s, i), u32(s, i + 4)
    if not lo then return nil end
    return hi + lo / 4294967296, i + 8
  end,
  c = function(s, i)
    local v = u32(s, i)
    if not v then return nil end
    return char(v % 256), i + 4
  end,
  r = function(s, i)
    local v = u32(s, i)
    if v == nil then return nil end
    return v, i + 4
  end,
  m = function(s, i)            -- port id, status, data 1, data 2
    local a, b, c, d = byte(s, i, i + 3)
    if not d then return nil end
    return { a, b, c, d }, i + 4
  end,
  b = function(s, i)
    local n = i32(s, i)
    if not n or n < 0 or i + 4 + n - 1 > #s then return nil end
    return sub(s, i + 4, i + 3 + n), i + 4 + pad4(n)
  end,
}
Read.s = function(s, i) return str(s, i, #s) end
Read.S = Read.s
local Fixed = { T = true, F = false, I = true }         -- no data; N: nil

local function parse_message(s, first, last, out)
  local address, i = str(s, first, last)
  if not address or sub(address, 1, 1) ~= "/" then return nil, "not an OSC address" end
  local types = ""
  if i <= last and sub(s, i, i) == "," then
    types, i = str(s, i, last)
    if not types then return nil, address .. ": bad type tags" end
    types = sub(types, 2)
  end
  local args = { n = 0 }
  local sub_s = last < #s and sub(s, 1, last) or s
  for k = 1, #types do
    local t = sub(types, k, k)
    local v
    if Read[t] then
      v, i = Read[t](sub_s, i)
      if i == nil then return nil, ("%s: argument %d (%s) cut short"):format(address, k, t) end
    elseif Fixed[t] ~= nil then
      v = Fixed[t]
    elseif t == "N" or t == "[" or t == "]" then
      v = nil
    else
      return nil, ("%s: type %q unknown"):format(address, t)
    end
    if t ~= "[" and t ~= "]" then
      args.n = args.n + 1
      args[args.n] = v
    end
  end
  out[#out + 1] = { address = address, args = args, types = (types:gsub("[%[%]]", "")) }
  return true
end

local function parse(s, first, last, out, depth)
  if sub(s, first, first + 7) == "#bundle\0" then
    if depth >= M.MaxDepth then return nil, "bundles nested too deep" end
    local i = first + 16                -- (the time tag: not waited for)
    while i <= last do
      local n = i32(s, i)
      if not n or n < 0 or i + 3 + n > last then return nil, "a bundle element cut short" end
      local ok, why = parse(s, i + 4, i + 3 + n, out, depth + 1)
      if not ok then return nil, why end
      i = i + 4 + n
    end
    return true
  end
  return parse_message(s, first, last, out)
end

function M.parse(packet)
  if #packet % 4 ~= 0 then return nil, "not a multiple of 4 bytes" end
  local out = {}
  local ok, why = parse(packet, 1, #packet, out, 0)
  if not ok then return nil, why end
  return out
end

---------------------------------------------------------------------------
-- Making messages

local function be32(v)
  v = v % 4294967296
  return char(floor(v / 16777216) % 256, floor(v / 65536) % 256, floor(v / 256) % 256, v % 256)
end

local function padded(s)
  return s .. ("\0"):rep(pad4(#s + 1) - #s)
end

-- A number osc.message sends as a float even if it is whole (1.0)
local Float = {}
function M.float(v) return setmetatable({ v = v }, Float) end

function M.message(address, ...)
  local types, data = { "," }, {}
  for k = 1, select("#", ...) do
    local v = select(k, ...)
    if getmetatable(v) == Float then
      f32.f = v.v
      types[#types + 1], data[#data + 1] = "f", be32(tonumber(f32.u))
    elseif type(v) == "number" then
      if v == floor(v) and v >= -2147483648 and v <= 2147483647 then
        types[#types + 1], data[#data + 1] = "i", be32(v)
      else
        f32.f = v
        types[#types + 1], data[#data + 1] = "f", be32(tonumber(f32.u))
      end
    elseif type(v) == "string" then
      types[#types + 1], data[#data + 1] = "s", padded(v)
    elseif v == true then
      types[#types + 1] = "T"
    elseif v == false then
      types[#types + 1] = "F"
    else
      types[#types + 1] = "N"
    end
  end
  return padded(address) .. padded(table.concat(types)) .. table.concat(data)
end

local send_buf = ffi.new("uint8_t[?]", MaxSize)

function M.send(ip, port, address, ...)
  local to, why = ip, nil
  if type(ip) == "string" then
    to, why = net.parse_ip(ip)
    if not to then return nil, "osc.send: " .. why end
  end
  -- (a wrong kind would be an error of the FFI's)
  if type(to) ~= "number" or not (to > 0 and to < 2^32) or to % 1 ~= 0 then
    return nil, ("osc.send: %s: not an address"):format(tostring(ip))
  end
  local to_port = tonumber(port)
  if not to_port or not (to_port >= 1 and to_port <= 65535) or to_port % 1 ~= 0 then
    return nil, ("osc.send: port %s: not 1-65535"):format(tostring(port))
  end
  if type(address) ~= "string" or sub(address, 1, 1) ~= "/" then
    return nil, ("osc.send: %s: an OSC address begins with /"):format(tostring(address))
  end
  if not M.handle_ then return nil, "osc.send: OSC is not open (network.osc, and a network)" end
  local m = M.message(address, ...)
  if #m > MaxSize then return nil, "osc.send: too long" end
  ffi.copy(send_buf, m, #m)
  if native.md_udp_send(M.handle_, to, to_port, send_buf, #m) < 0 then return nil, "osc.send: not sent" end
  return true
end

-- To the sender of msg
local function reply(msg, address, ...)
  if type(msg) ~= "table" or not msg.ip then
    return nil, "osc.reply: no sender (a message that did not come over the network)"
  end
  local port = M.reply_port ~= 0 and M.reply_port or msg.port
  return M.send(msg.ip, port, address, ...)
end
M.reply = reply

---------------------------------------------------------------------------
-- What the addresses do

local function midi_in(...) return midi.input("osc", ...) end

local down = {}                 -- [address] = status, note: the osc.map note buttons held (status * 128 + note)

-- What the senders hold is let go: the notes off and pedals up to come are lost
local function release()
  for address in pairs(down) do down[address] = nil end
  midi.release("osc")
end
M.release = release
hooks.on("net.down", release, { name = "osc", owner = false })

-- A MIDI value: an int as it is, a float 0-1 (or a boolean) to 0-max
local function mval(msg, k, max)
  local v = msg.args[k]
  if type(v) == "boolean" then return v and max or 0 end
  if type(v) ~= "number" or v ~= v then return nil end
  if sub(msg.types, k, k) == "f" or sub(msg.types, k, k) == "d" then v = v * max end
  v = floor(v + 0.5)
  return v < 0 and 0 or v > max and max or v
end

-- A whole number (nil: not a number, NaN or infinite), and one 0-127
local function int(v)
  if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
  return floor(v + 0.5)
end
local function data(v)
  v = int(v)
  return v and v >= 0 and v <= 127 and v or nil
end

-- A channel 1-16 as MIDI's status nibble
local function chan(v)
  v = int(v)
  return v and v >= 1 and v <= 16 and v - 1 or nil
end

-- A press: no value, or one that is not 0 or false
local function pressed(msg)
  local v = msg.args[1]
  return msg.args.n == 0 or (v ~= 0 and v ~= false)
end

local Midi = {
  release = function(msg) if pressed(msg) then release() end end,
  note = function(msg)
    local c, note = chan(msg.args[1]), data(msg.args[2])
    if not c or not note then return false end
    local vel = msg.args.n >= 3 and mval(msg, 3, 127) or 100
    if vel > 0 then midi_in(0x90 + c, note, vel) else midi_in(0x80 + c, note, 0) end
  end,
  note_off = function(msg)
    local c, note = chan(msg.args[1]), data(msg.args[2])
    if not c or not note then return false end
    midi_in(0x80 + c, note, 0)
  end,
  cc = function(msg)
    local c, n, v = chan(msg.args[1]), data(msg.args[2]), mval(msg, 3, 127)
    if not c or not n or not v then return false end
    midi_in(0xB0 + c, n, v)
  end,
  program = function(msg)
    local c, p = chan(msg.args[1]), data(msg.args[2])
    if not c or not p then return false end
    midi_in(0xC0 + c, p)
  end,
  bend = function(msg)
    local c, v = chan(msg.args[1]), msg.args[2]
    if not c or type(v) ~= "number" or v ~= v then return false end
    local t = sub(msg.types, 2, 2)
    if t == "f" or t == "d" then v = v * 8192 end
    v = floor(v + 8192.5)
    v = v < 0 and 0 or v > 16383 and 16383 or v
    midi_in(0xE0 + c, v % 128, floor(v / 128))
  end,
  aftertouch = function(msg)
    local c, v = chan(msg.args[1]), mval(msg, 2, 127)
    if not c or not v then return false end
    midi_in(0xD0 + c, v)
  end,
  poly_aftertouch = function(msg)
    local c, note, v = chan(msg.args[1]), data(msg.args[2]), mval(msg, 3, 127)
    if not c or not note or not v then return false end
    midi_in(0xA0 + c, note, v)
  end,
  raw = function(msg)
    local bytes = {}
    for k = 1, msg.args.n do
      local v = msg.args[k]
      if type(v) == "table" then                -- m: port, status, data 1, data 2
        for j = 2, 4 do bytes[#bytes + 1] = v[j] end
      elseif int(v) then
        bytes[#bytes + 1] = int(v) % 256
      end
    end
    local st = bytes[1]
    if not st or st < 0x80 then return false end
    -- a channel message's length (an m argument has 3 bytes always)
    local n = st >= 0xF0 and #bytes or midi.length(st)
    if #bytes < n then return false end
    midi_in(char(unpack(bytes, 1, n)))
  end,
}

-- A setting's path from the address's segments: "tg1.op3.level"; norm:
-- whether it ended in /norm
local function path_of(prefix, segs, from)
  local last = #segs
  local norm = segs[last] == "norm" and last > from
  if norm then last = last - 1 end
  if last < from then return nil end
  return prefix .. table.concat(segs, ".", from, last), norm
end

local function target_path(segs)
  if segs[1] == "tg" then
    local n = segs[2]
    local prefix = (n == "all" or n == "*") and "all." or tonumber(n) and ("tg" .. n .. ".")
    if not prefix then return nil end
    return path_of(prefix, segs, 3)
  end
  return path_of("", segs, 2)           -- /param/...
end

-- A number that came for target t, as t.set takes it: over its range (0-1), if that is asked for (norm) or
-- it came as a float (a fader's) for a switch or a choice
local function given(t, v, norm, float)
  if type(v) ~= "number" or v ~= v then return v end    -- (NaN: refused by the setting)
  if norm or float and t.choice and (v <= 1 or not t.numbers) then
    local x = targets.from_unit(t, v < 0 and 0 or v > 1 and 1 or v)
    if x ~= nil then return x end               -- (it has a range)
  end
  if t.choice and not t.numbers then return kinds.from_number(t.row, v) end
  return t.whole and int(v) or v                -- (a fader's 33.3)
end

-- Sets path to the message's first argument (ty: its type tag)
local function set(path, norm, v, ty)
  if v == nil then return false end
  local t, why = targets.find(path)
  if t and norm and t.variants and type(t.tg) ~= "number" then
    -- (every TG's, and they play several synths: each over its own range)
    for tg = 1, native.md_tg_count() do
      if targets.at(t, tg) then set(("tg%d.%s"):format(tg, t.name), norm, v, ty) end
    end
    return true
  end
  if t then
    v = given(t, v, norm, ty == "f" or ty == "d")
  end
  local ok
  if t then ok, why = actions.set(path, v) end
  if not ok then complain("%s: %s", path, tostring(why)) end
  return true
end

local function get(msg, segs, address)
  local path, norm = target_path(segs)
  local t = path and targets.find(path)
  if not t or not t.get then return false end
  local tg = type(t.tg) == "number" and t.tg or t.per_tg and 1 or nil
  t = targets.at(t, tg) or t            -- (of "all": as on TG 1, which may play another synth)
  local v = t.get(tg)
  if norm then v = targets.to_unit(t, v) or v end
  reply(msg, address, v)
end

-- /tg/... and /param/...: a setting
local function setting(msg, segs)
  local path, norm = target_path(segs)
  if not path then return false end
  return set(path, norm, msg.args[1], sub(msg.types, 1, 1))
end

local Tempo = {
  bpm = function(msg)
    local bpm = msg.args[1]
    if type(bpm) ~= "number" or bpm ~= bpm then return false end
    tempo.set_bpm(bpm)
  end,
}
for _, what in ipairs { "start", "stop", "continue" } do
  Tempo[what] = function(msg) if pressed(msg) then tempo[what]() end end
end

-- /midi/NAME, /tempo/NAME: one of a table
local function one_of(list)
  return function(msg, segs)
    local fn = list[segs[2] or ""]
    if not fn or segs[3] then return false end
    return fn(msg)
  end
end

local function run_action(spec)
  local ok, why = actions.run(spec)
  if ok == nil then complain("%s", why) end      -- (false: nothing to do)
end

local Spaces = {
  midi = one_of(Midi),
  tg = setting,
  param = setting,
  action = function(msg, segs)
    local spec
    if #segs == 1 then
      spec = msg.args[1]
      if type(spec) ~= "string" then return false end
    else
      if not pressed(msg) then return end
      spec = segs[2] .. (segs[3] and (":" .. table.concat(segs, "/", 3)) or "")
    end
    run_action(spec)
  end,
  tempo = one_of(Tempo),
  get = function(msg, segs)
    local rest = {}
    for k = 2, #segs do rest[k - 1] = segs[k] end
    if rest[1] ~= "tg" and rest[1] ~= "param" then return false end
    return get(msg, rest, "/" .. table.concat(rest, "/"))
  end,
  ping = function(msg)
    reply(msg, "/pong")
  end,
}

---------------------------------------------------------------------------
-- osc.map: a plain table, that anybody writes in, and that remembers whose each entry is. A write
-- in it is not seen, but asking for it is (M's __index, below): what changed since then is by who
-- asked. That is settled when another asks, and before the map is used.

local map = {}
local entries = {}              -- [address] = { spec (nil: taken away), owner, replaced } as last settled
local asker, unsettled = nil, false             -- who asked for the map last, and that it may have changed since

-- A note button that is down is let go, as its map entry goes: its end would do nothing
local function let_go(address)
  local held = down[address]
  if not held then return end
  down[address] = nil
  hooks.as(false, midi_in, floor(held / 128) - 0x10, held % 128, 0)
end

local function put(address, top)
  while top and top.spec == nil and not top.replaced do top = nil end     -- (nothing taken away from nobody)
  entries[address] = top
end

local function changed(address, top, spec)
  -- (unsettled: asker's. Else by a script that kept the table: most likely the one whose it was)
  local owner
  if unsettled then owner = asker else owner = top and top.owner end
  let_go(address)
  if owner then
    put(address, { spec = spec, owner = owner, replaced = util.unstack(top, owner) })
  else
    put(address, { spec = spec })               -- (the console's, say: it is as they say, whoever goes)
  end
end

local function settle()
  for address, spec in pairs(map) do
    local top = entries[address]
    if not top or top.spec ~= spec then changed(address, top, spec) end
  end
  for address, top in pairs(entries) do
    if top.spec ~= nil and map[address] == nil then changed(address, top, nil) end
  end
  unsettled = false
end

setmetatable(M, {
  __index = function(_, name)
    if name ~= "map" then return nil end
    local owner = hooks.owner_now()
    if not unsettled or owner ~= asker then settle() end        -- (what a script that kept the table wrote, too)
    asker, unsettled = owner, true
    return map
  end,
  __newindex = function(_, name, value)
    if name ~= "map" then rawset(M, name, value) return end
    assert(type(value) == "table", "osc.map: not a table")
    settle()
    map, asker, unsettled = value, hooks.owner_now(), true
  end,
})

-- A script that goes: its entries, and what they replaced back
hooks.on_release("osc.map", function(owner)
  settle()
  for address, top in pairs(entries) do
    local rest = util.unstack(top, owner)
    if rest ~= top then
      let_go(address)
      map[address] = rest and rest.spec
    end
    put(address, rest)
  end
end)

-- The addresses there are, but for the settings' (/tg/N/..., /param/...) and the actions'
function M.addresses()
  local out = { "/ping" }
  for name in pairs(Midi) do out[#out + 1] = "/midi/" .. name end
  for name in pairs(Tempo) do out[#out + 1] = "/tempo/" .. name end
  for address in pairs(map) do out[#out + 1] = address end
  table.sort(out)
  return out
end

local function results(ok, ...)
  if not ok then error((...), 0) end    -- (reported by who called: M.handle, M.run)
  return ...
end

-- A control of osc.map; owner: the script whose it is
local function control(spec, msg, owner)
  if type(spec) == "function" then
    if owner then return results(hooks.as(owner, spec, msg.args, msg)) end
    return spec(msg.args, msg)
  end
  if spec.target then
    return set(spec.target, spec.norm, msg.args[1], sub(msg.types, 1, 1))
  end
  local c = chan(spec.channel or 1)
  if not c or (spec.cc and not data(spec.cc)) or (spec.note and not data(spec.note)) then
    log.warn("osc.map[%q]: a control's channel is 1-16, its cc and note 0-127", msg.address)
    return
  end
  if spec.cc then
    local v = 127
    if msg.args.n > 0 then
      v = mval(msg, 1, 127)
      if not v then return end  -- (NaN, a string: not a value)
    end
    midi_in(0xB0 + c, spec.cc, v)
  elseif spec.note then
    if msg.args.n == 0 then
      midi_in(0x90 + c, spec.note, spec.velocity or 100)
      sched.after(M.NoteMs, function() midi_in(0x80 + c, spec.note, 0) end)
    elseif pressed(msg) then
      -- the velocity: a float's (0-1), an int's above 1 (an int 1
      -- or true: a button's press, the spec's velocity)
      local t, v = sub(msg.types, 1, 1), msg.args[1]
      local vel = spec.velocity or 100
      if t == "f" or t == "d" or (t == "i" and v > 1) then vel = mval(msg, 1, 127) end
      if not vel then return end        -- (NaN: not a velocity)
      if vel < 1 then vel = 1 end
      midi_in(0x90 + c, spec.note, vel)
      if not hooks.current then down[msg.address] = (0x90 + c) * 128 + spec.note end
    else
      down[msg.address] = nil
      midi_in(0x80 + c, spec.note, 0)
    end
  elseif spec.action then
    if pressed(msg) then run_action(spec.action) end
  else
    return false
  end
end

local unknown = {}              -- the addresses logged as unknown (M.MaxUnknown)
local unknown_n = 0

function M.dispatch(msg)
  M.counts.messages = M.counts.messages + 1
  local address = msg.address
  if hooks.lists["osc.message"] and hooks.run("osc.message", address, msg.args, msg) then return true end
  if unsettled then settle() end
  local spec = map[address]
  if spec ~= nil then
    local entry = entries[address]
    if control(spec, msg, entry and entry.owner) ~= false then return true end
  else
    local segs = {}
    -- ("/tg1/cutoff" as "/tg/1/cutoff")
    local path = address:gsub("^/tg(%d+)/", "/tg/%1/"):gsub("^/get/tg(%d+)/", "/get/tg/%1/")
    for seg in path:gmatch("[^/]+") do segs[#segs + 1] = seg end
    local space = Spaces[segs[1] or ""]
    if space and space(msg, segs, address) ~= false then return true end
  end
  M.counts.unknown = M.counts.unknown + 1
  if asked or not unknown[address] and unknown_n < M.MaxUnknown then
    if not asked then unknown[address], unknown_n = true, unknown_n + 1 end
    complain("%s (%s): no such address, or not those arguments", address, msg.types)
  end
  return false
end

function M.run(address, ...)
  if type(address) ~= "string" or address:sub(1, 1) ~= "/" then
    return nil, ("osc: %s: an address begins with /"):format(tostring(address))
  end
  local msgs, why = M.parse(M.message(address, ...))
  if not msgs then return nil, "osc: " .. why end
  local before = asked                  -- (a handler of osc.map may run another)
  asked, refused = true, nil
  local ok, err = pcall(M.dispatch, msgs[1])
  asked, why = before, refused
  refused = nil
  if not ok then return nil, tostring(err) end
  if why then return nil, "osc: " .. why end
  return true
end

function M.handle(packet, ip, port)
  M.counts.packets = M.counts.packets + 1
  local msgs, why = M.parse(packet)
  if not msgs then
    M.counts.errors = M.counts.errors + 1
    complain("a packet from %s: %s", ip and net.format_ip(ip) or "?", why)
    return
  end
  for _, msg in ipairs(msgs) do
    msg.ip, msg.port = ip, port
    if not fault.call("osc " .. msg.address, M.dispatch, msg) then
      M.counts.errors = M.counts.errors + 1
    end
  end
end

---------------------------------------------------------------------------
-- The socket

local buf = ffi.new("uint8_t[?]", MaxSize)
local from_ip = ffi.new("uint32_t[1]")
local from_port = ffi.new("uint16_t[1]")
local next_try = 0

local function open()
  local now = sched.now()
  if now < next_try then return end
  next_try = now + 1e6                  -- (once a second until it opens)
  if native.md_net_running() == 0 then return end
  local who = net.port_user("udp", M.port, "OSC")
  if who then
    log("UDP port %d is %s's: OSC not opened (network.osc_port)", M.port, who)
    next_try = now + 60e6
    return
  end
  local h = native.md_udp_open(M.port)
  if h < 0 then
    log("UDP port %d cannot be opened", M.port)
    next_try = now + 10e6
    return
  end
  M.handle_ = h
  log("listening on UDP port %d", M.port)
end

function M.poll()
  if not M.enabled then return end
  if not M.handle_ then
    open()
    if not M.handle_ then return end
  end
  for _ = 1, M.MaxPackets do
    local n = native.md_udp_recv(M.handle_, buf, MaxSize, from_ip, from_port)
    if n <= 0 then break end
    M.handle(ffi.string(buf, n), from_ip[0], from_port[0])
  end
end

-- Off, or on another port: the socket is closed (so that what comes while
-- it is off is not played when it is on again)
function M.configure(cfg)
  local n = cfg.network
  local enabled, port = n.osc == true, n.osc_port
  if M.handle_ and (not enabled or port ~= M.port) then
    native.md_udp_close(M.handle_)
    M.handle_ = nil
    release()
  end
  M.enabled, M.port, M.reply_port = enabled, port, n.osc_reply_port
  next_try = 0
end
config.on_change({ "network.osc", "network.osc_port", "network.osc_reply_port" },
          M.configure)

return M
