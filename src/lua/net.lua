-- net.lua: the network bring-up. start()
-- reads the settings and starts the network device, and tick() (every
-- main-loop pass) starts the services once the network is up, and
-- publishes or withdraws them as it goes down and comes back. This is what
-- CMiniDexed::InitNetwork and UpdateNetwork did. The protocols (UDP MIDI,
-- RTP-MIDI, FTP, mDNS, syslog) stay in C++: each step is a native, traced
-- as "net" by C++ whoever calls it.
--
-- The fixed values of the C++ code are fields here, to change before
-- start() (or before the network comes up, for the services).

local N = require "native"
local bit = require "bit"
local display = require "display"

local M = {}

M.firmware_path = "SD:firmware/"		-- WLAN firmware
M.wpa_config = "SD:wpa_supplicant.conf"	-- WLAN networks
M.ftp_user = "admin"
M.ftp_password = "admin"
M.syslog_port = 8514
-- The mDNS services published while the network is up, under the hostname
-- The mDNS services; one with a setting is published only if that is on
M.services = {
	{ type = "_apple-midi._udp", port = 5004 },
	{ type = "_ftp._tcp", port = 21, text = "app=MiniDexed", setting = "NetworkFTPEnabled" },
}

local cfg			-- settings (config.lua), nil until start()
local started = false		-- the network device is started
local init = false		-- the services have been started
local ready = false		-- the network is up

-- { a, b, c, d } (config.lua's "ip") as the natives' uint32_t, 0 if absent
local function ip_u32(ip)
	if not ip then return 0 end
	return ip[1] + ip[2] * 0x100 + ip[3] * 0x10000 + ip[4] * 0x1000000
end

function M.format_ip(n)
	n = tonumber(n)
	return ("%d.%d.%d.%d"):format(n % 256, math.floor(n / 0x100) % 256,
		math.floor(n / 0x10000) % 256, math.floor(n / 0x1000000) % 256)
end

local function publish_all()
	for _, s in ipairs(M.services) do
		if s.setting and not cfg[s.setting] then
			-- not running: not published
		elseif N.md_net_publish(cfg.NetworkHostname, s.type, s.port, s.text) == 0 then
			-- C++ stopped here (LOGPANIC); a performance instrument goes on
			print(("net: cannot publish the mDNS service %s"):format(s.type))
		end
	end
end

-- The network has come up for the first time: start the services
local function start_services()
	print("Network became ready, initializing network services")
	init = true
	N.md_net_ready(1, 0)
	local ip = M.format_ip(N.md_net_ip())
	N.md_net_udpmidi()
	if cfg.NetworkFTPEnabled then
		N.md_net_ftp(M.ftp_user, M.ftp_password)
	else
		print("FTP daemon not started (NetworkFTPEnabled=0)")
	end
	display.write(ip, "", "TG1", false, true)
	publish_all()
	if cfg.NetworkSyslogEnabled then
		local server = ip_u32(cfg.NetworkSyslogServerIPAddress)
		if server ~= 0 then
			N.md_net_syslog(server, M.syslog_port)
		else
			print("Syslog server IP not set")
		end
	else
		print("Syslog server is not enabled in configuration")
	end
	ready = true
	N.md_net_ready(1, 1)
end

-- Starts the network device, if the settings say so. Returns true if it is
-- started.
function M.start(settings)
	cfg = settings or {}
	local state = N.md_net_state()
	if not started and bit.band(state, 1) ~= 0 then
		-- Lua was restarted: the network runs on
		started = true
		init = bit.band(state, 2) ~= 0
		ready = bit.band(state, 4) ~= 0
		print("net: the network is already started")
		return started
	end
	if started or not cfg.NetworkEnabled then
		if not cfg.NetworkEnabled then
			print("Network is not enabled in configuration")
		end
		return started
	end
	local ip, mask, gw, dns = 0, 0, 0, 0		-- DHCP
	if not cfg.NetworkDHCP then
		if cfg.NetworkIPAddress and cfg.NetworkSubnetMask then
			ip, mask = ip_u32(cfg.NetworkIPAddress), ip_u32(cfg.NetworkSubnetMask)
			gw, dns = ip_u32(cfg.NetworkDefaultGateway), ip_u32(cfg.NetworkDNSServer)
		else
			print("Neither DHCP nor IP address/subnet mask is set, using DHCP")
		end
	end
	local result = N.md_net_start(cfg.NetworkType or "", cfg.NetworkHostname or "",
				      ip, mask, gw, dns, M.firmware_path, M.wpa_config)
	started = result == 1
	return started
end

-- Every main-loop pass: follows the network going up and down
function M.tick()
	if not started then return end
	local running = N.md_net_running() ~= 0
	if not init and running then
		start_services()
	end
	if ready and not running then
		print("Network disconnected")
		ready = false
		N.md_net_ready(1, 0)
		N.md_net_unpublish(cfg.NetworkHostname)
	elseif not ready and running then
		print("Network connection reestablished")
		ready = true
		N.md_net_ready(1, 1)
		publish_all()
	end
end

-- For the console: started, services started, up, and the IP address
function M.status()
	return started, init, ready, started and M.format_ip(N.md_net_ip()) or nil
end

return M
