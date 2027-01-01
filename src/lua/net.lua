-- net.lua: the network bring-up. start() reads the settings and starts
-- the network device, and tick() (every main-loop pass) starts the
-- services once the network is up, and publishes or withdraws them as it
-- goes down and comes back. If Lua does not run, neither does the network.
-- With network.local_only the synth speaks to its own network alone: C++
-- drops what goes to a router or comes through one, whichever service's or
-- script's it is.
-- The protocols (UDP MIDI, RTP-MIDI, web MIDI, FTP, syslog, the telnet console's bytes)
-- stay in C++: each step is a native, traced as "net" by C++ whoever calls
-- it. The names and services others see are mdns.lua's.
--
-- The services (M.Services) are a list: a script may add one, or change
-- one's port, before the network comes up. When the network comes up, and
-- each time it comes back, or has another address, the hook point "net.up"
-- runs (ip, name): the menus show the address (hooks.lua). "net.down" runs
-- when it goes.
--
-- The name (NET-8): with mDNS on, network.hostname is asked for on the
-- network first (three queries, 250 ms apart: RFC 6762's probe). If another
-- host answers for it, the unit takes its animal (hardware.animal:
-- "MiniDexed-Llama"), then that with its serial's last 8 digits
-- ("MiniDexed-Llama-a1b2c3d4"). The services are published under the name
-- chosen, which net.name() gives. If another host claims it later, the next
-- name is chosen the same way, and "net.up" runs again with it. (DHCP
-- keeps network.hostname.)
--   net.names(hostname)   the names tried, in order
--   net.clients(name)     how many are connected to "rtp", "ftp", "telnet" or "web"
--   net.name()            the name chosen (without ".local"); until then,
--                         network.hostname
--   net.wifi_unset        true if Wi-Fi is on but no network was put in
--                         wpa_supplicant.conf yet (it is not started)
--   net.started_at        when the device was started (sched.now), or tried; nil:
--                         not yet
--   net.failed            true if it did not start
--   net.state()           how far it is: { up, address, name, seconds = since it was
--                         started, started = false if it did not; info = the driver's
--                         and DHCP's own { wifi, networks, refused, link, dhcp, asked,
--                         offers, refusals }; heard = the Wi-Fi networks heard, while
--                         it is not up: { ssid, wanted, security, level, freq } }
--   net.goodbye()         before a reboot: the services withdrawn (card.reboot;
--                         and the kernel's main loop, for FTP, SysEx and the button)

local native = require "native"
local ffi = require "ffi"
local config = require "config"
local fault = require "fault"
local hooks = require "hooks"
local log = require("util").logger("net")
local hardware = require "hardware"
local mdns = require "mdns"
local sched = require("sched").own

local M = {}

M.FirmwarePath = "SD:firmware/"         -- WLAN firmware
M.WPAConfig = "SD:wpa_supplicant.conf"  -- WLAN networks
M.UpWait = 30                           -- s: a network not up by then is a problem

-- { a, b, c, d } (config.lua's "ip") as the natives' uint32_t, 0 if absent
local function ip_u32(ip)
  if not ip then return 0 end
  return ip[1] + ip[2] * 0x100 + ip[3] * 0x10000 + ip[4] * 0x1000000
end

-- Why a setting's address cannot be sent to; nil if it can
local function beyond(name, ip)
  if ip ~= 0 and native.md_net_reachable(ip) == 0 then
    return ("network.%s is not on this network (network.local_only)"):format(name)
  end
end

-- The services, started in order once the network is up. Each:
--   name      for the log
--   setting   network.<setting> switches it on (none: always on)
--   port      its port, if it is not a setting
--   ports     fn(network settings, service): the ports it takes, as
--             { "udp:5004", ... }. Circle does not refuse a port already
--             taken: the first one bound would get every packet and the
--             other none (NET-6), so a service whose port one before it has
--             is not started
--   start     fn(network settings, service): starts it; may return nil,
--             why not
--   mdns      { type, port_setting, text }: published while the network
--             is up (network.mdns), under the hostname, at the service's
--             port or the setting's
-- and net.lua sets
--   running   false if it was refused or failed (it is not published then)
M.Services = {
  { name = "RTP-MIDI", setting = "rtp_midi", port = 5004,      -- (and 5005: MIDI)
    ports = function(n, s) return { "udp:" .. s.port, "udp:" .. s.port + 1 } end,
    start = function(n, s)
    if native.md_net_rtpmidi(M.name(), s.port) == 0 then
      return nil, ("UDP ports %d-%d not free"):format(s.port, s.port + 1)
    end
    end,
    mdns = { type = "_apple-midi._udp" } },
  { name = "UDP MIDI", setting = "udp_midi",
    ports = function(n) return { "udp:" .. n.udp_midi_port } end,
    start = function(n)
    -- sent to network.udp_midi_address: none set, broadcast; 0.0.0.0, not sent
    local to = n.udp_midi_address and ip_u32(n.udp_midi_address) or 0xFFFFFFFF
    local why = beyond("udp_midi_address", to)          -- (what comes in still plays)
    if why then fault.warn("net", "UDP MIDI is not sent: " .. why) end
    if native.md_net_udpmidi(n.udp_midi_port, to) == 0 then
      return nil, ("UDP port %d not free (network.udp_midi_port)"):format(n.udp_midi_port)
    end
    end },
  { name = "web MIDI", setting = "web_midi",
    ports = function(n) return { "tcp:" .. n.web_midi_port } end,
    start = function(n)
    if native.md_net_webmidi(n.web_midi_port, n.web_midi_origins) == 0 then
      return nil, ("TCP port %d not free (network.web_midi_port)"):format(n.web_midi_port)
    end
    end },
  { name = "FTP", setting = "ftp", port = 21,
    passive = { 9000, 9015 },           -- the ports its transfers use, in turn
    ports = function(n, s)
    local t = { "tcp:" .. s.port }
    for p = s.passive[1], s.passive[2] do t[#t + 1] = "tcp:" .. p end
    return t
    end,
    start = function(n, s)
    if n.ftp_password == config.default("network.ftp_password") then
      log.warn("FTP's password is the default (network.ftp_password): anyone on the network can change the card")
    end
    if native.md_net_ftp(n.ftp_user, n.ftp_password, s.port, s.passive[1], s.passive[2]) == 0 then
      return nil, ("TCP port %d not free"):format(s.port)
    end
    end,
    mdns = { type = "_ftp._tcp", text = "app=MiniDexed" } },
  { name = "telnet", setting = "telnet",
    ports = function(n) return { "tcp:" .. n.telnet_port } end,
    start = function(n)                                 -- the console (console.lua)
    if native.md_net_telnet(n.telnet_port) == 0 then
      return nil, ("TCP port %d not free (network.telnet_port)"):format(n.telnet_port)
    end
    end,
    mdns = { type = "_telnet._tcp", port_setting = "telnet_port", text = "app=MiniDexed" } },
  -- OSC: osc.lua opens its port itself (again after a Lua restart)
  { name = "OSC", setting = "osc", ports = function(n) return { "udp:" .. n.osc_port } end,
    mdns = { type = "_osc._udp", port_setting = "osc_port" } },
  { name = "syslog", setting = "syslog", start = function(n)
    local server = ip_u32(n.syslog_server)
    if server == 0 then return nil, "network.syslog_server not set" end
    local why = beyond("syslog_server", server)
    if why then return nil, why end
    native.md_net_syslog(server, n.syslog_port)
  end },
}

local cfg                       -- settings (config.lua), nil until start()
local started = false           -- the network device is started
local init = false              -- the services have been started
local ready = false             -- the network is up
local chosen = nil              -- the mDNS name chosen (NET-8)
local naming = nil              -- choosing one: { names, i, asked (us) }
M.ProbeLimit = 3                -- s a probe may take (then: as free; the services wait for it)
local address = 0               -- the address "net.up" last ran with

-- The names a unit tries, in order: the hostname (as a DNS label: letters,
-- digits and "-"), then with the animal, then with the serial too. With a
-- name given (unit.name), always the hostname and it: then with the serial
function M.names(hostname, given)
  local base = tostring(hostname or config.default("network.hostname")):gsub("[^%w%-]", "-")
  given = given and hardware.clean(given)
  if given and given ~= "" then
    local named = base .. "-" .. given
    return { named, named .. "-" .. (hardware.serial8 or "2"), named .. "-" .. (hardware.serial8 and "2" or "3") }
  end
  if hardware.animal then
    local animal = base .. "-" .. hardware.animal
    return { base, animal, animal .. "-" .. hardware.serial8 }
  end
  return { base, base .. "-2", base .. "-3" }          -- (no serial: QEMU)
end

function M.name()
  return chosen or (cfg and cfg.network.hostname) or config.default("network.hostname")
end

function M.format_ip(n)
  n = tonumber(n)
  return ("%d.%d.%d.%d"):format(n % 256, math.floor(n / 0x100) % 256,
    math.floor(n / 0x10000) % 256, math.floor(n / 0x1000000) % 256)
end

-- net.format_ip's inverse: "192.0.2.5" as the natives have an address, or nil and why
function M.parse_ip(text)
  local a, b, c, d = tostring(text):match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
  if not a or a > 255 or b > 255 or c > 255 or d > 255 then
    return nil, ('"%s": not an address such as "192.0.2.5"'):format(tostring(text))
  end
  return a + b * 0x100 + c * 0x10000 + d * 0x1000000
end

local function on(s)
  return not s.setting or cfg.network[s.setting]
end

local MDNSPort = "udp:5353"             -- (RFC 6762's: every host's)

-- The ports a service takes (its ports function, which may be a script's)
local function ports_of(s, n)
  if not s.ports then return {} end
  local ok, ports = fault.call("net " .. s.name, s.ports, n, s)
  return ok and ports or {}
end

-- The service before name (in M.Services' order: the first keeps it) whose
-- port proto:port is, with the settings now; nil if none
function M.port_user(proto, port, name)
  local n = (cfg or config.current).network
  local key = proto .. ":" .. port
  if n.mdns and key == MDNSPort then return "mDNS" end
  for _, s in ipairs(M.Services) do
    if s.name == name then break end
    if not s.setting or n[s.setting] then
      for _, k in ipairs(ports_of(s, n)) do
        if k == key then return s.name end
      end
    end
  end
  return nil
end

-- The scripts (and menus) told that the network is up; the services they have
-- published meanwhile announced
local function tell()
  address = native.md_net_ip()
  fault.call("mdns", mdns.up)
  hooks.run("net.up", M.format_ip(address), M.name())
end

local function publish_all()
  local n = cfg.network
  if not n.mdns then return end
  for _, s in ipairs(M.Services) do
    local m = s.mdns
    if m and on(s) and s.running ~= false then
      local ok, why = mdns.publish(M.name(), m.type, s.port or n[m.port_setting], m.text)
      if not ok then log.warn("cannot publish the mDNS service %s: %s", m.type, why) end
    end
  end
end

-- Whose port a service would take, in words; nil if none
local function clash(s)
  for _, k in ipairs(ports_of(s, cfg.network)) do
    local proto, port = k:match("^(%a+):(%d+)$")
    local who = proto and M.port_user(proto, port, s.name)
    if who then
      return ("%s port %s is %s's too (each service needs its own port)"):format(proto:upper(), port, who)
    end
  end
end

-- The network has come up for the first time, or Lua was reset with it up:
-- start the services (one that runs already goes on: C++ says that it listens)
local function start_services()
  log("the network is up: starting the services")
  init = true
  native.md_net_ready(1, 0)
  for _, s in ipairs(M.Services) do
    if not on(s) then
      log("%s off (network.%s = false)", s.name, s.setting)
    else
      local why = clash(s)
      s.running = not why
      if not why and s.start then
        local ok, r, failed = fault.call("net " .. s.name, s.start, cfg.network, s)
        why = ok and r == nil and failed
        s.running = ok and not why
      end
      if why then
        fault.warn("net", ("%s not started: %s"):format(s.name, tostring(why)))
      end
    end
  end
  publish_all()
  ready = true
  native.md_net_ready(1, 1)
  tell()
end

-- Chooses the mDNS name, a step each main-loop pass, from names[from]: a
-- probe of each until one is free (the last, even if taken). True once
-- chosen.
local function choose(from)
  if not naming then
    naming = { names = M.names(cfg.network.hostname, cfg.unit and cfg.unit.name), i = from or 1 }
    naming.i = math.min(naming.i, #naming.names)
  end
  local name = naming.names[naming.i]
  if not naming.asked then
    naming.asked = sched.now()
    -- (one that fails, or cannot ask, must not keep FTP and telnet from starting)
    local ok, asking = fault.call("mdns", mdns.probe, name)
    if ok and asking then return false end
  end
  local state = mdns.probe_state()
  if state == "running" and sched.now() - naming.asked < M.ProbeLimit * 1e6 then return false end
  if state == "taken" and naming.i < #naming.names then
    log("%s.local is another host's: trying %s.local", name, naming.names[naming.i + 1])
    naming.i, naming.asked = naming.i + 1, nil
    return false
  end
  if state == "taken" then
    log.warn("%s.local is another host's too: used all the same", name)
  end
  local first = naming.names[1]
  naming = nil
  chosen = name
  fault.call("mdns", mdns.claim, name)
  if name ~= first then
    log.warn("%s.local was another host's: this unit is %s.local", first, name)
  else
    log("the name on the network: %s.local", name)
  end
  return true
end

-- Another host claims the name: unpublished, the next one chosen, then
-- published again
local renaming = false
local function rename()
  if not renaming then
    local was = chosen
    mdns.unpublish(was)
    local i = 1
    for k, n in ipairs(M.names(cfg.network.hostname, cfg.unit and cfg.unit.name)) do if n == was then i = k + 1 end end
    log.warn("another host claims %s.local: choosing again", was)
    renaming, naming = true, nil
    if not choose(i) then return end
  elseif not choose() then
    return
  end
  renaming = false
  publish_all()
  tell()
end

-- True if the card's list of Wi-Fi networks is still the release's, with no
-- network in it (src/config/wpa_supplicant.conf)
local function wifi_unset()
  local f = io.open(M.WPAConfig, "rb")
  local text = f and f:read("*a")
  if f then f:close() end
  return text ~= nil and text:find('ssid="my-ssid"', 1, true) ~= nil
end

-- Why the network may not be up M.UpWait s after its start (it still comes up
-- when it can)
local function not_up()
  if cfg.network.type ~= "wlan" then
    return ("no %s connection after %d s: the cable, or no address given (DHCP)"):format(cfg.network.type, M.UpWait)
  end
  local ssid = M.ssid()
  if ssid then return ("Wi-Fi: connected to %s, but no address given (DHCP)"):format(ssid) end
  local f = io.open(M.WPAConfig, "rb")
  if not f then return ("Wi-Fi: no %s"):format(M.WPAConfig) end
  f:close()
  return ("Wi-Fi: not connected after %d s: the network's name and password in %s, or it is out of reach")
         :format(M.UpWait, M.WPAConfig)
end

-- Starts the network device, if the settings say so. Returns true if it is
-- started.
function M.start(settings)
  cfg = settings or config.current
  if not started and native.md_net_state() ~= 0 then
    -- Lua was restarted: the network runs on (tick does the rest, as at boot)
    started = true
    log("the network is already started")
    return started
  end
  if not cfg.network.enabled then
    log("off (network.enabled)")
    return started
  end
  if started then return true end
  M.wifi_unset = cfg.network.type == "wlan" and wifi_unset()
  if M.wifi_unset then          -- (not a problem to show: the image comes so)
    log.warn("Wi-Fi is not set up: put your network's name and password in %s", M.WPAConfig)
    return false
  end
  local ip, mask, gw, dns = 0, 0, 0, 0          -- DHCP
  if not cfg.network.dhcp then
    if cfg.network.ip_address and cfg.network.subnet_mask then
      ip, mask = ip_u32(cfg.network.ip_address), ip_u32(cfg.network.subnet_mask)
      gw, dns = ip_u32(cfg.network.default_gateway), ip_u32(cfg.network.dns_server)
    else
      log("no address or subnet mask (network.ip_address, subnet_mask): DHCP")
    end
  end
  -- Wi-Fi takes a second or so to start: the watchdog waits
  local was = native.md_watchdog_enable(0)
  local result = native.md_net_start(cfg.network.type, cfg.network.hostname,
              ip, mask, gw, dns, cfg.network.local_only and 1 or 0, M.FirmwarePath, M.WPAConfig)
  native.md_watchdog_enable(was)
  started = result == 1
  M.started_at, M.failed = sched.now(), not started
  if started then
    sched.after(M.UpWait * 1000, function()
      if not init then fault.warn("net", not_up()) end
    end)
  else
    fault.warn("net", (cfg.network.type == "wlan"
      and "Wi-Fi did not start (network.type): is it on this Pi, and its firmware in " .. M.FirmwarePath .. "?"
      or "the network did not start (network.type %s)"):format(cfg.network.type))
  end
  return started
end

-- Every main-loop pass: follows the network going up and down
function M.tick()
  if not started then return end
  local running = native.md_net_running() ~= 0
  if not init and running then
    if cfg.network.mdns and not chosen and not choose() then return end
    start_services()
  end
  -- (a probe the link dropped under is sent again once it is back)
  if not running and naming then naming.asked = nil end
  if ready and running and (renaming or (chosen and mdns.conflict())) then
    rename()
  end
  if ready and not running then
    log.warn("the network is down")
    ready = false
    native.md_net_ready(1, 0)
    mdns.unpublish(M.name())
    -- (the note offs and pedal ups to come are lost)
    native.md_midi_release("rtp")
    native.md_midi_release("udp")
    native.md_midi_release("web")
    hooks.run("net.down")               -- (OSC's: osc.lua)
  elseif not ready and running then
    log("the network is up again")
    ready = true
    native.md_net_ready(1, 1)
    if not renaming then                -- (else rename does both)
      publish_all()
      tell()
    end
  elseif ready and running and not renaming and native.md_net_ip() ~= address then
    log("the address is now %s", M.format_ip(native.md_net_ip()))
    tell()
  end
end

function M.goodbye() mdns.goodbye() end

-- For the console: started, services started, up, and the IP address
function M.status()
  return started, init, ready, started and M.format_ip(native.md_net_ip()) or nil
end

function M.state()
  local info, one = ffi.new("md_net_status"), ffi.new("md_wifi_network")
  local _, _, up, address = M.status()
  local state = { up = up, address = address, name = M.name(),
                  seconds = M.started_at and (sched.now() - M.started_at) / 1e6 or 0 }
  if M.failed then state.started = false end
  if started and native.md_net_info(info) ~= 0 then
    state.info = { wifi = info.wifi, networks = info.networks, refused = info.refused, link = info.link,
                   dhcp = info.dhcp, asked = info.asked, offers = info.offers, refusals = info.refusals }
    if not up then
      state.heard = {}
      for i = 0, 63 do
        if native.md_net_heard(i, one) == 0 then break end
        state.heard[i + 1] = { ssid = ffi.string(one.ssid), wanted = one.wanted ~= 0, security = one.security,
                               level = one.level, freq = one.freq }
      end
    end
  end
  return state
end

-- How many are connected to a service now: "rtp" (an RTP-MIDI session),
-- "ftp", "telnet" or "web" (a page); nil for another name
local Counted = { rtp = 0, ftp = 1, telnet = 2, web = 3 }        -- (CNetwork::TService)
function M.clients(name)
  local n = Counted[name]
  return n and native.md_net_clients(n)
end

-- The WLAN's SSID while connected; nil if not (or the network is not WLAN)
local ssid_buf = ffi.new("char[33]")             -- (an SSID is 32 bytes at most)
function M.ssid()
  if not started then return nil end
  local n = native.md_net_ssid(ssid_buf, 33)
  return n >= 0 and ffi.string(ssid_buf, n) or nil
end

return M
