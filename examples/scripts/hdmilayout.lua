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
-- above it. Unloaded, the screen goes back to the setting's layout
-- (screen.panes) and the palette's own colours.
--
-- The colours are a theme, apart from this (lua/themes.lua): Use names it,
-- or the global HDMILAYOUT_THEME if a script sets it before this loads.

local P = require "panels"
local screen = require "screen"
local config = require "config"
local hooks = require "hooks"
local sched = require "sched"
local native = require "native"
local synth = require "synth"
local midi = require "midi"
local fx = require "fx"
local net = require "net"
local osc = require "osc"

-- The colour theme (themes.lua: plain, midnight, neon, ember, or one of
-- your own), before the widgets are made: they take its colours
local Use = rawget(_G, "HDMILAYOUT_THEME") or "ember"
P.theme(Use)

---------------------------------------------------------------------------
-- Sources

local function setting(path) return function() return config.get(path) end end
local function on_off(v) return v and "on" or "off" end
local function yes_no(path) return function() return on_off(config.get(path)) end end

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

-- The audio's load: the longest chunk lately, as a share of a chunk's time
local function cpu()
  local _, us = config.audio_chunk(config.current)
  return math.floor(native.md_audio_chunk_max(1) * 100 / us + 0.5)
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
-- The MIDI and OSC logs: the messages kept as they come, and printed a few
-- times a second (the newest Keep of them), so a flood costs little.

local Keep = 24
local pending = { midi = {}, osc = {} }
local dropped = { midi = 0, osc = 0 }
local function add(which, text, fg)
  local list = pending[which]
  if #list >= Keep then table.remove(list, 1); dropped[which] = dropped[which] + 1 end
  list[#list + 1] = { text, fg }
end

local Names = { "C ", "C#", "D ", "D#", "E ", "F ", "F#", "G ", "G#", "A ", "A#", "B " }
local function note(n) return Names[n % 12 + 1] .. (math.floor(n / 12) - 1) end

hooks.on("midi.after", function(dev, data, n)
  if not P.enabled("midi") then return end      -- (switched off: P.disable("midi"))
  local status = data[0]
  local kind, ch = status - status % 16, status % 16 + 1
  local d1, d2 = n > 1 and data[1] or 0, n > 2 and data[2] or 0
  if status == 0xF0 then add("midi", ("SysX     %d bytes"):format(n), "bright_magenta")
  elseif status >= 0xF0 then return
  elseif kind == 0x90 and d2 > 0 then add("midi", ("NtOn %2d  %-4s %3d"):format(ch, note(d1), d2), "bright_green")
  elseif kind == 0x80 or kind == 0x90 then add("midi", ("NtOf %2d  %-4s"):format(ch, note(d1)), 214)
  elseif kind == 0xB0 then add("midi", ("CC%-3d%2d  %d"):format(d1, ch, d2), "white")
  elseif kind == 0xE0 then add("midi", ("Bend %2d  %+d"):format(ch, d1 + d2 * 128 - 8192), 75)
  elseif kind == 0xC0 then add("midi", ("Prog %2d  %d"):format(ch, d1 + 1), "bright_cyan")
  elseif kind == 0xD0 then add("midi", ("ChAT %2d  %d"):format(ch, d1), "cyan")
  elseif kind == 0xA0 then add("midi", ("PoAT %2d  %-4s %3d"):format(ch, note(d1), d2), "cyan")
  end
end, { order = 100 })

hooks.on("osc.message", function(address, args)
  if not P.enabled("osc") then return end
  local values = {}
  for i = 1, math.min(#args, 3) do
    local v = args[i]
    if type(v) == "table" then v = v.v end
    values[i] = type(v) == "number" and ("%g"):format(v) or tostring(v)
  end
  add("osc", ("%-16s %s"):format(address, table.concat(values, " ")), "bright_white")
end, { order = 100 })

local function flush(which)
  local panel = P.get(which)
  if not panel or not P.enabled(which) then pending[which] = {} return end
  if dropped[which] > 0 then
    panel:print(("(%d more)"):format(dropped[which]), 243)
    dropped[which] = 0
  end
  for _, line in ipairs(pending[which]) do panel:print(line[1], line[2]) end
  pending[which] = {}
end

---------------------------------------------------------------------------
-- The layout

local Audio = { size = 30, name = "audio", title = "Audio", widgets = {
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
  P.indicators({ { "Reverb", effect("reverb") }, { "Chorus", effect("chorus") }, { "Delay", effect("delay") },
                 { "EQ", effect("eq") }, { "Comp.", effect("compressor") }, { "Stereo", effect("stereo") } },
               { columns = 3, width = 9 }),
} }

local Messages = { size = 30, rows = {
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
    [15] = P.colour("title", "bright_red"), [7] = P.colour("title_shade", "red") } })
  if ok then return w end
  return P.label("LuaMiniDexed", { fg = P.colour("title", "bright_red"), align = "centre" })
end

local Title = { size = 7, name = "title", border = "double", widgets = {
  name(),
  P.gap(),
  P.label("FM Synthesis", { fg = P.colour("subtitle", 32), align = "centre" }),
} }

local Menu = { name = "menu", title = "Menu", align = "left", widgets = { P.menu() } }

local Stats = { name = "stats", title = "Stats", align = "left", widgets = {
  P.row(P.value("TGs", function() return synth.tg_count() end, { label_width = 8, every = 50 }),
        P.value("Poly", function() return native.md_tg_voices(1) end, { label_width = 8, every = 50 })),
  P.row(P.value("Voices", voices, { label_width = 8 }),
        P.value("Lua", function() return ("%d KB"):format(collectgarbage("count")) end,
                { label_width = 8, every = 25 })),
  P.row(P.value("CPU", cpu, { label_width = 8, format = "%d%%", colours = Load }),
        P.value("Clock", function() return native.md_cpu_clock(0) end,       -- (1 ms: the firmware's)
                { label_width = 8, format = "%d MHz", every = 150 })),
  P.row(P.value("Temp", function() return native.md_cpu_temperature(0) end,
                { label_width = 8, format = "%dC", colours = Heat, every = 50 }),
        P.value("Heap", function() return ("%d MB"):format(native.md_heap_free() / 1024) end,
                { label_width = 8, every = 50 })),
  P.row(P.value("Rate", function() return config.get("sound.sample_rate") / 1000 end,
                { label_width = 8, format = "%g kHz", every = 50 }),
        P.value("Chunk", function() local _, us = config.audio_chunk(config.current)
                                    return ("%.1f ms"):format(us / 1000) end,
                { label_width = 8, every = 50 })),
  P.row(P.value("Missed", function() return native.md_audio_underruns(0) end,
                { label_width = 8, colours = Missed, every = 15 })),
} }

local Network = { size = 30, name = "network", title = "Network", align = "left", widgets = {
  P.value("Type", setting("network.type"), { label_width = 6, every = 50 }),
  P.value("Name", setting("network.hostname"), { label_width = 6, every = 50 }),
  P.value("IP", ip, { label_width = 6, every = 25, fg = 208 }),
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
  P.row(conf("Polyphony", function() return native.md_tg_voices(1) end),
        conf("Also HDMI", yes_no("sound.also_hdmi"))),
  P.row(conf("CPU guard", yes_no("engine.cpu_guard")),
        conf("Volume", setting("sound.master_volume"))),
  P.gap(),
  P.row(conf("MIDI baud", setting("midi.baud_rate")),
        conf("Network", function() return config.get("network.enabled") and config.get("network.type") or "off" end)),
  P.row(conf("Program chg.", yes_no("midi.program_change")),
        conf("DHCP", yes_no("network.dhcp"))),
  P.row(conf("Thru routes", function() local t = config.get("midi.thru") return t and #t or 0 end),
        conf("OSC port", function() return config.get("network.osc") and config.get("network.osc_port") or "off" end)),
  P.row(conf("Learn pickup", yes_no("midi.learn_pickup")),
        conf("UDP MIDI", function() return config.get("network.udp_midi") and config.get("network.udp_midi_port") or "off" end)),
} }

local Keyboard = { size = 5, name = "keyboard", title = "Keyboard", align = "left", widgets = {
  P.keys { rows = 3 },
} }

local Log = { size = 12, name = "log", title = "System log", align = "left",
              widgets = { P.log { level = "notice" } } }

local Layout = { rows = {
  { cols = {
    { size = 116, rows = {
      { size = 23, cols = { Audio, Messages, { size = 56, rows = { Title, Configuration } } } },
      Lua,
    } },
    { rows = {
      { size = 12, cols = { Stats, Network } },
      Menu,
    } },
  } },
  Keyboard,
  Log,
} }

assert(P.show(Layout))
sched.every(100, function() flush("midi") flush("osc") end)

print("hdmilayout: the panels are on the screen")

return {
  unload = function()
    P.stop()
    P.theme(nil)
    screen.reset()              -- (the palette's own colours, the setting's layout)
  end,
}
