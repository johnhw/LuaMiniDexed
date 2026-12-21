-- net.lua: the network bring-up. start() reads the settings and starts
-- the network device, and tick() (every main-loop pass) starts the
-- services once the network is up, and publishes or withdraws them as it
-- goes down and comes back. If Lua does not run, neither does the network.
-- The protocols (UDP MIDI, RTP-MIDI, FTP, mDNS, syslog, the telnet
-- console's bytes) stay in C++: each step is a native, traced as "net" by
-- C++ whoever calls it.
--
-- The services (M.Services) are a list: a script may add one, or change
-- one's port, before the network comes up. When the network comes up, and
-- each time it comes back, the hook point "net.up" runs (ip, hostname):
-- the menus show the address (hooks.lua).

local native = require "native"
local bit = require "bit"
local ffi = require "ffi"
local config = require "config"
local fault = require "fault"
local hooks = require "hooks"
local log = require("util").logger("net")

local M = {}

M.FirmwarePath = "SD:firmware/"         -- WLAN firmware
M.WPAConfig = "SD:wpa_supplicant.conf"  -- WLAN networks

-- { a, b, c, d } (config.lua's "ip") as the natives' uint32_t, 0 if absent
local function ip_u32(ip)
  if not ip then return 0 end
  return ip[1] + ip[2] * 0x100 + ip[3] * 0x10000 + ip[4] * 0x1000000
end

-- The services, started in order once the network is up. Each:
--   name      for the log
--   setting   network.<setting> switches it on (none: always on)
--   port      its port, if it is not a setting
--   start     fn(network settings, service): starts it; may return nil,
--             why not
--   mdns      { type, port_setting, text }: published while the network
--             is up (network.mdns), under the hostname, at the service's
--             port or the setting's
M.Services = {
  { name = "RTP-MIDI", setting = "rtp_midi", port = 5004,      -- (and 5005: MIDI)
    start = function(n, s)
    if native.md_net_rtpmidi(n.hostname, s.port) == 0 then
      return nil, ("UDP ports %d-%d not free"):format(s.port, s.port + 1)
    end
    end,
    mdns = { type = "_apple-midi._udp" } },
  { name = "UDP MIDI", setting = "udp_midi",
    start = function(n)
    -- sent to network.udp_midi_address: none set, broadcast; 0.0.0.0, not sent
    local to = n.udp_midi_address and ip_u32(n.udp_midi_address) or 0xFFFFFFFF
    if native.md_net_udpmidi(n.udp_midi_port, to) == 0 then
      return nil, ("UDP port %d not free (network.udp_midi_port)"):format(n.udp_midi_port)
    end
    end },
  { name = "FTP", setting = "ftp", port = 21,
    start = function(n, s)
    if n.ftp_password == config.default("network.ftp_password") then
      log.warn("FTP's password is the default (network.ftp_password): anyone on the network can change the card")
    end
    if native.md_net_ftp(n.ftp_user, n.ftp_password, s.port) == 0 then
      return nil, ("TCP port %d not free"):format(s.port)
    end
    end,
    mdns = { type = "_ftp._tcp", text = "app=MiniDexed" } },
  { name = "telnet", setting = "telnet",
    start = function(n)                                 -- the console (console.lua)
    if native.md_net_telnet(n.telnet_port) == 0 then
      return nil, ("TCP port %d not free (network.telnet_port)"):format(n.telnet_port)
    end
    end,
    mdns = { type = "_telnet._tcp", port_setting = "telnet_port", text = "app=MiniDexed" } },
  -- OSC: osc.lua opens its port itself (again after a Lua restart)
  { name = "OSC", setting = "osc", mdns = { type = "_osc._udp", port_setting = "osc_port" } },
  { name = "syslog", setting = "syslog", start = function(n)
    local server = ip_u32(n.syslog_server)
    if server == 0 then return nil, "network.syslog_server not set" end
    native.md_net_syslog(server, n.syslog_port)
  end },
}

local cfg                       -- settings (config.lua), nil until start()
local started = false           -- the network device is started
local init = false              -- the services have been started
local ready = false             -- the network is up

function M.format_ip(n)
  n = tonumber(n)
  return ("%d.%d.%d.%d"):format(n % 256, math.floor(n / 0x100) % 256,
    math.floor(n / 0x10000) % 256, math.floor(n / 0x1000000) % 256)
end

local function on(s)
  return not s.setting or cfg.network[s.setting]
end

local function publish_all()
  local n = cfg.network
  if not n.mdns then return end
  for _, s in ipairs(M.Services) do
    local m = s.mdns
    if m and on(s) and native.md_net_publish(n.hostname, m.type,
          s.port or n[m.port_setting], m.text) == 0 then
      log.warn("cannot publish the mDNS service %s", m.type)
    end
  end
end

-- The network has come up for the first time: start the services
local function start_services()
  log("the network is up: starting the services")
  init = true
  native.md_net_ready(1, 0)
  for _, s in ipairs(M.Services) do
    if not on(s) then
      log("%s off (network.%s = false)", s.name, s.setting)
    elseif s.start then
      local ok, r, why = fault.call("net " .. s.name, s.start, cfg.network, s)
      if ok and r == nil and why then
        fault.warn("net", ("%s not started: %s"):format(s.name, tostring(why)))
      end
    end
  end
  publish_all()
  ready = true
  native.md_net_ready(1, 1)
  hooks.run("net.up", M.format_ip(native.md_net_ip()), cfg.network.hostname)
end

-- Starts the network device, if the settings say so. Returns true if it is
-- started.
function M.start(settings)
  cfg = settings or config.current
  local state = native.md_net_state()
  if not started and bit.band(state, 1) ~= 0 then
    -- Lua was restarted: the network runs on
    started = true
    init = bit.band(state, 2) ~= 0
    ready = bit.band(state, 4) ~= 0
    log("the network is already started")
    return started
  end
  if not cfg.network.enabled then
    log("off (network.enabled)")
    return started
  end
  if started then return true end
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
              ip, mask, gw, dns, M.FirmwarePath, M.WPAConfig)
  native.md_watchdog_enable(was)
  started = result == 1
  return started
end

-- Every main-loop pass: follows the network going up and down
function M.tick()
  if not started then return end
  local running = native.md_net_running() ~= 0
  if not init and running then
    start_services()
  end
  if ready and not running then
    log.warn("the network is down")
    ready = false
    native.md_net_ready(1, 0)
    native.md_net_unpublish(cfg.network.hostname)
  elseif not ready and running then
    log("the network is up again")
    ready = true
    native.md_net_ready(1, 1)
    publish_all()
    hooks.run("net.up", M.format_ip(native.md_net_ip()), cfg.network.hostname)
  end
end

-- For the console: started, services started, up, and the IP address
function M.status()
  return started, init, ready, started and M.format_ip(native.md_net_ip()) or nil
end

-- The WLAN's SSID while connected; nil if not (or the network is not WLAN)
local ssid_buf = ffi.new("char[33]")             -- (an SSID is 32 bytes at most)
function M.ssid()
  if not started then return nil end
  local n = native.md_net_ssid(ssid_buf, 33)
  return n >= 0 and ffi.string(ssid_buf, n) or nil
end

return M
