-- wifi.lua: why the network does not come up: the slips people make in
-- wpa_supplicant.conf, and how far the Wi-Fi, the router's DHCP or the cable
-- got. Only data in and out (the host test gives it files and states); the
-- findings are as advice.lua's.
--
--   wifi.check_file(text)     what is wrong in a wpa_supplicant.conf (nil: there
--                             is none; false: it is, and could not be read): { problems = { { text, fix }, ... },
--                             names = { the networks' names }, country = "GB",
--                             unset = true: it is still the release's }. The
--                             password is never in what it says
--   wifi.network(facts)       the findings on the network. facts:
--       cfg       the settings
--       file      check_file's result (Wi-Fi only)
--       started   false: the network device did not start; nil: not tried yet
--       info      md_net_info's: { wifi, networks, refused, heard, country, link,
--                 dhcp, asked, offers, refusals, server, mask, gateway } (the
--                 addresses as text); nil: no network
--       heard     md_net_heard's, a list of { ssid, wanted, security, level, freq }
--       up        true: it is up, with address ("192.168.1.20") and name
--       seconds   s since it was started
--       board     pi.board's: { wifi =, fast_wifi =, ethernet = } (nil: not known)
--
-- A finding with private = true has a network's name in it: it goes on the
-- displays and in the report on the card, not in the log (which may go to a
-- syslog server, or into a bug report): text is then said without it, and
-- shown has it.

local M = {}

M.File = "wpa_supplicant.conf"
M.AskedTimes = 3                -- DHCP requests with no answer: something is wrong
M.ReadSeconds = 5               -- its file is read by then
M.JoinSeconds = 20              -- a Wi-Fi network is mostly joined by then
M.WeakLevel = -78               -- dBm: weaker than this is a problem

-- The settings of a network that people use; the file is refused whole for one that
-- the supplicant does not know
local Known = {}
for k in ([[ssid scan_ssid bssid psk proto key_mgmt pairwise group auth_alg priority disabled id_str mode
  frequency freq_list scan_freq ieee80211w eap identity anonymous_identity password phase1 phase2 ca_cert
  wep_key0 wep_key1 wep_key2 wep_key3 wep_tx_keyidx proactive_key_caching bgscan mac_addr sae_password
  beacon_int dtim_period disable_ht disable_vht disable_he]]):gmatch("%S+") do Known[k] = true end

local Example = "network={\n\tssid=\"the network's name\"\n\tpsk=\"its password\"\n}"

function M.check_file(text)
  local problems, names = {}, {}
  local result = { problems = problems, names = names }
  local function bad(what, fix) problems[#problems + 1] = { what, fix } end
  if text == nil then
    bad(M.File .. " is not on the SD card", "Copy it from the release's files, or write it again; its name must not end "
      .. "in .txt (Windows hides that).")
    return result
  end
  if text == false then         -- (there, and not read: not "not there")
    bad(M.File .. " is on the SD card but cannot be read", "The card may be failing: copy its files to another card.")
    return result
  end
  if text:find("^\255\254") or text:find("^\254\255") or text:find("%z") then
    bad(M.File .. " is saved as Unicode (UTF-16), which cannot be read",
      "In Notepad: Save as, Encoding: UTF-8 (or ANSI).")
    return result
  end
  if text:find("^\239\187\191") then
    text = text:sub(4)
    if not text:find("^%s*[#\r\n]") then        -- (its first line is lost, unless it is a comment: and then it is an error)
      bad(M.File .. " starts with a mark Windows put there (a BOM), so its first line is not understood",
        "In Notepad: Save as, Encoding: UTF-8 (not \"with BOM\"), or put an empty line first.")
    end
  end
  if text:find("\226\128[\152\153\156\157]") then
    bad("it has curly quotes, as a word processor makes them",
      "Type them again as plain ones (\"), in a plain editor (Notepad).")
  end

  local network, line_number = nil, 0
  local function done()
    local n = network
    network = nil
    if not n.ssid then
      bad("a network has no ssid= line", "Its name goes there: ssid=\"the network's name\".")
    end
    if not n.psk and not n.open and not n.other then
      bad("a network has no psk= line (its password)", "psk=\"its password\"; for one with no password: key_mgmt=NONE.")
    end
  end
  local function setting(key, value)
    if key:lower() ~= key and Known[key:lower()] then
      bad(("line %d: %s must be in small letters"):format(line_number, key), key:lower() .. "=...")
      key = key:lower()
    elseif not Known[key] then
      bad(("line %d: %s is not a setting it knows, so the whole file is refused"):format(line_number, key),
        (key:lower():find("pass") and "The password's is psk=\"...\"." or "The settings are ssid= and psk=."))
    end
    local quoted = value:match('^"(.*)"$')
    if key == "ssid" then
      network.ssid = true
      if quoted == "my-ssid" then
        result.unset = true
      elseif quoted == "" or quoted and #quoted > 32 then
        bad(("line %d: a network's name has 1 to 32 characters"):format(line_number), "ssid=\"the network's name\"")
      elseif quoted then
        names[#names + 1] = quoted
      elseif not value:match("^%x+$") or #value % 2 == 1 then
        bad(("line %d: the network's name is not between quotes"):format(line_number), "ssid=\"the network's name\"")
      end
    elseif key == "psk" then
      network.psk = true
      if quoted == "my-password" then
        if not result.unset then bad("the password is still the example's", "Put the network's own at psk=.") end
      elseif quoted and (#quoted < 8 or #quoted > 63) then
        bad(("line %d: the password has %d characters, and a Wi-Fi password has 8 to 63: the whole file is refused")
          :format(line_number, #quoted), "Is it the right one, and all of it?")
      elseif quoted and (quoted:find("^%s") or quoted:find("%s$")) then
        bad(("line %d: the password starts or ends with a space"):format(line_number), "Take it out, unless it is really so.")
      elseif not quoted and not value:match("^%x+$") or not quoted and #value ~= 64 then
        bad(("line %d: the password is not between quotes"):format(line_number), "psk=\"its password\"")
      end
    elseif key == "ieee80211w" and value == "2" then
      bad(("line %d: ieee80211w=2 (protected management frames, always) is not supported"):format(line_number),
        "Take the line out, and set the router's PMF to optional (\"capable\") or off.")
    elseif key == "key_mgmt" then
      network.open = value == "NONE"
      network.other = value:find("EAP") ~= nil
      if value:find("SAE") and not value:find("WPA%-PSK") then
        bad(("line %d: WPA3 (SAE) is not supported"):format(line_number),
          "key_mgmt=WPA-PSK, and set the router to WPA2, or to WPA2 and WPA3.")
      end
    end
  end

  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    line_number = line_number + 1
    line = line:match("^%s*(.-)%s*$")
    if not line:find('"') then line = line:gsub("%s*#.*$", "")
    else line = line:gsub('("[^"]*")%s*#[^"]*$', "%1") end
    if line == "" or line:find("^#") then       -- nothing
    elseif line:find("^network") then
      if network then
        bad(("line %d: a new network starts before the last one is closed"):format(line_number), "End each with a line: }")
        done()
      end
      if line ~= "network={" then
        bad(("line %d: it must be network={ with no spaces, and nothing after it"):format(line_number), Example)
      end
      network = {}
    elseif line == "}" then
      if network then done() else
        bad(("line %d: a } with no network={ before it"):format(line_number), Example)
      end
    else
      local key, value = line:match("^(.-)=(.*)$")
      if not key then
        bad(("line %d is not understood"):format(line_number), "Each line is a setting, as ssid=\"...\", or starts with #.")
      elseif key:find("%s$") or value:find("^%s") then
        bad(("line %d: no spaces beside the = (%s)"):format(line_number, key:match("^%S+") or ""),
          (key:match("^%S+") or "") .. "=...")
        key, value = key:match("^(.-)%s*$"), value:match("^%s*(.-)$")
        if network then setting(key, value) end
      elseif network then
        setting(key, value)
      end
      if key and not network then
        key = key:match("^(.-)%s*$")
        if key == "ssid" or key == "psk" then
          bad(("line %d: %s= is outside network={ ... }"):format(line_number, key), Example)
        elseif key:lower() == "country" then
          result.country = value:gsub('"', "")
          if key ~= "country" then bad(("line %d: country must be in small letters"):format(line_number), "country=GB") end
        end
      end
    end
  end
  if network then
    bad("the last network is not closed", "End it with a line: }")
    done()
  end
  local c = result.country
  if not c then
    bad("the country is not set, and the Wi-Fi chip joins no network without it",
      "Add a line at its top: country=GB (US, DE, FR, JP ...: yours).")
  elseif c == "UK" then
    bad("country=UK is not a country's code", "The United Kingdom's is GB: country=GB")
  elseif not c:match("^%u%u$") then
    bad(("country=%s is not a country's code"):format(c:sub(1, 12)), "It is two capital letters: GB, US, DE, FR, JP ...")
  end
  return result
end

---------------------------------------------------------------------------
-- How far it got

local function band(freq) return freq >= 4900 and "5 GHz" or "2.4 GHz" end

-- The names heard, the strongest first, once each
local function strongest(heard, most)
  local best, list = {}, {}
  for _, n in ipairs(heard) do
    if n.ssid ~= "" and (not best[n.ssid] or best[n.ssid].level < n.level) then
      if not best[n.ssid] then list[#list + 1] = n.ssid end
      best[n.ssid] = n
    end
  end
  table.sort(list, function(a, b) return best[a].level > best[b].level end)
  local out = {}
  for i = 1, math.min(#list, most) do
    local n = best[list[i]]
    out[i] = ("\"%s\" (%s, %d dBm)"):format(n.ssid, band(n.freq), n.level)
  end
  return out, #list
end

-- A name heard that is the file's but for its capitals or a space
local function nearly(names, heard)
  local function plain(s) return (s:lower():gsub("[%s%-_]", "")) end
  for _, want in ipairs(names) do
    for _, n in ipairs(heard) do
      if n.ssid ~= want and n.ssid ~= "" and plain(n.ssid) == plain(want) then return want, n.ssid end
    end
  end
end

local function dhcp(info, add, how)
  if info.refusals > 0 and info.dhcp ~= 2 then
    add { id = "network", level = "bad", area = "Network", short = "no address: refused",
      text = ("%s, but the router refused to give it an address (%d times)"):format(how, info.refusals),
      fix = { "Restart the router, or see if it lets only known devices in (a MAC filter)." } }
  elseif info.asked >= M.AskedTimes then
    add { id = "network", level = "bad", area = "Network", short = "no address (DHCP)",
      text = ("%s, but asked %d times for an address (DHCP) and got no answer"):format(how, info.asked),
      fix = { "Is the router's DHCP server on? Has it addresses left? A MAC filter?",
              "Joined straight to a computer there is no DHCP: give the address yourself, in minidexed.lua: "
              .. "network.dhcp = false; network.ip_address = \"192.168.1.50\"; network.subnet_mask = \"255.255.255.0\"" } }
  else
    add { id = "network", level = "check", area = "Network", short = "waiting for an address",
      text = how .. ", and waits for an address (DHCP)" }
  end
end

-- The addresses given in the settings: do they fit together?
local function static(cfg, add)
  local n = cfg.network
  if n.dhcp then return true end
  local ip, mask, gw = n.ip_address, n.subnet_mask, n.default_gateway
  if not ip or not mask then
    add { id = "address", level = "check", area = "Network", short = "no address in the settings",
      text = "network.dhcp is false, but network.ip_address or network.subnet_mask is not set: DHCP is used all the same",
      fix = { "Set both, or network.dhcp = true." } }
    return false
  end
  local host, all, same = false, true, true
  for i = 1, 4 do
    local free = 255 - mask[i]
    local part = ip[i] % (free + 1)
    if part ~= 0 then host = true end
    if part ~= free then all = false end
    if gw and ip[i] - part ~= gw[i] - gw[i] % (free + 1) then same = false end
  end
  if not host or all then
    add { id = "address", level = "bad", area = "Network", short = "a bad IP address",
      text = ("network.ip_address %s is the network's own, not a device's"):format(table.concat(ip, ".")),
      fix = { "Its last number is 1 to 254, and no other device's." } }
  elseif not same then
    add { id = "address", level = "bad", area = "Network", short = "the gateway does not fit",
      text = ("network.default_gateway %s is not in the same network as %s"):format(table.concat(gw, "."), table.concat(ip, ".")),
      fix = { "The two mostly differ in the last number only." } }
  end
  return true
end

local function services(cfg)
  local on = {}
  for _, s in ipairs { { "ftp", "FTP" }, { "telnet", "telnet" }, { "rtp_midi", "RTP-MIDI" }, { "osc", "OSC" } } do
    if cfg.network[s[1]] then on[#on + 1] = s[2] end
  end
  return #on > 0 and table.concat(on, ", ") or "no services"
end

local function wireless(facts, add)
  local cfg, info, heard, file = facts.cfg, facts.info, facts.heard or {}, facts.file
  local function say(level, text, short, fix, shown)
    add { id = "network", level = level, area = "Wi-Fi", text = text, short = short, fix = fix,
          shown = shown, private = shown ~= nil }
  end
  if info.wifi < 0 and facts.seconds < M.ReadSeconds then
    say("check", "starting", "starting...")
    return
  elseif info.wifi < 0 then
    say("bad", M.File .. " could not be read", "its file is not valid", { file and #file.problems > 0
      and "Put right what is said of it here." or "Start again from the release's " .. M.File .. "." })
    return
  elseif info.wifi == 9 then
    dhcp(info, add, "the Wi-Fi is connected")
    return
  end

  local wanted
  for _, n in ipairs(heard) do
    if n.wanted and (not wanted or n.level > wanted.level) then wanted = n end
  end
  if wanted and info.refused > 0 then
    if wanted.security == 4 then
      say("bad", "your network takes WPA3 only, which this cannot do", "the router: WPA3 only",
        { "Set the router's security to WPA2, or to WPA2 and WPA3 (\"transitional\")." })
    elseif wanted.security == 5 then
      say("bad", "your network wants a user name as well as a password (802.1X, as at a university)",
        "it needs a user name", { "Use another network: a phone's hotspot, say." })
    elseif wanted.security <= 1 then
      say("bad", wanted.security == 0 and "your network has no password, and the file gives one"
        or "your network uses WEP, which is too old", "its security does not fit",
        { wanted.security == 0 and "In place of the psk= line: key_mgmt=NONE" or "Set the router to WPA2." })
    else
      say("bad", ("your network is there, but refused the password (%d times)"):format(info.refused), "wrong password?",
        { "Type it again in " .. M.File .. ": capitals count, and 0 is not O." })
    end
  elseif wanted and wanted.level < M.WeakLevel then
    say("check", ("your network is there, but weak here (%d dBm)"):format(wanted.level), "a weak signal",
      { "Nearer to the router, or out of a metal case." })
  elseif wanted then
    say(facts.seconds > M.JoinSeconds and "bad" or "check", "your network is there, and not joined yet", "joining...",
      facts.seconds > M.JoinSeconds and { "Does the country in " .. M.File .. " fit where you are?", "Restart the router." } or nil)
  elseif #heard > 0 then
    local want, near = nearly(file and file.names or {}, heard)
    local names, count = strongest(heard, 5)
    if near then
      say("bad", "a network with nearly the name in the file was heard: capitals and spaces count", "the name differs a little",
        { "Write it in " .. M.File .. " exactly as the report on the SD card shows it." },
        ("the file says \"%s\", but the network heard is \"%s\""):format(want, near))
    else
      local fix = { "Is its name right in " .. M.File .. "? Capitals and spaces count." }
      if facts.board and facts.board.wifi and not facts.board.fast_wifi then
        fix[#fix + 1] = "This Pi's Wi-Fi hears 2.4 GHz networks only: turn that on in the router."
      end
      fix[#fix + 1] = "A hidden network needs one more line: scan_ssid=1"
      say(facts.seconds > M.JoinSeconds and "bad" or "check",
        ("your network is not among the %d heard here"):format(count), "network not found", fix,
        ("\"%s\" is not among those heard: %s"):format(table.concat(file and file.names or {}, "\", \""),
          table.concat(names, ", ")))
    end
  elseif facts.seconds > M.JoinSeconds then
    say("bad", "no Wi-Fi network at all is heard", "no network heard",
      { "Does the country in " .. M.File .. " fit where you are?", "A metal case keeps Wi-Fi out." })
  else
    say("check", "looking for your network", "looking...")
  end
end

function M.network(facts)
  local list = {}
  local function add(f) list[#list + 1] = f end
  local cfg, info = facts.cfg, facts.info
  local n = cfg.network
  local wlan = n.type == "wlan"
  if not n.enabled then
    add { id = "network", level = "info", area = "Network", text = "off (network.enabled = false in minidexed.lua)" }
    return list
  end
  local board = facts.board
  if board and wlan and board.wifi == false then
    add { id = "network", level = "bad", area = "Wi-Fi", text = "this Pi has no Wi-Fi", short = "this Pi has none",
      fix = { board.ethernet and "Use a cable: network.type = \"ethernet\" in minidexed.lua."
              or "network.enabled = false in minidexed.lua." } }
    return list
  elseif board and not wlan and board.ethernet == false then
    add { id = "network", level = "bad", area = "Network", text = "this Pi has no network socket", short = "no network socket",
      fix = { board.wifi and "network.type = \"wlan\" in minidexed.lua." or "network.enabled = false in minidexed.lua." } }
    return list
  end
  local file = wlan and facts.file or nil
  if file and file.unset then
    add { id = "network", level = "check", area = "Wi-Fi", text = "not set up yet", short = "not set up yet",
      fix = { "Put your network's name, its password and your country in " .. M.File .. " on the SD card. No Wi-Fi "
              .. "wanted: network.enabled = false in minidexed.lua." } }
    return list
  end
  if facts.up then
    add { id = "network", level = "ok", area = wlan and "Wi-Fi" or "Network",
      text = ("up: %s, %s.local (%s)"):format(facts.address or "?", facts.name or "?", services(cfg)),
      short = "up: " .. (facts.address or "?") }
    static(cfg, add)
    return list
  end
  for i, p in ipairs(file and file.problems or {}) do
    add { id = "wifi file " .. i, level = "bad", area = "Wi-Fi", text = p[1], fix = { p[2] },
          short = "see " .. M.File }
  end
  static(cfg, add)
  if facts.started == false then
    add { id = "network", level = "bad", area = wlan and "Wi-Fi" or "Network", short = "did not start",
      text = wlan and "the Wi-Fi chip did not start" or "the network did not start",
      fix = wlan and { "Are the files in firmware/ on the SD card? Copy them again from the release's.",
                       "No Wi-Fi on this Pi: network.type = \"ethernet\"." } or nil }
  elseif not info then
    add { id = "network", level = "info", area = "Network", text = "not started yet" }
  elseif wlan then
    wireless(facts, add)
  elseif info.link ~= 1 then
    add { id = "network", level = facts.seconds > 5 and "bad" or "check", area = "Network", short = "no cable?",
      text = "the cable has no link", fix = { "Is it in at both ends, and is the router or switch on? Its lamps should be lit.",
        "For Wi-Fi: network.type = \"wlan\" in minidexed.lua." } }
  else
    dhcp(info, add, "the cable is in")
  end
  return list
end

return M
