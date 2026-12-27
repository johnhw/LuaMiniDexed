-- tests/host/mdns.lua (mdns.sh runs it): lua/mdns.lua with the natives stubbed.
local Repo, Fuzz = arg[1], arg[2]
package.path = Repo .. "/src/lua/?.lua"

local bit, ffi = require "bit", require "ffi"
local band, rshift, char = bit.band, bit.rshift, string.char

local Own, Other = 192 + 168 * 0x100 + 1 * 0x10000 + 233 * 0x1000000, 192 + 168 * 0x100 + 1 * 0x10000 + 117 * 0x1000000
local OwnBytes, OtherBytes = "\192\168\1\233", "\192\168\1\117"

-- The natives, the clock, and the timer mdns.lua starts
local sent, waiting, now, poll, udp, running = {}, {}, 0, nil, true, 0
local native = {
  md_net_ip = function() return Own end,
  md_net_running = function() return running end,
  md_udp_open = function() return udp and 0 or -1 end,
  md_udp_join = function() return 1 end,
  md_udp_send = function(_, _, _, msg, n) sent[#sent + 1] = msg:sub(1, n) return n end,
  md_udp_recv = function(_, buf, size, ip, port)
    local m = table.remove(waiting, 1)
    if not m then return 0 end
    ffi.copy(buf, m[1], math.min(#m[1], size))
    ip[0], port[0] = m[2], 5353
    return math.min(#m[1], size)
  end,
}
local owner = nil
package.preload.native = function() return native end
package.preload.sched = function()
  return { own = { now = function() return now end, every = function(_, fn) poll = fn return {} end } }
end
package.preload.fault = function() return { call = function(_, fn, ...) return true, fn(...) end } end
package.preload.trace = function() return { write = function() end } end
local released
package.preload.hooks = function()
  return { owner_now = function() return owner end, on_release = function(_, fn) released = fn end }
end
package.preload.util = function()
  local log = setmetatable({ warn = function() end }, { __call = function() end })
  return { logger = function() return log end }
end
local mdns = require "mdns"

local failed, count = 0, 0
local function check(what, got, want)
  count = count + 1
  if got ~= want then
    failed = failed + 1
    print(("FAILED %s: got %s, expected %s"):format(what, tostring(got), tostring(want)))
  end
end
local function hex(s) return (s:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end
local function unhex(s) return (s:gsub("%x%x", function(h) return char(tonumber(h, 16)) end)) end

---------------------------------------------------------------------------
-- The messages, as C++ sent them
local want = {}
for line in io.lines(Repo .. "/tests/host/mdns-messages.txt") do
  local name, bytes = line:match("^(.-) (%x+)$")
  want[name] = bytes
end
local long = ("x"):rep(70)
local Services = {
  ftp = { name = "MiniDexed-Llama", type = "_ftp._tcp", port = 21, text = "app=MiniDexed" },
  rtp = { name = "MiniDexed-Llama", type = "_apple-midi._udp", port = 5004 },
  texts = { name = "My.Dotted.Name", type = "_osc._udp", port = 65535, text = "a=1\nbb=22\nccc=333" },
  long = { name = long, type = "_telnet._tcp", port = 23, text = "app=MiniDexed" },
}
for name, s in pairs(Services) do
  check(name .. " on", hex(mdns.announcement(s, "MiniDexed-Llama", Own)), want[name .. " on"])
  check(name .. " off", hex(mdns.announcement(s, "MiniDexed-Llama", Own, true)), want[name .. " off"])
end
check("address", hex(mdns.address("MiniDexed-Llama", Own)), want.address)
check("probe", hex(mdns.query("MiniDexed")), want.probe)
check("probelong", hex(mdns.query(long)), want.probelong)

---------------------------------------------------------------------------
-- What a message says
local function u16(n) return char(band(rshift(n, 8), 255), band(n, 255)) end
local function name(s) return (s:gsub("([^.]+)%.?", function(l) return char(#l) .. l end)) .. "\0" end
local function header(flags, q, an, ns, ar)
  return u16(0) .. u16(flags) .. u16(q) .. u16(an) .. u16(ns or 0) .. u16(ar or 0)
end
local function a(host, ip, ttl)
  return name(host) .. u16(1) .. u16(0x8001) .. u16(0) .. u16(ttl or 120) .. u16(4) .. ip
end
local function scan(msg, host)
  local asked, other = mdns.scan(msg, mdns.key(host or "MiniDexed"), OwnBytes)
  if asked == nil then return "malformed" end
  return (asked and "asked" or "-") .. " " .. (other and "other" or "-")
end
local q = header(0, 1, 0) .. name("minidexed.LOCAL") .. u16(1) .. u16(1)
check("a query, any case", scan(q), "asked -")
check("a query for another", scan(q, "MiniDexed-Llama"), "- -")
local q2 = header(0, 2, 0) .. name("MiniDexed.local") .. u16(28) .. u16(1) .. name("other.local") .. u16(255) .. u16(1)
check("AAAA: not asked", scan(q2), "- -")
local q3 = header(0, 1, 0) .. name("MiniDexed.local") .. u16(255) .. u16(0x8001)
check("ANY: asked", scan(q3), "asked -")
local r = header(0x8400, 0, 1) .. a("MiniDexed.local", OtherBytes)
check("another address", scan(r), "- other")
check("another's probe, with the address it would like", scan(header(0, 1, 0, 1) .. name("MiniDexed.local")
  .. u16(255) .. u16(1) .. a("MiniDexed.local", OtherBytes)), "asked -")
check("another name's address", scan(r, "MiniDexed-Llama"), "- -")
local ours = header(0x8400, 0, 1) .. a("MiniDexed.local", OwnBytes)
check("our address", scan(ours), "- -")
local bye = header(0x8400, 0, 1) .. a("MiniDexed.local", OtherBytes, 0)
check("a goodbye", scan(bye), "- -")
local p = header(0x8400, 0, 1, 0, 1) .. name("MiniDexed.local") .. u16(12) .. u16(1) .. u16(0) .. u16(120) .. u16(2)
  .. u16(0xC00C) .. u16(0xC00C) .. u16(1) .. u16(0x8001) .. u16(0) .. u16(120) .. u16(4) .. OtherBytes
check("a name by a pointer", scan(p), "- other")
check("cut short", scan(r:sub(1, -3)), "malformed")
check("a pointer loop", scan(header(0, 1, 0) .. u16(0xC00C)), "malformed")
check("a reserved label", scan(header(0, 1, 0) .. "\64\0"), "malformed")
check("a count past the message", scan(header(0x8400, 0, 300)), "malformed")
check("nothing", scan("\0\0\0\0\0"), "malformed")
check("a long name", scan(header(0, 1, 0) .. ("\63" .. ("x"):rep(63)):rep(5) .. "\0" .. u16(1) .. u16(1)), "malformed")

-- Damaged ones: no error, whatever comes. (Against the C++ scanner's
-- verdicts, if a file of them is given: "HEX ok asked other" lines)
if Fuzz then
  local key, n = mdns.key("MiniDexed"), 0
  for line in io.lines(Fuzz) do
    local bytes, ok, asked, other = line:match("^(%x+) (%d) (%d) (%d)$")
    n = n + 1
    local x, y = mdns.scan(unhex(bytes), key, OwnBytes)
    local got = x == nil and "0 0 0" or ("1 %d %d"):format(x and 1 or 0, y and 1 or 0)
    if got ~= ok .. " " .. asked .. " " .. other then check("damaged " .. bytes, got, ok .. " " .. asked .. " " .. other) end
  end
  print(n .. " compared with C++")
end
math.randomseed(1)
local Seeds, random = { q, q2, q3, r, ours, bye, p }, math.random
local parsed = 0
for i = 1, 60000 do
  local m = Seeds[i % #Seeds + 1]
  for _ = 1, random(4) do
    local at, what = random(#m), random(3)
    if what == 1 then m = m:sub(1, at - 1) .. char(random(0, 255)) .. m:sub(at + 1)
    elseif what == 2 then m = m:sub(1, at)
    else m = m:sub(1, at) .. char(random(0, 255)) .. m:sub(at + 1) end
  end
  if scan(m) ~= "malformed" then parsed = parsed + 1 end
end
check("damaged messages: some parsed, most not", parsed > 1000 and parsed < 30000, true)

---------------------------------------------------------------------------
-- When it does what: its poll run every 50 ms of a clock of our own
local function run(ms)
  for _ = 1, ms / 50 do now = now + 50000 poll() end
end
local function took(n) local s = sent sent = {} return n and #s or s end

check("before the network: waits", mdns.publish("early", "_x._udp", 1), true)
check("... no probe", (mdns.probe("MiniDexed")), nil)
running = 1
mdns.up()
run(50)
check("... announced when it is up", took(true), 1)
-- (no name claimed, no probe: what comes is read all the same, or it stays in memory)
waiting = { { r, Other }, { "junk", Other } }
run(50)
check("read, though no name is claimed", #waiting, 0)
mdns.unpublish("early")
run(6000)
took()
package.loaded.mdns = nil
mdns = require "mdns"

udp = false
check("no socket", (mdns.probe("MiniDexed")), nil)
check("no socket: not published", (mdns.publish("x", "_x._udp", 1)), nil)
udp = true
check("a probe", mdns.probe("MiniDexed"), true)
run(700)
check("three queries", took(true), 3)
check("running", mdns.probe_state(), "running")
run(100)
check("no answer: free", mdns.probe_state(), "free")
mdns.probe("MiniDexed")
run(100)
waiting = { { r, Own }, { "junk", Other } }
run(50)
check("our own is not an answer", mdns.probe_state(), "running")
waiting = { { r, Other } }
run(50)
check("an answer: taken", mdns.probe_state(), "taken")

mdns.claim("MiniDexed")
took()
check("published", mdns.publish("MiniDexed", "_ftp._tcp", 21, "app=MiniDexed"), true)
check("published too", mdns.publish("MiniDexed", "_telnet._tcp", 23), true)
run(2900)
check("announced three times", took(true), 6)
run(5000)
check("then once before the TTL ends", took(true), 2)
waiting = { { q, Other }, { q, Other } }
run(50)
check("a query answered, once a second", hex(table.concat(took())), hex(mdns.address("MiniDexed", Own)))
check("no conflict", mdns.conflict(), false)
waiting = { { r, Other }, { r, Other } }
run(50)
check("a conflict", mdns.conflict(), true)
check("... told once", mdns.conflict(), false)
check("too long is not published", (mdns.publish("x", "_x._udp", 1, (("y"):rep(250) .. "\n"):rep(8))), nil)

owner = "script"
mdns.publish("MiniDexed", "_http._tcp", 80)
owner = nil
took()
mdns.unpublish("MiniDexed")
local gone = took()
check("goodbyes: ours", #gone, 2)
check("a goodbye", hex(gone[2] or ""),
      hex(mdns.announcement({ name = "MiniDexed", type = "_telnet._tcp", port = 23 }, "MiniDexed", Own, true)))
released("script")
check("a script's, unloaded", took(true), 1)
mdns.publish("MiniDexed", "_ftp._tcp", 21)
mdns.goodbye()
check("before a reboot", took(true), 1)
run(6000)
check("nothing after", took(true), 0)

print(failed == 0 and ("mdns: all passed (%d checks)"):format(count) or ("mdns: %d failed"):format(failed))
os.exit(failed == 0 and 0 or 1)
