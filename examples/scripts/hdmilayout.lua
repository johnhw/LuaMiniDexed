-- hdmilayout.lua: the HDMI screen laid out as panels (panels.lua), after
-- notes/hdmi-layout/pilayout-wide.txt. The default dashboard
-- (screen.dashboard): copy it and rearrange it to make your own.
--
--   Audio | OSC/MIDI | title         | Stats | Network
--         |          | Configuration |----------------
--   Synth | Lua console              | Menu
--   Keyboard (the 88 keys, every TG's notes: panels.keys)
--   System log
--
-- The Lua console panel is the screen's console (F12 on a PC keyboard).
-- Each part below is a table in Layout: change sizes and weights there, or
-- move a panel to another split. The panels' sources are the functions
-- above it. The keyboard and the title have sizes; the rest share the
-- screen by weight, at any size or margins. Each panel has a role, which
-- the theme (the setting screen.theme) colours. Times are in ms. Unloaded, the layout before it is
-- back (the setting's, screen.panes) and the palette's own colours. If the
-- panels cannot be shown (too many for the screen), loading it fails with
-- why (the menu's Problems).

local P = require "panels"     -- (P: short, as it is on nearly every line)
local config = require "config"
local card = require "card"
local record = require "record"
local hooks = require "hooks"
local sched = require "sched"
local synth = require "synth"
local midi = require "midi"
local fx = require "fx"
local net = require "net"
local osc = require "osc"
local cpuguard = require "cpuguard"
local performance = require "performance"
local tempo = require "tempo"
local channels = require "channels"
local hardware = require "hardware"
local storage = require "storage"
local ui = require "ui"
local gamepad = require "gamepad"
local util = require "util"
local mutesolo = require "mutesolo"

---------------------------------------------------------------------------
-- Sources

local function setting(path) return function() return config.get(path) end end
local function on_off(v) return v and "on" or "off" end
local function yes_no(path) return function() return on_off(config.get(path)) end end
-- A setting, or "off" while the setting switch is off
local function when(switch, path)
  return function() return config.get(switch) and config.get(path) or "off" end
end

local function device(name) return function() return config.get("sound.device") == name end end
local function hdmi_sound()
  return config.get("sound.device") == "hdmi" or config.get("sound.also_hdmi") == true
end
local function effect(name)
  return function() return fx.get(name, "enabled") == 1 end
end

-- PC keyboard reports (they play without MIDI's hooks) that differ from the
-- keyboard's last: some send the same one twice a second with nothing pressed
local keys = 0
local last_report = {}          -- [device] = its last one's bytes, { n = how many }
hooks.on("keys", function(report, n, device)
  local last = last_report[device]
  if not last then last = { n = 0 } last_report[device] = last end
  local same = last.n == n
  for i = 1, n do
    if last[i] ~= report[i - 1] then last[i], same = report[i - 1], false end
  end
  last.n = n
  if not same then keys = keys + 1 end
end, { order = -100 })

local function voices()
  local n = 0
  for tg = 1, synth.tg_count() do n = n + synth.voice_count(tg) end
  return n
end

-- The audio's load: the longest chunk in the CPU guard's last second, as a
-- share of a chunk's time (blank while the guard is off: engine.cpu_guard)
local function load()
  local us = cpuguard.longest_us
  if not us then return nil end
  local _, chunk = config.audio_chunk(config.current)
  return math.floor(us * 100 / chunk + 0.5)
end

local function ip()
  local _, _, up, address = net.status()
  return up and address or "-"
end
local function service(path)
  return function() local _, _, up = net.status() return up and config.get(path) == true end
end
local function clients(name) return function() return net.clients(name) > 0 end end

-- The square of a thing that is there; in use, the panel's active colour (green)
local Connected = P.named("connected", 214)     -- (orange)

-- Recording (record.lua). At the foot of the Audio panel: a square lit while
-- it records, the mode and how much is held of the most it can hold; then a
-- bar of that, or of a save as it is written, saying which. The file is in
-- the Configuration panel. What each state shows: { the bar's text, its
-- colour } (a colour is a state's in any theme). record.status is asked once
-- for them all, 5 times a second
local States = {
  off       = { "off", 243 },
  idle      = { "ready", "bright_green" },
  recording = { "recording", "bright_red" },
  full      = { "memory full", "bright_yellow" },
  held      = { "not saved", "bright_yellow" },
  saving    = { "SAVING", "bright_cyan" },
  saved     = { "saved", "bright_green" },
}
local rec, rec_at               -- the status, and when it was asked for (us)
local function recording()
  local now = sched.now()
  if not rec or now - rec_at >= 200000 then rec, rec_at = record.status(), now end
  return rec
end
local function rec_colour() return (States[recording().state] or States.idle)[2] end
local function clock(sec) return ("%d:%02d"):format(math.floor(sec / 60), math.floor(sec) % 60) end
-- "0:12/10:00", or a loop's that goes round: "last 10:00"
local function rec_time()
  local r = recording()
  if r.state == "off" then return "" end
  if r.max_seconds == 0 then return ("%13s"):format(clock(r.seconds)) end       -- (as long as the card has room)
  local most = clock(r.max_seconds)
  if r.mode == "loop" and r.recorded > r.seconds + 1 then return ("%13s"):format("last " .. most) end
  return ("%13s"):format(clock(r.seconds) .. "/" .. most)
end
local function rec_part()       -- 0-1: the save written, or the memory used
  local r = recording()
  local s = r.saving
  if s then return s.preparing or s.total > 0 and s.done / s.total or 0 end
  return r.max_seconds > 0 and r.seconds / r.max_seconds or 0
end
local function rec_text(part)
  local r = recording()
  local text = (States[r.state] or States.idle)[1]
  if r.saving then
    return ("%s %d%%"):format(r.saving.preparing and "preparing" or text, math.floor(part * 100))
  end
  return text
end
-- The file being written, else the next one: "tiger/acre-ruby/0001.wav" (its
-- path without the volume and the folder they are all in)
local function rec_file()
  local r = recording()
  if r.state == "off" then return "off" end
  local f = r.writing or r.saving and r.saving.file or r.next_file
  return f and f:gsub("^%w+:/", ""):gsub("^" .. record.Root .. "/", "")
    or card.locked() and "nowhere: no USB drive" or "-"
end

local Load = { { 60, "bright_green" }, { 85, "bright_yellow" }, { 1e9, "bright_red" } }
local Heat = { { 65, "bright_green" }, { 75, "bright_yellow" }, { 1e9, "bright_red" } }
local Missed = { { 0, "bright_green" }, { 1e9, "bright_red" } }    -- (any at all: red)

---------------------------------------------------------------------------
-- The MIDI and OSC logs: the newest Keep messages kept in a ring as they
-- come (MIDI's bytes, OSC's address and first arguments, made into text
-- only when shown: nothing made per message), and printed a few times a
-- second, so a flood costs little. A control's changes (a CC, bend or
-- aftertouch; an OSC address with the same arguments but its value) come
-- one after another in place, on one line, while nothing else comes
-- between (the line's key: panel:print).

local Keep = 24

local function ring()
  return { a = {}, b = {}, c = {}, d = {}, count = 0, next = 1, dropped = 0 }
end
local function push(r, a, b, c, d)
  local i = r.next
  r.a[i], r.b[i], r.c[i], r.d[i] = a, b, c, d
  r.next = i % Keep + 1
  if r.count < Keep then r.count = r.count + 1 else r.dropped = r.dropped + 1 end
end
local midi_log, osc_log = ring(), ring()

local Names = { "C ", "C#", "D ", "D#", "E ", "F ", "F#", "G ", "G#", "A ", "A#", "B " }
local function note(n) return Names[n % 12 + 1] .. (math.floor(n / 12) - 1) end

hooks.on("midi.after", function(dev, data, n)
  local status = data[0]
  if status > 0xF0 or not P.enabled("midi") then return end     -- (switched off: no work)
  push(midi_log, status, n > 1 and data[1] or 0, n > 2 and data[2] or 0, n)
end, { order = 100 })

-- A MIDI message as a line of the log, its colour, and its key (a
-- control's: its changes on one line). The logs' colours are the layout's
-- own: a theme does not change them
local function midi_line(status, d1, d2, n)
  local kind, ch = status - status % 16, status % 16 + 1
  if status == 0xF0 then return ("SysX     %d bytes"):format(n), "bright_magenta"
  elseif kind == 0x90 and d2 > 0 then
    return ("NtOn %2d  %-4s %3d"):format(ch, note(d1), d2), "bright_green"
  elseif kind == 0x80 or kind == 0x90 then return ("NtOf %2d  %-4s"):format(ch, note(d1)), 214
  elseif kind == 0xB0 then return ("CC%-3d%2d  %d"):format(d1, ch, d2), "white", status * 256 + d1
  elseif kind == 0xE0 then return ("Bend %2d  %+d"):format(ch, d1 + d2 * 128 - 8192), 75, status
  elseif kind == 0xC0 then return ("Prog %2d  %d"):format(ch, d1 + 1), "bright_cyan"
  elseif kind == 0xD0 then return ("ChAT %2d  %d"):format(ch, d1), "cyan", status
  end
  return ("PoAT %2d  %-4s %3d"):format(ch, note(d1), d2), "cyan", status * 256 + d1  -- (0xA0)
end

local function osc_value(v)
  if type(v) == "table" then v = v.v end
  if v == nil then return "" end
  return type(v) == "number" and ("%g"):format(v) or tostring(v)
end
hooks.on("osc.message", function(address, args)
  if not P.enabled("osc") then return end
  push(osc_log, address, args[1], args[2], args[3])
end, { order = 100 })
-- An OSC message's line, colour and key: its address and arguments but
-- the last (the value: "/tg/1/cutoff", "/midi/cc 1 74")
local function osc_line(address, a, b, c)
  local key = c ~= nil and ("%s %s %s"):format(address, osc_value(a), osc_value(b))
              or b ~= nil and ("%s %s"):format(address, osc_value(a)) or address
  return ("%-16s %s %s %s"):format(address, osc_value(a), osc_value(b), osc_value(c)),
         "bright_white", key
end

-- A log's ring printed to its panel (if shown and on), oldest first
local function flush(name, r, line)
  local panel = P.get(name)
  if panel and P.enabled(name) then
    if r.dropped > 0 then panel:print(("(%d more)"):format(r.dropped), panel.label) end
    local i = (r.next - r.count - 1) % Keep + 1
    for _ = 1, r.count do
      panel:print(line(r.a[i], r.b[i], r.c[i], r.d[i]))     -- (text, colour, key)
      i = i % Keep + 1
    end
  end
  r.count, r.dropped = 0, 0
end

---------------------------------------------------------------------------
-- The layout. The weights are the cells each part has on a 1080p screen
-- (184 x 56 within the margins); another takes them in proportion (and
-- some widgets are then cut off)

local Audio = { weight = 30, name = "audio", title = "Audio", role = "audio", widgets = {
  P.channels(function(ch) return midi.counts.channel[ch] end, { heading = { "MIDI", "Channels" } }),
  P.gap(),
  P.indicators({ { "USB", function() return midi.device_count("umidi") end },
                 { "UART", function() return midi.device_count("ttyS") end },
                 { "BLE", function() return midi.device_count("ble") end },
                 { "KBD", function() return keys end } }),
  P.indicators({ { "SysEx", function() return midi.counts.sysex end } }),
  P.gap(),
  P.vu("L", P.output(1)),
  P.gap(),
  P.vu("R", P.output(2)),
  P.gap(),
  -- (-1: the output muted: a box that is silent looks like a fault)
  P.bar("Master volume", function() return synth.muted() and -1 or synth.master_volume() end, { min = 0, max = 127,
    format = function(v) return v < 0 and "MUTED" or ("%d"):format(v) end,
    fg_fn = function() return synth.muted() and "bright_red" or nil end }),
  P.gap(),
  P.indicators({ { "I2S", device("i2s") }, { "HDMI", hdmi_sound }, { "Phones", device("pwm") } },
               { columns = 3, column_width = 9 }),
  P.gap(),
  P.indicators({ { "Reverb", effect("reverb") }, { "Chorus", effect("chorus") },
                 { "Delay", effect("delay") }, { "EQ", effect("eq") },
                 { "Comp.", effect("compressor") }, { "Stereo", effect("stereo") } },
               { columns = 3, column_width = 9 }),
  P.gap(),
  P.row(P.indicators({ { "Rec", function() return recording().state == "recording" end } },
                     { on = "bright_red", every = 100 }),
        P.value("", function()
          local mode = recording().mode
          return mode == "loop" and "Loop ∞" or mode == "once" and "Once" or "Off"
        end, { label_width = 0, width = 8 }),
        P.value("", rec_time, { label_width = 0, width = 13 })),
  P.bar("", rec_part, { inline = true, format = rec_text, fg_fn = rec_colour, every = 100 }),
} }

local Messages = { weight = 30, rows = {
  { name = "osc", title = "OSC", align = "left", role = "messages",
    widgets = { P.log { heading = "Path             Values" } } },
  { name = "midi", title = "MIDI", align = "left", role = "messages",
    widgets = { P.log { heading = "Event Ch Val  Velocity" } } },
} }

-- The synth: the performance, the tempo, the TGs in use (with a MIDI
-- channel) of all, and a row a TG (its MIDI channel, voice, volume, pan
-- and the notes it sounds); more TGs than fit are shown a page at a time,
-- paged by hand with Ctrl+Page Up and Down (panels.page), their rows shown
-- at the right of the headings; a TG sounding no notes in grey
local function pan(v)           -- (0 left, 64 centre, 127 right)
  if v == 64 then return "C" end
  return (v < 64 and "L%d" or "R%d"):format(math.abs(v - 64))
end
local function tg_setting(path) return function(tg) return synth.get(tg, path) end end
-- (synth.channel: quicker than synth.get(tg, "channel"), and no garbage:
-- it counts over 64 TGs)
local function in_use()
  local n = 0
  for tg = 1, synth.tg_count() do
    if synth.channel(tg) ~= channels.Disabled then n = n + 1 end
  end
  return n
end
local Sounding = { { 0, 240 }, { 1e9, "bright_green" } }
local Idle = P.named("idle", 243)        -- a TG's row while it sounds no notes (a grey)
local Synth = { weight = 46, name = "synth", title = "Synth", align = "left", role = "synth",
                widgets = {
  P.value("Performance", function() return performance.name() end,
          { label_width = 12, every = 500 }),
  P.row(P.value("Tempo", function() return tempo.bpm() end,
                { label_width = 12, width = 22, every = 500, format = "%.0f bpm" }),
        P.value("TGs", in_use, { every = 500, format = function(n)
          return ("%d/%d"):format(n, synth.tg_count())
        end })),
  P.gap(),
  P.table({
    { heading = "TG", fn = function(tg) return tg end, width = 2, align = "right" },
    { heading = "", fn = function(tg) return (select(2, mutesolo.mark(tg))) or "" end, width = 1 },     -- (M: not heard, S: soloed)
    { heading = "Ch", fn = synth.channel, format = channels.name, width = 4, align = "right" },
    { heading = "Voice", fn = synth.voice_name, width = 10 },
    { heading = "Vol", fn = tg_setting("volume"), width = 3, align = "right" },
    { heading = "Pan", fn = tg_setting("pan"), format = pan, width = 3, align = "right" },
    { heading = "Notes", fn = function(tg) return (synth.voice_count(tg)) end, width = 5,
      align = "right", colours = Sounding },
  }, { count = synth.tg_count, range = "%d-%d/%d",
       row_fg = function(tg) if synth.voice_count(tg) == 0 then return Idle end end }),
} }

-- The Lua console (screenconsole.lua: F12 on a PC keyboard), and what Lua
-- prints
local Lua = { weight = 70, name = "lua", title = "Lua console", align = "left", role = "console",
              widgets = { P.console() } }

-- The build, for the title's sides: the version ("V1.5") and its commit's date
-- ("24 Dec 26"), and the commit ("84ddea9c"); empty for a kernel built without git
local Months = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local function build()
  local ok, b = pcall(require, "buildinfo")
  if not ok then return "", "" end
  local y, m, d = b.date:match("^%d%d(%d%d)%-(%d%d)%-(%d%d)")
  local version = b.tag:gsub("^lua%-", "V")
  return y and ("%s %d %s %s"):format(version, d, Months[tonumber(m)], y) or version, b.sha:sub(1, 8)
end
local version, commit = build()

-- The name in the Dreadlock letters (SD:/pictures/title.lua, 49 x 3), white
-- and grey tinted with the theme's title colours; the plain name if the
-- picture is not on the card
local Title = { size = 7, name = "title", border = "double", role = "title", widgets = {
  P.picture("SD:/pictures/title.lua", { align = "centre", recolour = {
    [15] = P.named("title", "bright_red"), [7] = P.named("title_shade", "red") } })
  or P.label("LuaMiniDexed", { fg = P.named("title", "bright_red"), align = "centre" }),
  P.label({ version, "F1 for help", commit }, { fg = P.named("hint", 244), align = "centre" }),    -- (a muted grey)
  P.label("FM Synthesis", { fg = P.named("subtitle", 32), align = "centre" }),
} }

local Menu = { weight = 26, name = "menu", title = "Menu", align = "left", role = "menu",
               widgets = { P.menu() } }

-- The heart: lit for HeartMs at each beat, so the screen shows it is
-- alive, and a cue in time: on the beat while the transport runs, else
-- at the tempo set (tempo.bpm)
local HeartMs = 100
local function heart()
  local phase
  if tempo.running() then phase = tempo.beat() % 1
  else phase = sched.now() / 60e6 * tempo.bpm() % 1 end    -- (sched.now: us)
  return phase * tempo.ms(1) < HeartMs
end

-- Whether a device is there: true from fn(arg), hardware.lua's
local function found(fn, arg) return function() return (fn(arg)) == true end end

-- A value in the stats' columns, read every ms
local StatLabel = 8             -- the stats' labels' columns
local function stat(label, fn, every, o)
  o = o or {}
  o.label_width, o.every = StatLabel, every
  return P.value(label, fn, o)
end

-- A USB drive: lit while mounted (storage.lua; a drive that cannot be
-- mounted is not lit, and the log says why)
local function disk() return storage.mounted("USB:") == true end

-- The SD card: whether anything may write to it (boot.mode)
local CardModes = { normal = "open", readonly = "read-only", iron = "iron" }
local function card_mode() return CardModes[card.mode()] or card.mode() end
local function card_colour() return card.locked() and P.named("connected", 214) or nil end

local function heap_mb() return util.heap_kb() / 1024 end
local Stats = { weight = 38, name = "stats", title = "Stats", align = "left", role = "status",
                widgets = {
  P.row(stat("Voices", voices),
        stat("Lua", function() return ("%d KB"):format(collectgarbage("count")) end, 1000)),
  P.row(stat("CPU", load, 1000, { format = "%d%%", colours = Load }),
        stat("Clock", cpuguard.clock, 5000, { format = "%d MHz" })),
  P.row(stat("Temp", cpuguard.temperature, 2000, { format = "%dC", colours = Heat }),
        stat("Heap", heap_mb, 2000, { format = "%d MB" })),
  P.row(stat("Rate", function() return config.get("sound.sample_rate") / 1000 end, 2000,
             { format = "%g kHz" }),
        stat("Chunk", function() local _, us = config.audio_chunk(config.current)
                                 return ("%.1f ms"):format(us / 1000) end, 2000)),
  P.row(stat("Over", setting("engine.oversampling"), 2000, { format = "%dx" }),     -- (oversampling)
        stat("SD", card_mode, 2000, { fg_fn = card_colour })),
  P.row(stat("Missed", synth.underruns, 500, { colours = Missed }),
        P.indicators({ { "Heart", heart } }, { label_width = StatLabel, char = "♥" })),
  P.gap(),
  -- the devices: orange when there (hardware.lua: an encoder once used; the
  -- display and DAC if they answer on I2C; USB MIDI, a keyboard, a game
  -- controller plugged in; a drive mounted), green while in use (a turn, a
  -- message, a key, a button or stick, a recording being written; the
  -- display and the DAC do not say), in the stats' columns
  P.indicators({ { "Rotary1", found(hardware.encoder, 1), function() return ui.encoder_count(1) end },
                 { "Rotary2", found(hardware.encoder, 2), function() return ui.encoder_count(2) end },
                 { "LCD", found(hardware.display) }, { "DAC", found(hardware.dac) },
                 { "MIDI", found(hardware.usb, "midi"), function() return midi.device_count("umidi") end },
                 { "Keybd", found(hardware.usb, "keyboard"), function() return keys end },
                 { "Game", found(hardware.usb, "gamepad"), gamepad.activity },
                 { "Disk", disk, function() return storage.writing("USB:") end } },
               { columns = 2, column_width = 17, label_width = StatLabel, on = Connected,
                 every = 100, there_every = 500 }),
} }

-- A value in the network's column, read every ms
local function net_value(label, fn, every, fg)
  return P.value(label, fn, { label_width = 6, every = every, fg = fg })
end
local Network = { weight = 30, name = "network", title = "Network", align = "left",
                  role = "network", widgets = {
  net_value("Type", setting("network.type"), 2000),
  net_value("SSID", function() return net.ssid() or net.wifi_unset and "not set up" or "-" end, 2000),
  net_value("Name", function() return net.name() end, 2000),
  net_value("IP", ip, 1000, P.named("highlight", 208)),
  -- the services: orange when on, green while someone is connected (OSC: as
  -- messages come)
  P.indicators({ { "Telnet", service("network.telnet"), clients("telnet") },
                 { "FTP", service("network.ftp"), clients("ftp") },
                 { "OSC", service("network.osc"), function() return osc.counts.messages end },
                 { "RTP", service("network.rtp_midi"), clients("rtp") } },
               { columns = 2, column_width = 10, on = Connected, every = 100, there_every = 500 }),
} }

-- Configuration: settings that seldom change, read every few seconds
local function conf(label, fn) return P.value(label, fn, { label_width = 14, every = 3000 }) end
local Configuration = { name = "configuration", title = "Configuration", align = "left",
                        role = "settings", widgets = {
  P.row(conf("Engine", setting("engine.type")),
        conf("Sound device", setting("sound.device"))),
  P.row(conf("Tone gens", function() return synth.tg_count() end),
        conf("Sample rate", setting("sound.sample_rate"))),
  P.row(conf("Polyphony", setting("engine.polyphony")),
        conf("Also HDMI", yes_no("sound.also_hdmi"))),
  P.row(conf("CPU guard", yes_no("engine.cpu_guard")),
        conf("Start volume", setting("sound.master_volume"))),
  P.gap(),
  P.row(conf("MIDI baud", setting("midi.baud_rate")),
        conf("Network", when("network.enabled", "network.type"))),
  P.row(conf("Program chg.", yes_no("midi.program_change")),
        conf("DHCP", yes_no("network.dhcp"))),
  P.row(conf("Thru routes", function() local t = config.get("midi.thru") return t and #t or 0 end),
        conf("OSC port", when("network.osc", "network.osc_port"))),
  P.row(conf("Knob Pickup", yes_no("midi.learn_pickup")),
        conf("UDP MIDI", when("network.udp_midi", "network.udp_midi_port"))),
  P.gap(),
  -- the next recording's file (the one being saved, while it is)
  P.value("Recording", rec_file, { label_width = 14, every = 250, fg_fn = function()
    return recording().saving and rec_colour() or nil
  end }),
} }

local Keyboard = { size = 5, name = "keyboard", title = "Keyboard", align = "left", role = "audio",
                   widgets = { P.keys { rows = 3 } } }

local Log = { weight = 12, name = "log", title = "System log", align = "left", role = "log",
              widgets = { P.log { level = "notice" } } }

local Layout = { rows = {
  { weight = 39, cols = {
    { weight = 116, rows = {
      { weight = 23, cols = { Audio, Messages, { weight = 56, rows = { Title, Configuration } } } },
      { weight = 16, cols = { Synth, Lua } },
    } },
    { weight = 68, rows = {
      { weight = 13, cols = { Stats, Network } },
      Menu,
    } },
  } },
  Keyboard,
  Log,
} }

local ok, err = P.show(Layout)
if not ok then error(err, 0) end
sched.every(100, function()
  flush("midi", midi_log, midi_line)
  flush("osc", osc_log, osc_line)
end)
print("hdmilayout: the panels are on the screen")
