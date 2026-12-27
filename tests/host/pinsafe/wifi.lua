-- wifi.lua (pinsafe-test.lua runs it): wpa_supplicant.conf files with the slips
-- people make, and how far the network gets.
return function(check)
  local repo = arg[1]
  local wifi = require "pinsafe.wifi"
  local report = require "pinsafe.report"

  local Good = "country=GB\n\nnetwork={\n\tssid=\"Home\"\n\tpsk=\"correct horse\"\n\tproto=WPA2\n\tkey_mgmt=WPA-PSK\n}\n"
  local function said(text)
    local r, all = wifi.check_file(text), {}
    for i, p in ipairs(r.problems) do all[i] = p[1] .. " | " .. p[2] end
    return table.concat(all, "\n"), r
  end
  local all, r = said(Good)
  check("wifi: a good file", all, "")
  check("wifi: its name", table.concat(r.names, ","), "Home")
  check("wifi: its country", r.country, "GB")
  check("wifi: with CR LF", (said((Good:gsub("\n", "\r\n")))), "")
  check("wifi: with comments", (said("# mine\n" .. Good:gsub("Home\"", "Home\"   # upstairs"))), "")
  check("wifi: an open network", (said("country=US\nnetwork={\nssid=\"Cafe\"\nkey_mgmt=NONE\n}")), "")
  check("wifi: a name in hex", (said((Good:gsub('"Home"', "486f6d65")))), "")
  check("wifi: a key in hex", (said((Good:gsub('"correct horse"', ("0f"):rep(32))))), "")
  local f = assert(io.open(repo .. "/src/config/wpa_supplicant.conf"))
  local released = f:read("*a")
  f:close()
  all, r = said(released)
  check("wifi: the release's: not set up", r.unset, true)
  check("wifi: the release's: no mistakes", all, "")

  -- { what, the file, what is said }
  for _, t in ipairs {
    { "no country", Good:gsub("country=GB\n", ""), "country is not set" },
    { "UK", Good:gsub("GB", "UK"), "country=GB" },
    { "small letters", Good:gsub("GB", "gb"), "two capital letters" },
    { "none at all", nil, "is not on the SD card" },
    { "UTF-16", "\255\254c\0o\0", "UTF-16" },
    { "a BOM", "\239\187\191" .. Good, "BOM" },
    { "curly quotes", Good:gsub('"Home"', "\226\128\156Home\226\128\157"), "curly quotes" },
    { "a short password", Good:gsub("correct horse", "secret7"), "has 7 characters" },
    { "the name without quotes", Good:gsub('"Home"', "Home"), "name is not between quotes" },
    { "the password without quotes", Good:gsub('"correct horse"', "correcthorse"), "password is not between quotes" },
    { "the example's password", Good:gsub("correct horse", "my-password"), "still the example's" },
    { "spaces", Good:gsub('ssid="', 'ssid = "'), "no spaces beside the =" },
    { "SSID", Good:gsub("ssid=", "SSID="), "small letters" },
    { "password=", Good:gsub("psk=", "passwd="), "psk=" },
    { "network = {", Good:gsub("network=", "network = "), "it must be network={" },
    { "not closed", Good:gsub("}\n", ""), "not closed" },
    { "no password", Good:gsub("%s*psk=[^\n]*", ""), "no psk= line" },
    { "outside", "country=GB\nssid=\"Home\"\npsk=\"correct horse\"\n", "outside network={" },
    { "WPA3", Good:gsub("WPA%-PSK", "SAE"), "WPA3" },
    { "protected frames", Good:gsub("}", "ieee80211w=2\n}"), "ieee80211w=2" },
  } do
    local text = t[2]
    check("wifi: " .. t[1], (said(text)):find(t[3], 1, true) ~= nil, true)
    if not (said(text)):find(t[3], 1, true) then print("  it says: " .. said(text)) end
    if text then
      check("wifi: " .. t[1] .. ": the password is not said", (said(text)):find("correct", 1, true), nil)
      check("wifi: " .. t[1] .. ": nor a short one", (said(text)):find("secret7", 1, true), nil)
    end
  end

  -- How far it got
  local function network(change, info, more)
    local cfg = { network = { enabled = true, type = "wlan", dhcp = true, ftp = true, telnet = false, rtp_midi = true } }
    for k, v in pairs(change or {}) do cfg.network[k] = v end
    local facts = { cfg = cfg, file = wifi.check_file(Good), started = true, seconds = 60, board = { wifi = true, fast_wifi = false } }
    if info then
      facts.info = { wifi = 3, networks = 1, refused = 0, link = 0, dhcp = 0, asked = 0, offers = 0, refusals = 0 }
      for k, v in pairs(info) do facts.info[k] = v end
    end
    for k, v in pairs(more or {}) do facts[k] = v end
    local list = wifi.network(facts)
    for _, x in ipairs(list) do
      if x.id == "network" then return x, list end
    end
  end
  local function is(name, x, level, text)
    check("network, " .. name .. ": level", x and x.level, level)
    local said_it = x and ((x.shown or "") .. " " .. x.text .. " " .. table.concat(x.fix or {}, " ")) or ""
    check(("network, %s: says %q"):format(name, text), said_it:find(text, 1, true) ~= nil, true)
    if not said_it:find(text, 1, true) then print("  it says: " .. said_it) end
  end
  local Home = { ssid = "Home", wanted = true, security = 3, level = -50, freq = 2437 }
  local Other = { ssid = "Neighbour", wanted = false, security = 3, level = -60, freq = 5180 }
  local function with(n, change) local c = {} for k, v in pairs(n) do c[k] = v end for k, v in pairs(change) do c[k] = v end return c end

  is("off", network { enabled = false }, "info", "off")
  is("no Wi-Fi on this Pi", network(nil, nil, { board = { wifi = false, ethernet = true } }), "bad", "ethernet")
  is("no socket on this Pi", network({ type = "ethernet" }, nil, { board = { wifi = true, ethernet = false } }), "bad", "no network socket")
  is("not set up", network(nil, nil, { file = wifi.check_file(released) }), "check", "not set up yet")
  is("did not start", network(nil, nil, { started = false }), "bad", "firmware/")
  is("not begun yet", network(nil, { wifi = -1 }, { seconds = 0.1 }), "check", "starting")
  is("the file not read", network(nil, { wifi = -1 }), "bad", "could not be read")
  is("looking", network(nil, {}, { heard = {}, seconds = 3 }), "check", "looking")
  is("nothing heard", network(nil, {}, { heard = {} }), "bad", "no Wi-Fi network at all")
  is("not among them", network(nil, {}, { heard = { Other } }), "bad", "2.4 GHz networks only")
  local x = network(nil, {}, { heard = { with(Other, { ssid = "HOME" }) } })
  is("nearly the name", x, "bad", "the file says \"Home\", but the network heard is \"HOME\"")
  check("network, nearly the name: not in the log", report.lines({ x })[1][2]:find("HOME", 1, true), nil)
  is("a wrong password", network(nil, { refused = 2 }, { heard = { Other, Home } }), "bad", "refused the password")
  is("WPA3 only", network(nil, { refused = 1 }, { heard = { with(Home, { security = 4 }) } }), "bad", "WPA3 only")
  is("a weak one", network(nil, {}, { heard = { with(Home, { level = -85 }) } }), "check", "weak")
  is("no DHCP", network(nil, { wifi = 9, dhcp = 1, asked = 4 }, { heard = { Home } }), "bad", "no answer")
  is("DHCP waits", network(nil, { wifi = 9, dhcp = 1, asked = 1 }, { heard = { Home } }), "check", "waits for an address")
  is("DHCP refuses", network(nil, { wifi = 9, dhcp = 1, asked = 2, refusals = 2 }), "bad", "refused to give")
  is("up", network(nil, { wifi = 9, dhcp = 2 }, { up = true, address = "192.168.1.20", name = "MiniDexed" }), "ok", "192.168.1.20")
  is("no cable", network({ type = "ethernet" }, {}), "bad", "no link")
  is("a cable, no DHCP", network({ type = "ethernet" }, { link = 1, dhcp = 1, asked = 5 }), "bad", "asked 5 times")
  local _, list = network({ dhcp = false, ip_address = { 192, 168, 1, 50 }, subnet_mask = { 255, 255, 255, 0 },
                            default_gateway = { 192, 168, 0, 1 } }, { wifi = 9, dhcp = -1 })
  local texts = {}
  for i, y in ipairs(list) do texts[i] = y.text end
  check("network: a gateway elsewhere", table.concat(texts, "|"):find("not in the same network", 1, true) ~= nil, true)
end
