-- mdns.lua: the unit's name and services on the local network, with no server
-- (multicast DNS, RFC 6762: "MiniDexed.local"; services, RFC 6763).
--
-- Net.lua uses it: which name, which services and when are decided there.
-- A script may publish a service of its own, on any port:
--
--   mdns.publish(name, "_http._tcp", 80, "path=/")   true, or nil and why; the last
--                             argument: its TXT records, a line each (or nil)
--                             (a script's goes when it is unloaded). Before the
--                             network is up, it waits for it
--   mdns.unpublish(name)      the caller's services of that name: a goodbye, so
--                             that they go from the other hosts' lists at once
--   mdns.goodbye()            every service (net.goodbye, before a reboot)
--   mdns.up()                 the network is up (net.lua): what waits is announced
--
-- The host's name (without ".local"):
--
--   mdns.probe(name)          asks whether another host has it: true, or nil and
--                             why (there is no socket)
--   mdns.probe_state()        "running", then "free" (M.Probes queries with no
--                             answer) or "taken"; nil: none was asked
--   mdns.claim(name)          it is ours: queries for it are answered, and another
--                             host's address for it is a conflict
--   mdns.conflict()           true if there was one since the last call
--
-- Each service is announced when it is published, twice more a second apart,
-- then before M.ShortTTL runs out. The socket is opened at the first use, and
-- looked at every M.PollMs. What comes is from anyone on the network:
-- mdns.scan reads it as a string, where nothing can be read past the end.

local bit = require "bit"
local ffi = require "ffi"
local native = require "native"
local fault = require "fault"
local hooks = require "hooks"
local sched = require "sched"
local trace = require "trace"
local log = require("util").logger("mdns")

local M = {}

M.PollMs = 50
M.PerPoll = 64                  -- messages read at a poll, at most
M.Probes, M.ProbeMs = 3, 250
M.Announcements, M.AnnounceMs = 3, 1000
M.AnswerMs = 1000               -- the address given at most this often
M.ShortTTL = 15                 -- s: the name's records (a host that goes is soon forgotten)
M.LongTTL = 4500                -- the services'

local Port, Group = 5353, 224 + 251 * 0x1000000         -- 224.0.0.251, as the natives have it
local A, PTR, TXT, SRV, ANY = 1, 12, 16, 33, 255
local IN, Flush = 1, 0x8000     -- the class; with Flush, ours is the only such record
local Response = 0x8400         -- (and an authority)
local MaxLabel, MaxName, MaxText, MaxTexts = 63, 255, 255, 10
local MaxSend = 1400            -- (a UDP packet in an Ethernet frame)
local MaxReceive = 1600

---------------------------------------------------------------------------
-- Writing messages

local char, byte, rshift, band = string.char, string.byte, bit.rshift, bit.band

local function u16(n) return char(band(rshift(n, 8), 255), band(n, 255)) end
local function u32(n) return u16(math.floor(n / 0x10000)) .. u16(n % 0x10000) end
local function counted(s, max)
  s = s:sub(1, max)
  return char(#s) .. s
end

-- A name with dots, as labels
local function labels(name)
  local out = {}
  for label in name:sub(1, MaxName):gmatch("[^.]+") do out[#out + 1] = counted(label, MaxLabel) end
  return table.concat(out) .. "\0"
end

-- An address as the natives have it (md_net_ip), as four bytes
local function ip_bytes(ip)
  return char(ip % 256, math.floor(ip / 0x100) % 256, math.floor(ip / 0x10000) % 256, math.floor(ip / 0x1000000))
end

local function header(flags, questions, answers)
  return u16(0) .. u16(flags) .. u16(questions) .. u16(answers) .. u16(0) .. u16(0)
end

local function record(name, kind, class, ttl, data)
  return name .. u16(kind) .. u16(class) .. u32(ttl) .. u16(#data) .. data
end

function M.query(host)
  return header(0, 1, 0) .. labels(host .. ".local") .. u16(ANY) .. u16(IN)
end

function M.address(host, ip)
  return header(Response, 0, 1) .. record(labels(host .. ".local"), A, IN + Flush, M.ShortTTL, ip_bytes(ip))
end

-- A service ({ name, type, port, text }) at host and ip, or (gone) its goodbye.
-- A name that came before in the message is written as a pointer to it
function M.announcement(s, host, ip, gone)
  local long, short = gone and 0 or M.LongTTL, gone and 0 or M.ShortTTL
  local msg = header(Response, 0, 5)
  local function add(name, kind, class, ttl, data)      -- returns a pointer to its data, from byte n on
    msg = msg .. record(name, kind, class, ttl, data)
    local at = #msg - #data
    return function(n) return u16(0xC000 + at + n) end
  end
  local kind = s.type .. ".local"
  local type_at = add(labels("_services._dns-sd._udp.local"), PTR, IN, long, labels(kind))
  local name_at = add(type_at(0), PTR, IN, long, labels(s.name .. "." .. kind))
  local srv_at = add(name_at(0), SRV, IN + Flush, short,
                     u16(0) .. u16(0) .. u16(s.port) .. labels(host .. ".local"))       -- (priority, weight)
  add(srv_at(6), A, IN + Flush, M.ShortTTL, ip_bytes(ip))
  local texts = {}
  for line in (s.text or ""):gmatch("[^\n]+") do
    if #texts < MaxTexts then table.insert(texts, 1, counted(line, MaxText)) end
  end
  if #texts == 0 then texts[1] = "\0" end        -- (none: one empty string, RFC 6763 6.1)
  add(name_at(0), TXT, IN + Flush, long, table.concat(texts))
  return msg
end

---------------------------------------------------------------------------
-- Reading them

local MaxPointers = 16          -- (a loop of them ends)
local MaxRecords = 256          -- (a count no message holds)

local function word(msg, i)
  local a, b = byte(msg, i, i + 1)
  return b and a * 256 + b
end

-- The name at byte i of msg: the byte after it, and whether it is name (its
-- labels in lower case); nil if it is malformed. (No string is made of it
-- but where a label is as long as name's: most messages are not for us)
local function read_name(msg, i, name)
  local after, pointers, n, length, same = nil, 0, 0, 0, true
  while true do
    local size = byte(msg, i)
    if not size then return nil end
    if size >= 0xC0 then                        -- the rest is elsewhere
      local low = byte(msg, i + 1)
      pointers = pointers + 1
      if not low or pointers > MaxPointers then return nil end
      after = after or i + 2
      i = (size - 0xC0) * 256 + low + 1
    elseif size >= 0x40 then                    -- (reserved)
      return nil
    elseif size == 0 then
      return after or i + 1, same and n == #name
    else
      length = length + size + (n > 0 and 1 or 0)
      if i + size > #msg or length > MaxName then return nil end
      n = n + 1
      local want = name[n]
      same = same and want ~= nil and #want == size and msg:sub(i + 1, i + size):lower() == want
      i = i + size + 1
    end
  end
end

-- A host's name for M.scan
function M.key(host)
  local out = {}
  for label in (host .. ".local"):lower():gmatch("[^.]+") do out[#out + 1] = label:sub(1, MaxLabel) end
  return out
end

-- What a message says of the host's name key (M.key): asked (a query for its
-- address), other (an address for it that is not own, four bytes, and no
-- goodbye, and no query: a probe of another's carries the one it would like,
-- and is answered: RFC 6762, 8.2). nil: malformed
function M.scan(msg, key, own)
  if #msg < 12 then return nil end
  local query = byte(msg, 3) < 128
  local questions, records = word(msg, 5), word(msg, 7) + word(msg, 9) + word(msg, 11)
  if questions > MaxRecords or records > MaxRecords then return nil end
  local i, same = 13, nil
  local asked, other = false, false
  for _ = 1, questions do
    i, same = read_name(msg, i, key)
    if not i or i + 3 > #msg then return nil end
    local kind = word(msg, i)
    if query and same and (kind == A or kind == ANY) then asked = true end
    i = i + 4                                   -- (type, class)
  end
  for _ = 1, records do
    i, same = read_name(msg, i, key)
    if not i or i + 9 > #msg then return nil end
    local size = word(msg, i + 8)
    if i + 9 + size > #msg then return nil end
    if same and not query and word(msg, i) == A and size == 4 and msg:sub(i + 4, i + 7) ~= "\0\0\0\0"
       and msg:sub(i + 10, i + 13) ~= own then
      other = true
    end
    i = i + 10 + size
  end
  return asked, other
end

---------------------------------------------------------------------------
-- The socket and the clock

local socket = nil              -- md_udp_open's handle
local services = {}             -- the last published first
local host, host_key = nil, nil                 -- claimed
local conflicting = false
local probing = nil             -- { name, key, sent, next (us), state }
local announce_left, announce_at = 0, 0
local answered_at = -math.huge

local buf = ffi.new("uint8_t[?]", MaxReceive)
local from_ip, from_port = ffi.new("uint32_t[1]"), ffi.new("uint16_t[1]")

local function send(msg)
  return socket and #msg < MaxSend and native.md_udp_send(socket, Group, Port, msg, #msg) == #msg
end

local function own_ip() return tonumber(native.md_net_ip()) end

local function announce(s, gone)
  return send(M.announcement(s, host or s.name, own_ip(), gone))
end

-- (always: what is not read stays in the socket's queue)
local function read(now)
  local own = own_ip()
  local own_bytes = ip_bytes(own)
  local asking = host or (probing and probing.state == "running")
  for _ = 1, M.PerPoll do
    local n = native.md_udp_recv(socket, buf, MaxReceive, from_ip, from_port)
    if n <= 0 then return end
    if asking and from_ip[0] ~= own then
      local msg = ffi.string(buf, n)
      if probing and probing.state == "running" and select(2, M.scan(msg, probing.key, own_bytes)) then
        log("%s.local is taken", probing.name)
        probing.state = "taken"
      end
      if host then
        local asked, other = M.scan(msg, host_key, own_bytes)
        if other and not conflicting then
          log.warn("another host claims %s.local", host)
          conflicting = true
        end
        if asked and now - answered_at >= M.AnswerMs * 1000 then
          send(M.address(host, own))
          answered_at = now
        end
      end
    end
  end
end

function M.poll()
  if not socket then return end
  local now = sched.now()
  read(now)
  if probing and probing.state == "running" and now >= probing.next then
    if probing.sent < M.Probes then
      send(M.query(probing.name))
      probing.sent, probing.next = probing.sent + 1, now + M.ProbeMs * 1000
    else
      probing.state = "free"
    end
  end
  if now >= announce_at and services[1] then
    for _, s in ipairs(services) do announce(s) end
    announce_left = math.max(announce_left - 1, 0)
    announce_at = now + (announce_left > 0 and M.AnnounceMs or (M.ShortTTL - 10) * 1000) * 1000
  end
end

local function open()
  if socket then return true end
  if native.md_net_running() == 0 then return nil, "the network is not up" end
  local handle = native.md_udp_open(Port)
  if handle < 0 then return nil, "UDP port " .. Port .. " cannot be opened" end
  socket = handle
  if native.md_udp_join(socket, Group) == 0 then
    log.warn("cannot join the mDNS group: another host with this name is not seen")
  end
  sched.every(M.PollMs, function() fault.call("mdns", M.poll) end).keep = true
  return true
end

local function announce_soon()
  announce_left, announce_at = M.Announcements, 0
end

---------------------------------------------------------------------------

function M.probe(name)
  trace.write("net", "mdns probe %s", name)
  local ok, why = open()
  if not ok then return nil, why end
  probing = { name = name, key = M.key(name), sent = 0, next = 0, state = "running" }
  return true
end

function M.probe_state() return probing and probing.state end

function M.claim(name)
  trace.write("net", "mdns name %s", name)
  host, host_key, conflicting = name, M.key(name), false
  announce_soon()
end

function M.conflict()
  local was = conflicting
  conflicting = false
  return was
end

function M.publish(name, kind, port, text)
  local s = { name = name, type = kind, port = port, text = text, owner = hooks.owner_now() }
  local waits = not socket and native.md_net_running() == 0     -- (M.up)
  local ok, why = true, nil
  if not waits then ok, why = open() end
  if ok and #M.announcement(s, host or name, 0) >= MaxSend then ok, why = nil, "too long" end
  if ok then
    table.insert(services, 1, s)
    announce_soon()
  end
  trace.write("net", "publish %s %s %d %d", name, kind, port, ok and 1 or 0)
  return ok, why
end

local function withdraw(owner, name)
  for i = #services, 1, -1 do
    local s = services[i]
    if s.owner == owner and (name == nil or s.name == name) then
      announce(table.remove(services, i), true)       -- (failing quietly if the network is down)
    end
  end
end

function M.unpublish(name)
  trace.write("net", "unpublish %s", name)
  withdraw(hooks.owner_now(), name)
end

hooks.on_release("mdns", function(owner) withdraw(owner) end)

function M.up()
  if services[1] and open() then announce_soon() end
end

function M.goodbye()
  for _, s in ipairs(services) do announce(s, true) end
  services = {}
end

return M
