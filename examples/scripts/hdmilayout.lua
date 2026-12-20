-- hdmilayout.lua: the HDMI screen laid out as panels (panels.lua), after
-- notes/hdmi-layout/pilayout-wide.txt. A prototype, to be rearranged.
--
--   Audio | OSC/MIDI | title         | Stats | Network
--         |          | Configuration |----------------
--   Lua console                      | Menu
--   Keyboard (the 88 keys, every TG's notes: panels.keys)
--   System log
--
-- The Lua console panel is the screen's console (F12 on a PC keyboard).
-- Each part below is a table in Layout: change sizes and weights there, or
-- move a panel to another split. The panels' sources are the functions
-- above it. The sizes are for a 1080p screen; a smaller one takes them in
-- proportion. Unloaded, the screen goes back to the setting's layout
-- (screen.panes) and the palette's own colours.

local P = require "panels"
local screen = require "screen"
local config = require "config"
local hooks = require "hooks"
local sched = require "sched"
local synth = require "synth"
local midi = require "midi"
local fx = require "fx"
local net = require "net"
local osc = require "osc"
local cpuguard = require "cpuguard"

-- The colours: a theme of lua/themes.lua by name (plain, midnight, neon,
-- ember, or one of your own; "default" is its default)
P.set_theme("default")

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
  return function() local v = fx.get(name, "enabled") return v == true or v == 1 end
end

local keys = 0                  -- PC keyboard reports (they play without MIDI's hooks)
hooks.on("keys", function() keys = keys + 1 end, { order = -100 })

local function voices()
  local n = 0
  for tg = 1, synth.tg_count() do n = n + synth.voice_count(tg) end
  return n
end

-- A field of the CPU guard's readings (cpuguard.state())
local function reading(field) return function() return cpuguard.state()[field] end end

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

local Load = { { 60, "bright_green" }, { 85, "bright_yellow" }, { 1e9, "bright_red" } }
local Heat = { { 65, "bright_green" }, { 75, "bright_yellow" }, { 1e9, "bright_red" } }
local Missed = { { 0, "bright_green" }, { 1e9, "bright_red" } }    -- (any at all: red)

---------------------------------------------------------------------------
-- The MIDI and OSC logs: the newest Keep messages kept in a ring as they
-- come (MIDI's bytes, made into text only when shown: nothing made per
-- message), and printed a few times a second, so a flood costs little.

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

-- A MIDI message as a line of the log, and its colour
local function midi_line(status, d1, d2, n)
  local kind, ch = status - status % 16, status % 16 + 1
  if status == 0xF0 then return ("SysX     %d bytes"):format(n), "bright_magenta"
  elseif kind == 0x90 and d2 > 0 then
    return ("NtOn %2d  %-4s %3d"):format(ch, note(d1), d2), "bright_green"
  elseif kind == 0x80 or kind == 0x90 then return ("NtOf %2d  %-4s"):format(ch, note(d1)), 214
  elseif kind == 0xB0 then return ("CC%-3d%2d  %d"):format(d1, ch, d2), "white"
  elseif kind == 0xE0 then return ("Bend %2d  %+d"):format(ch, d1 + d2 * 128 - 8192), 75
  elseif kind == 0xC0 then return ("Prog %2d  %d"):format(ch, d1 + 1), "bright_cyan"
  elseif kind == 0xD0 then return ("ChAT %2d  %d"):format(ch, d1), "cyan"
  end
  return ("PoAT %2d  %-4s %3d"):format(ch, note(d1), d2), "cyan"        -- (0xA0)
end

local function osc_value(v)
  if type(v) == "table" then v = v.v end
  if v == nil then return "" end
  return type(v) == "number" and ("%g"):format(v) or tostring(v)
end
hooks.on("osc.message", function(address, args)
  if not P.enabled("osc") then return end
  push(osc_log, ("%-16s %s %s %s"):format(address, osc_value(args[1]), osc_value(args[2]),
                                          osc_value(args[3])), "bright_white")
end, { order = 100 })
local function osc_line(text, fg) return text, fg end

-- A log's ring printed to its panel (if shown and on), oldest first
local function flush(name, r, line)
  local panel = P.get(name)
  if panel and P.enabled(name) then
    if r.dropped > 0 then panel:print(("(%d more)"):format(r.dropped), panel.label) end
    local i = (r.next - r.count - 1) % Keep + 1
    for _ = 1, r.count do
      panel:print(line(r.a[i], r.b[i], r.c[i], r.d[i]))
      i = i % Keep + 1
    end
  end
  r.count, r.dropped = 0, 0
end

---------------------------------------------------------------------------
-- The layout. Its sizes in cells, for a 1080p screen (184 x 56 within the
-- margins); a smaller screen takes them in proportion (and some widgets
-- are then cut off)

local _, _, Width, Height = screen.area()
local function across(n) return math.max(3, math.floor(n * math.min(1, Width / 184))) end
local function down(n) return math.max(3, math.floor(n * math.min(1, Height / 56))) end

local Audio = { size = across(30), name = "audio", title = "Audio", widgets = {
  P.channels(function(ch) return midi.counts.channel[ch] end, { heading = { "MIDI", "Channels" } }),
  P.gap(),
  P.indicators({ { "USB", function() return midi.device_count("umidi") end },
                 { "UART", function() return midi.device_count("ttyS") end },
                 { "KBD", function() return keys end } }, { heading = "Inputs" }),
  P.indicators({ { "SysEx", function() return midi.counts.sysex end } }, { heading = "Received" }),
  P.gap(),
  P.vu("L", P.output(1)),
  P.gap(),
  P.vu("R", P.output(2)),
  P.gap(),
  P.bar("Master volume", function() return synth.master_volume() end, { min = 0, max = 127 }),
  P.gap(),
  P.indicators({ { "I2S", device("i2s") }, { "HDMI", hdmi_sound }, { "Phones", device("pwm") } },
               { columns = 3, width = 9 }),
  P.gap(),
  P.indicators({ { "Reverb", effect("reverb") }, { "Chorus", effect("chorus") },
                 { "Delay", effect("delay") }, { "EQ", effect("eq") },
                 { "Comp.", effect("compressor") }, { "Stereo", effect("stereo") } },
               { columns = 3, width = 9 }),
} }

local Messages = { size = across(30), rows = {
  { name = "osc", title = "OSC", align = "left",
    widgets = { P.log { heading = "Path             Values" } } },
  { name = "midi", title = "MIDI", align = "left",
    widgets = { P.log { heading = "Event Ch Val  Velocity" } } },
} }

-- The Lua console (screenconsole.lua: F12 on a PC keyboard), and what Lua
-- prints
local Lua = { name = "lua", title = "Lua console", align = "left", widgets = { P.console() } }

-- The name in the Dreadlock letters (SD:/pictures/title.lua, 49 x 3), white
-- and grey tinted with the theme's title colours; the plain name if the
-- picture is not on the card
local function name()
  local ok, w = pcall(P.picture, "SD:/pictures/title.lua", { align = "centre", colours = {
    [15] = P.role("title", "bright_red"), [7] = P.role("title_shade", "red") } })
  if ok then return w end
  return P.label("LuaMiniDexed", { fg = P.role("title", "bright_red"), align = "centre" })
end

local Title = { size = down(7), name = "title", border = "double", widgets = {
  name(),
  P.gap(),
  P.label("FM Synthesis", { fg = P.role("subtitle", 32), align = "centre" }),
} }

local Menu = { name = "menu", title = "Menu", align = "left", widgets = { P.menu() } }

local function stat(label, fn, o)
  o.label_width = 8
  return P.value(label, fn, o)
end
local Stats = { name = "stats", title = "Stats", align = "left", widgets = {
  P.row(stat("TGs", function() return synth.tg_count() end, { every = 50 }),
        stat("Poly", reading("voices"), { every = 50 })),           -- (as the CPU guard caps it)
  P.row(stat("Voices", voices, {}),
        stat("Lua", function() return ("%d KB"):format(collectgarbage("count")) end,
             { every = 25 })),
  P.row(stat("CPU", load, { format = "%d%%", colours = Load, every = 25 }),
        stat("Clock", reading("clock"), { format = "%d MHz", every = 150 })),
  P.row(stat("Temp", reading("temperature"), { format = "%dC", colours = Heat, every = 50 }),
        stat("Heap", function() return ("%d MB"):format(cpuguard.state().heap / 1024) end,
             { every = 50 })),
  P.row(stat("Rate", function() return config.get("sound.sample_rate") / 1000 end,
             { format = "%g kHz", every = 50 }),
        stat("Chunk", function() local _, us = config.audio_chunk(config.current)
                                 return ("%.1f ms"):format(us / 1000) end, { every = 50 })),
  P.row(stat("Missed", reading("underruns"), { colours = Missed, every = 15 })),
} }

local Network = { size = across(30), name = "network", title = "Network", align = "left",
                  widgets = {
  P.value("Type", setting("network.type"), { label_width = 6, every = 50 }),
  P.value("Name", setting("network.hostname"), { label_width = 6, every = 50 }),
  P.value("IP", ip, { label_width = 6, every = 25, fg = P.role("highlight", 208) }),
  P.gap(),
  P.indicators({ { "Telnet", service("network.telnet") }, { "FTP", service("network.ftp") },
                 { "OSC", function() return osc.counts.messages end },
                 { "RTP", service("network.rtp_midi") } }, { columns = 2, width = 10 }),
} }

-- Configuration: settings that seldom change, read every few seconds
local function conf(label, fn) return P.value(label, fn, { label_width = 14, every = 100 }) end
local Configuration = { name = "configuration", title = "Configuration", align = "left", widgets = {
  P.row(conf("Engine", setting("engine.type")),
        conf("Sound device", setting("sound.device"))),
  P.row(conf("Tone gens", function() return synth.tg_count() end),
        conf("Sample rate", setting("sound.sample_rate"))),
  P.row(conf("Polyphony", setting("engine.polyphony")),
        conf("Also HDMI", yes_no("sound.also_hdmi"))),
  P.row(conf("CPU guard", yes_no("engine.cpu_guard")),
        conf("Volume", setting("sound.master_volume"))),
  P.gap(),
  P.row(conf("MIDI baud", setting("midi.baud_rate")),
        conf("Network", when("network.enabled", "network.type"))),
  P.row(conf("Program chg.", yes_no("midi.program_change")),
        conf("DHCP", yes_no("network.dhcp"))),
  P.row(conf("Thru routes", function() local t = config.get("midi.thru") return t and #t or 0 end),
        conf("OSC port", when("network.osc", "network.osc_port"))),
  P.row(conf("Learn pickup", yes_no("midi.learn_pickup")),
        conf("UDP MIDI", when("network.udp_midi", "network.udp_midi_port"))),
} }

local Keyboard = { size = down(5), name = "keyboard", title = "Keyboard", align = "left",
                   widgets = { P.keys { rows = 3 } } }

local Log = { size = down(12), name = "log", title = "System log", align = "left",
              widgets = { P.log { level = "notice" } } }

local Layout = { rows = {
  { cols = {
    { size = across(116), rows = {
      { size = down(23), cols = { Audio, Messages,
                                  { rows = { Title, Configuration } } } },   -- (the rest: the sizes, scaled, may not sum)
      Lua,
    } },
    { rows = {
      { size = down(12), cols = { Stats, Network } },
      Menu,
    } },
  } },
  Keyboard,
  Log,
} }

local ok, err = P.show(Layout)
if ok then
  sched.every(100, function()
    flush("midi", midi_log, midi_line)
    flush("osc", osc_log, osc_line)
  end)
  print("hdmilayout: the panels are on the screen")
else
  print("hdmilayout: " .. tostring(err))
end
