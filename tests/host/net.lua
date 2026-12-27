-- tests/host/net.lua (net.sh runs it): lua/net.lua's service list and mDNS
-- name with the natives stubbed: ports, refusals, what is published, and a
-- link that drops while a new name is being chosen.
package.path = arg[1] .. "/src/lua/?.lua"

local settings = { network = { enabled = true, dhcp = true, mdns = true, hostname = "MiniDexed",
  type = "ethernet", rtp_midi = true, ftp = true, telnet = true, udp_midi = false, osc = false,
  syslog = false, telnet_port = 23, udp_midi_port = 1999, osc_port = 8000,
  ftp_user = "a", ftp_password = "b" } }

local did, link, probe, conflict, clock      -- what net.lua did; the stubs' state
local function note(fmt, ...) did[#did + 1] = fmt:format(...) end
local native = setmetatable({
  md_net_state = function() return 0 end,
  md_net_ip = function() return 0 end,
  md_net_running = function() return link and 1 or 0 end,
  md_net_rtpmidi = function(_, port) note("rtp %d", port) return 1 end,
  md_net_ftp = function(_, _, port, first, last) note("ftp %d %d-%d", port, first, last) return 1 end,
  md_net_telnet = function(port) note("telnet %d", port) return port ~= 99 and 1 or 0 end,
}, { __index = function() return function() return 1 end end })

package.preload.native = function() return native end
local later                             -- what sched.after was given last
package.preload.sched = function()
  return { own = { now = function() clock = clock + 1e5 return clock end,
                   after = function(_, fn) later = fn return {} end } }
end
package.preload.mdns = function()
  return {
    probe = function(name) note("probe %s", name) return true end,
    probe_state = function() return probe end,
    claim = function() end,
    conflict = function() local c = conflict conflict = false return c end,
    publish = function(name, kind, port) note("publish %s %s %d", name, kind, port) return true end,
    unpublish = function(name) note("unpublish %s", name) end,
    up = function() end,
  }
end
package.preload.config = function() return { current = settings, default = function() return "" end } end
package.preload.fault = function()
  return { warn = function(_, text) note("warn %s", text) end,
           call = function(where, fn, ...)
             local r = { pcall(fn, ...) }
             if not r[1] then note("fault %s", where) end
             return unpack(r, 1, 4)
           end }
end
package.preload.hooks = function() return { run = function(point, _, name) note("%s %s", point, name) end } end
package.preload.util = function()
  local log = setmetatable({ warn = function() end }, { __call = function() end })
  return { logger = function() return log end }
end
package.preload.hardware = function()
  return { animal = "Llama", serial8 = "a1b2c3d4", clean = function(name) return name end }
end

-- A fresh net.lua, brought up with network settings changed as in change;
-- prepare(net) before it starts
local function up(change, prepare)
  package.loaded.net = nil
  did, link, probe, conflict, clock = {}, true, "free", false, 0
  local was = {}
  for k, v in pairs(change) do was[k], settings.network[k] = settings.network[k], v end
  local net = require "net"
  if prepare then prepare(net) end
  net.start(settings)
  for _ = 1, 3 do net.tick() end
  for k in pairs(change) do settings.network[k] = was[k] end
  return net
end

local failed = 0
local function check(what, want)
  local got = table.concat(did, "\n")
  want = table.concat(want, "\n")
  if got ~= want then
    failed = failed + 1
    print(("FAILED %s:\n%s\n(expected)\n%s"):format(what, got, want))
  end
  did = {}
end
local function service(net, name)
  for _, s in ipairs(net.Services) do if s.name == name then return s end end
end
local Each = " (each service needs its own port)"

up {}
check("as set", { "probe MiniDexed", "rtp 5004", "ftp 21 9000-9015", "telnet 23",
  "publish MiniDexed _apple-midi._udp 5004", "publish MiniDexed _ftp._tcp 21",
  "publish MiniDexed _telnet._tcp 23", "net.up MiniDexed" })

up({ telnet_port = 21, rtp_midi = false }, function(net) service(net, "FTP").port = 2121 end)
check("FTP moved, telnet on 21", { "probe MiniDexed", "ftp 2121 9000-9015", "telnet 21",
  "publish MiniDexed _ftp._tcp 2121", "publish MiniDexed _telnet._tcp 21", "net.up MiniDexed" })

up({ telnet_port = 21, rtp_midi = false })
check("telnet on FTP's port: refused, not published", { "probe MiniDexed", "ftp 21 9000-9015",
  "warn telnet not started: TCP port 21 is FTP's too" .. Each,
  "publish MiniDexed _ftp._tcp 21", "net.up MiniDexed" })

up({ telnet_port = 99, rtp_midi = false, ftp = false })
check("telnet's port not free: not published", { "probe MiniDexed", "telnet 99",
  "warn telnet not started: TCP port 99 not free (network.telnet_port)", "net.up MiniDexed" })

up({ osc = true, osc_port = 8001, ftp = false, telnet = false },
   function(net) service(net, "RTP-MIDI").port = 8000 end)
check("RTP-MIDI moved onto OSC's port", { "probe MiniDexed", "rtp 8000",
  "warn OSC not started: UDP port 8001 is RTP-MIDI's too" .. Each,
  "publish MiniDexed _apple-midi._udp 8000", "net.up MiniDexed" })

up({ rtp_midi = false, ftp = false }, function(net)
  local function start() note("mine") end
  net.Services[#net.Services + 1] = { name = "mine", start = start,
    ports = function() return { "tcp:23" } end }
  net.Services[#net.Services + 1] = { name = "bad", start = start, ports = function() error "x" end }
end)
check("a script's own services", { "probe MiniDexed", "telnet 23",
  "warn mine not started: TCP port 23 is telnet's too" .. Each, "fault net bad", "mine",
  "publish MiniDexed _telnet._tcp 23", "net.up MiniDexed" })

-- Another host claims the name; the link drops and comes back during the
-- probe of the next one, which is then sent again
local net = up {}
did = {}
conflict, probe = true, "running"
net.tick()
check("a conflict", { "unpublish MiniDexed", "probe MiniDexed-Llama" })
link = false
for _ = 1, 50 do net.tick() end
check("the link down", { "unpublish MiniDexed", "net.down nil" })
link = true
net.tick()
net.tick()
check("the link back", { "probe MiniDexed-Llama" })
probe = "free"
net.tick()
net.tick()
check("the name chosen", { "publish MiniDexed-Llama _apple-midi._udp 5004",
  "publish MiniDexed-Llama _ftp._tcp 21", "publish MiniDexed-Llama _telnet._tcp 23", "net.up MiniDexed-Llama" })

-- Lua reset with the network up: all goes as at boot (those that run already
-- say that they listen), so that what was turned on since is started, not only
-- announced, and what is refused is not announced; "net.up" for the new scripts
native.md_net_state = function() return 1 end
up { telnet_port = 99 }
check("after a Lua reset", { "probe MiniDexed", "rtp 5004", "ftp 21 9000-9015", "telnet 99",
  "warn telnet not started: TCP port 99 not free (network.telnet_port)",
  "publish MiniDexed _apple-midi._udp 5004", "publish MiniDexed _ftp._tcp 21", "net.up MiniDexed" })
-- ... and with mDNS off, the link down and back: said all the same
net = up { mdns = false, ftp = false, telnet = false }
check("after a Lua reset, no mDNS", { "rtp 5004", "net.up MiniDexed" })
settings.network.mdns = false
link = false
net.tick()
link = true
net.tick()
check("after a Lua reset, no mDNS: the link back", { "unpublish MiniDexed", "net.down nil", "net.up MiniDexed" })
-- ... and with the link down as Lua starts
link = false
package.loaded.net = nil
net = require "net"
did = {}
net.start(settings)
net.tick()
check("after a Lua reset, the link down", {})
link = true
net.tick()
check("... and up", { "rtp 5004", "ftp 21 9000-9015", "telnet 23", "net.up MiniDexed" })
-- ... another address (a new lease)
native.md_net_ip = function() return 7 end
net.tick()
net.tick()
check("another address", { "net.up MiniDexed" })
native.md_net_ip = function() return 0 end
settings.network.mdns = true
native.md_net_state = function() return 0 end

-- A probe that never ends, or that fails: the services start all the same
net = up({ ftp = false, rtp_midi = false }, function() probe = "running" end)
settings.network.ftp, settings.network.rtp_midi = false, false
for _ = 1, 10 do net.tick() end
check("a probe under way", { "probe MiniDexed" })
for _ = 1, 40 do net.tick() end
check("a probe that never ends", { "telnet 23", "publish MiniDexed _telnet._tcp 23", "net.up MiniDexed" })
local mdns = require "mdns"
local real = mdns.probe
mdns.probe = function() error "x" end
up { ftp = false, rtp_midi = false }
check("a probe that fails", { "fault mdns", "telnet 23", "publish MiniDexed _telnet._tcp 23", "net.up MiniDexed" })
mdns.probe = real
settings.network.ftp, settings.network.rtp_midi = true, true

-- Addresses beyond the network: the log is not sent, MIDI is only received
native.md_net_reachable = function(ip) return ip == 4 * 2^24 + 3 * 2^16 + 2 * 256 + 1 and 0 or 1 end
native.md_net_udpmidi = function(port) note("udp %d", port) return 1 end
native.md_net_syslog = function() note("syslog") end
local Far, Near = { 1, 2, 3, 4 }, { 1, 2, 3, 5 }
up { ftp = false, rtp_midi = false, telnet = false, mdns = false, udp_midi = true, syslog = true,
     udp_midi_address = Far, syslog_server = Far }
local Why = " is not on this network (network.local_only)"
check("addresses beyond the network", {
  "warn UDP MIDI is not sent: network.udp_midi_address" .. Why, "udp 1999",
  "warn syslog not started: network.syslog_server" .. Why, "net.up MiniDexed" })
up { ftp = false, rtp_midi = false, telnet = false, mdns = false, udp_midi = true, syslog = true,
     udp_midi_address = Near, syslog_server = Near }
check("addresses on it", { "udp 1999", "syslog", "net.up MiniDexed" })

-- The name another host's: the animal
net = up({ ftp = false, telnet = false }, function() probe = "taken" end)
net.tick()
net.tick()
check("a name taken, and the next", { "probe MiniDexed", "probe MiniDexed-Llama", "probe MiniDexed-Llama-a1b2c3d4" })
probe = "free"
net.tick()
check("the last one free", { "rtp 5004", "ftp 21 9000-9015", "telnet 23",
  "publish MiniDexed-Llama-a1b2c3d4 _apple-midi._udp 5004", "publish MiniDexed-Llama-a1b2c3d4 _ftp._tcp 21",
  "publish MiniDexed-Llama-a1b2c3d4 _telnet._tcp 23", "net.up MiniDexed-Llama-a1b2c3d4" })

-- A network that does not start, or does not come up, is a problem
native.md_net_start = function() return 0 end
up { type = "wlan" }
check("no Wi-Fi", { "warn Wi-Fi did not start (network.type): is it on this Pi, and its firmware in SD:firmware/?" })
up {}
check("no Ethernet device", { "warn the network did not start (network.type ethernet)" })
native.md_net_start = nil               -- (1 again)
up({}, function() link = false end)
later()
check("not up in time", { "warn no ethernet connection after 30 s: the cable, or no address given (DHCP)" })
up {}
did = {}
later()
check("up in time", {})
settings.network.type = "wlan"
native.md_net_ssid = function() return -1 end
up({}, function() link = false end)
later()
check("no Wi-Fi settings file", { "warn Wi-Fi: no SD:wpa_supplicant.conf" })
settings.network.type = "ethernet"

print(failed == 0 and "net: all passed" or ("net: %d failed"):format(failed))
os.exit(failed == 0 and 0 or 1)
