-- console.lua: a command console on the debug UART, for testing and
-- development.
--
-- Commands are lines of text, read from the serial console (when the log goes
-- to ttyS1, as in QEMU) or from script files. Lines starting with "#" are
-- comments. "help" lists the commands. SD:/test/boot.cmd runs at boot if it
-- exists.
--
-- Commands are run in order; "wait" holds back the following commands
-- without blocking the main loop.
--
--   console.execute(line)     runs one command line now
--   console.add(name, fn, usage, description)   a command: fn(args, rest)
--                             returns nothing, or nil and an error message
--                             (console.Usage: "usage: NAME USAGE"). A
--                             script's goes with it (or when it fails), and
--                             the command it replaced is back
--   console.names()           the commands' names, sorted
--   console.eval(text, name, env, brief)   runs Lua code, interpreted (the
--                             watchdog can stop it): an expression's
--                             values, or a statement. Shaped as pcall's
--                             result: true and the values as text
--                             (inspect, tab-separated; nil if none), or
--                             false, the error and "incomplete" if the code
--                             only ended too soon (more lines may finish
--                             it). name: the chunk's (default "console");
--                             env: its globals (default the real ones);
--                             brief: an object (a task, a pane: a table with
--                             methods) as "table: 0x..." only, not all it holds
--   console.start()           queues SD:/test/boot.cmd (main.lua's boot)
--   console.poll()            reads the serial console, runs what is due
--                             (main.tick)
--   console.before_reset()    hands the commands not yet run to C++, for
--                             the next Lua state's console

local ffi = require "ffi"
local native = require "native"
local card = require "card"
local trace = require "trace"
local events = require "events"
local performance = require "performance"
local scripts = require "scripts"
local synth = require "synth"
local config = require "config"
local cpuguard = require "cpuguard"
local blackbox = require "blackbox"
local datafile = require "datafile"
local fault = require "fault"
local jobs = require "jobs"
local logging = require "logging"
local menu = require "menu"
local modmatrix = require "modmatrix"
local net = require "net"
local perffile = require "perffile"
local targets = require "targets"
local tempo = require "tempo"
local ui = require "ui"
local sched = require "sched"
local hooks = require "hooks"
local usbsound = require "usbsound"
local util = require "util"
-- Demo, smfplay and inspect are required where used: the boot does not load them.

local M = {}

M.ScriptDir = "SD:/test"        -- where command files and .syx files are, unless a path is given
M.DefaultMIDIDevice = "umidi1"  -- inject's device when none is named

local readbuf = ffi.new("uint8_t[256]")
local partial = ""              -- received text without a line end yet
local partial_from = 0          -- its console (md_con_source: 0 serial, 1 telnet)
local held = ""                 -- the other console's, kept while this one's read
local pending = {}              -- lines waiting to run
local depths = {}               -- [line] = how deep in run files it is (nil: typed)
local depth = 0                 -- the running command's
M.MaxDepth = 16                 -- run files in run files (one that runs itself stops)
M.MaxCount = 1000               -- menu EVENT COUNT's and encoder's largest count
M.MaxLine = 4096                -- the longest line kept
M.MaxWait = 86400000    -- wait's longest, ms (a day)
M.MaxPending = 1000             -- lines typed that may wait to run (the rest dropped)
M.MaxUnread = 4000              -- bytes handed on at a full reset (whole lines: md_con_unread keeps 4096)
local resume_at = 0             -- clock (us) before which nothing runs ("wait")
local until_fn = nil            -- "wait until": true once the commands go on

local clock_us = sched.now

local log = util.logger()

-- Queues lines to run; at the front (before the lines already waiting)
-- for scripts started with "run", so they run before what follows them
local function queue(lines, at_front)
  if at_front then
    for i = #lines, 1, -1 do
      table.insert(pending, 1, lines[i])
      table.insert(depths, 1, depth + 1)
    end
  else
    local dropped = 0
    for i = 1, #lines do
      if #pending < M.MaxPending then
        pending[#pending + 1] = lines[i]
        depths[#pending] = false
      else
        dropped = dropped + 1
      end
    end
    if dropped > 0 then
      log("console: %d lines dropped: %d wait to run already (Ctrl-C ends a wait and drops them)",
          dropped, #pending)
    end
  end
end

-- Ctrl-C (a line of it from telnet, the byte from the serial port): the
-- commands waiting are dropped and a wait ends (NET-9: a "wait" held back
-- everything after it, with nothing to stop it)
function M.cancel()
  if pending[1] or until_fn or clock_us() < resume_at then
    log("console: Ctrl-C: %d commands dropped, the wait ended", #pending)
  end
  pending, depths, until_fn, resume_at = {}, {}, nil, 0
end

-- A file's path: NAME relative to M.ScriptDir, unless it names a device
local function script_path(name)
  return name:find(":") and name or M.ScriptDir .. "/" .. name
end

local function read_script(name)
  local path = script_path(name)
  local f, err = io.open(path, "r")
  if not f then return nil, err end
  local lines = {}
  for line in f:lines() do lines[#lines + 1] = line end
  f:close()
  return lines, path
end

-- Commands: name -> { function(args, line), "usage", "description" }. A
-- command returns nothing, or nil and an error; nil and Usage: its usage.
local commands = {}
local Usage = {}

-- args[first..] as hex bytes: a uint8_t array and its length, or nil and
-- an error
local function hex_bytes(args, first)
  local n = #args - first + 1
  if n < 1 then return nil, "no bytes" end
  local bytes = ffi.new("uint8_t[?]", n)
  for i = first, #args do
    local b = tonumber(args[i], 16)
    if not b or b > 255 then return nil, "not a hex byte: " .. args[i] end
    bytes[i - first] = b
  end
  return bytes, n
end

-- Bytes into an input (inject: a native, 0 if there is no such input;
-- extra: its last argument, if it takes one), then handled at once, as the
-- device's IRQ would have been followed by the next tick: the next
-- command finds it done
local function inject(fn, device, bytes, n, extra, what)
  local r = extra == nil and fn(device, bytes, n) or fn(device, bytes, n, extra)
  if r == 0 then return nil, ("no %s %s"):format(what, device) end
  events.drain()
  return true
end

-- A Lua value from text (false, 12, "i2s", { ... }), with no globals
local function lua_value(text, name)
  local chunk, err = loadstring("return " .. text, "=" .. name)
  if not chunk then return nil, err end
  setfenv(chunk, {})
  jit.off(chunk, true)          -- (interpreted: the watchdog can stop a loop)
  local ok, v = pcall(chunk)
  if not ok then return nil, v end
  return v
end

local function words(s)
  local t = {}
  for w in s:gmatch("%S+") do t[#t + 1] = w end
  return t
end

function M.names()
  local names = {}
  for name in pairs(commands) do names[#names + 1] = name end
  table.sort(names)
  return names
end

commands.help = { function()
  for _, name in ipairs(M.names()) do
    log("  %-28s %s", name .. " " .. commands[name][2], commands[name][3])
  end
end, "", "list the commands" }

commands.echo = { function(_, rest)
  log("%s", rest)
end, "TEXT", "write TEXT to the log" }

commands.log = { function(args)
  if args[1] == "save" then
    local path = args[2] or logging.File
    logging.save(path, function(ok)
      if ok then log("log: written to %s", path) end    -- (else: a problem, fault.warn)
    end)
    return
  end
  if args[1] then
    local ok, err = logging.set_level(args[1])
    if not ok then return nil, err end
  end
  log("log: %s", logging.level())
end, "[off|error|warning|notice|debug] | save [PATH]",
   "the log level (off: this console says nothing either), or the recent log to a file" }

commands.play = { function(args)
  local smfplay = require "smfplay"
  if args[1] == "stop" then
    smfplay.stop()
  elseif args[1] then
    local opts = {}
    for i = 2, #args do
      local o = args[i]
      if o == "loop" or o == "patch" or o == "record" then opts[o] = true
      elseif o == "live" then opts.tempo = "live"
      else return nil, Usage end
    end
    local ok, err = smfplay.play(args[1], opts)
    if not ok then return nil, err end
  end
  local s = smfplay.status()
  log("play: %s%s%s", s.state, s.file and (" " .. s.file) or "",
      s.state ~= "stopped" and (" (%.1f of %.1f s)"):format(s.position / 1000, s.length / 1000) or "")
end, "[FILE [loop] [live] [patch] [record] | stop]",
   "play a MIDI file in, as if it came in (live: at the live tempo; patch: its .lua performance first; record: recorded, saved at the end)" }

commands.demo = { function(args)
  local demo = require "demo"
  if args[1] == "off" then
    demo.stop()
  elseif args[1] == "on" or args[1] == nil then
    local ok, err = demo.start(tonumber(args[2]), tonumber(args[3]))
    if not ok then return nil, err end
  else
    return nil, Usage
  end
  log("demo: %s", demo.running() and "on" or "off")
end, "[on [CHANNEL [MS]]|off]", "the demo: a C major scale until a note on arrives" }

commands.midi = { function(args)
  local device = M.DefaultMIDIDevice
  local first = 1
  if args[1] and not args[1]:match("^%x%x?$") then
    device, first = args[1], 2
  end
  local bytes, n = hex_bytes(args, first)
  if not bytes then return nil, n end
  return inject(native.md_midi_inject, device, bytes, n, 0, "MIDI device")
end, "[DEVICE] HEX...", "inject a MIDI message (default device: console.DefaultMIDIDevice)" }

commands.sysex = { function(args)
  local name, device = args[1], args[2] or M.DefaultMIDIDevice
  if not name then return nil, Usage end
  local path = script_path(name)
  local data, err = datafile.read(path)
  if not data then return nil, err end
  local count = 0
  for msg in data:gmatch("\240[^\240\247]*\247") do
    local buf = ffi.new("uint8_t[?]", #msg)
    ffi.copy(buf, msg, #msg)
    local ok, err = inject(native.md_midi_inject, device, buf, #msg, 0, "MIDI device")
    if not ok then return nil, err end
    count = count + 1
  end
  log("sysex: %d messages from %s", count, path)
end, "FILE [DEVICE]", "inject the SysEx messages of a .syx file (relative to console.ScriptDir, SD:/test)" }

commands.wait = { function(args, rest)
  local cond = args[1] == "until" and rest:match("^%s*until%s+%S+%s+(.+)$")
  local ms = tonumber(args[cond and 2 or 1])
  if not ms or ms ~= ms or ms < 0 or ms > M.MaxWait or (args[1] == "until" and not cond) then
    return nil, ("usage: wait MS, or wait until MS CODE (MS: 0 to %d)"):format(M.MaxWait)
  end
  resume_at = clock_us() + ms * 1000
  if cond then
    local chunk, err = loadstring("return " .. cond, "=wait until")
    if not chunk then return nil, err end
    jit.off(chunk, true)        -- (interpreted: the watchdog can stop it)
    -- (an error counts as false: the time limit still ends the wait)
    until_fn = function()
      local ok, v = pcall(chunk)
      return ok and v
    end
  end
end, "MS | until MS CODE", "wait before running the next command; until: until the Lua expression CODE is true, MS at most" }

commands.trace = { function(args)
  if not args[1] then
    log("tracing: %s", table.concat(trace.list(), " "))
    return
  end
  local on = args[2] ~= "off"
  return trace.enable(args[1], on)
end, "[CATEGORY|all [on|off]]", "switch trace lines on or off (CATEGORY: trace.categories)" }

commands.stats = { function()
  local devices = {}
  for name, count in pairs(events.count_by_device) do
    devices[#devices + 1] = ("%s=%d"):format(name, count)
  end
  table.sort(devices)
  log("events: %d (%s), dropped %d; Lua memory %d KB, heap free %d KB; longest audio chunk %d us",
      events.count, table.concat(devices, " "), events.dropped(),
      collectgarbage("count"), native.md_heap_free(), native.md_audio_chunk_max(0))
  log("audio: %d chunks filled with silence (late), %d dropped (early)",
      native.md_audio_underruns(), native.md_audio_dropped())
  local t = blackbox.chunk_times()
  if t.count > 0 then
    log("audio: half the chunks took under %d%% of their time, 99%% under %d%%, 99.9%% under %d%%; %d more than all of it",
        t.p50, t.p99, t.p999, t.late)
  end
  local g = cpuguard.state()
  local why = {}
  if g.hot then why[#why + 1] = "warm" end
  if g.busy then why[#why + 1] = "busy" end
  if g.slowed then why[#why + 1] = "slowed" end
  log("cpu: %d C (slows at %d), %d of %d MHz; cpuguard %s; %d voices per TG",
      g.temperature, g.limit, g.clock, g.most,
      not g.on and "off" or #why > 0 and table.concat(why, ", ") or "on", g.voices)
  local tgs = {}
  for tg = 1, native.md_tg_count() do
    local sounding, down = synth.voice_count(tg)
    if sounding > 0 or down > 0 then tgs[#tgs + 1] = ("%d:%d/%d"):format(tg, sounding, down) end
  end
  log("voices sounding/down by TG: %s", #tgs > 0 and table.concat(tgs, " ") or "none")
  local l = ffi.new("md_loop_info")
  native.md_loop_stats(l, 0)
  log("main loop: %d passes, the longest %d us (synth %d, Lua %d)",
      l.passes, l.pass_worst, l.synth_worst, l.lua_worst)
  local s = ffi.new("md_screen_info")
  native.md_screen_stats(s, 0)
  if s.available ~= 0 then
    log("screen: %d frames (%d late, %d over budget), %d copies (%d lost), %d lines (%d dropped), "
        .. "worst %d us, %d us in all", s.frames, s.late, s.over_budget, s.copies, s.copies_lost,
        s.lines, s.lines_dropped, s.worst_us, s.total_us)
  end
  local h = ffi.new("md_output_info")
  native.md_audio_hdmi(h)
  if h.running ~= 0 then
    log("hdmi sound: queue %d, fill %d (average %d), %+d ppm, ran dry %d, refused %d",
        h.queue, h.fill, h.fill_avg, h.ppm, h.dry, h.refused)
  end
  if usbsound.state() then
    for _, line in ipairs(usbsound.lines()) do log("usb audio: %s", line) end
  end
end, "", "event counts, memory use, the CPU, the voices, the main loop's and the screen's times, HDMI and USB sound" }

commands.usbaudio = { function()
  for _, line in ipairs(usbsound.lines()) do log("usb audio: %s", line) end
  local lines = usbsound.descriptors()
  if not lines then return end
  log("its descriptors, for a report:")
  for _, line in ipairs(lines) do log("%s", line) end
end, "", "the USB audio interface (sound.also_usb): what it does, or why it is not used, and its descriptors for a report" }

commands.boot = { function()
  local buf = ffi.new("char[?]", 4096)
  local text = ffi.string(buf, native.md_boot_marks(buf, 4096))
  for name, us in text:gmatch("(.-) (%d+)\n") do
    log("boot: %-24s %8.3f s", name, tonumber(us) / 1e6)
  end
  if text == "" then log("boot: no marks") end
end, "", "the time of each step of the boot, from reset" }

commands.faults = { function()
  log("faults: events failed %d", events.failed)
  for _, line in ipairs(fault.summary()) do log("faults: %s", line) end
end, "", "errors caught in the built-in code, by place (fault.lua)" }

commands.blackbox = { function(args)
  local last = args[1] == "last"
  if args[1] and not last then return nil, Usage end
  if last and not blackbox.last_end() then
    return nil, "nothing is left of the last boot (a power cut)"
  end
  -- (this boot's log is in the log already)
  local text = last and blackbox.text(true) or blackbox.text():match("^(.-)\n\n")
  for line in text:gmatch("[^\n]+") do log("%s", line) end
end, "[last]", "what went wrong lately; last: before the last boot ended, with the end of its log (blackbox.lua)" }

commands.sched = { function()
  local now = sched.now()
  local list = sched.list()
  log("sched: %d tasks pending, %d ran, %d failed", #list, sched.default.ran,
      sched.default.errors)
  for i = 1, math.min(#list, 20) do
    local t = list[i]
    log("sched: %s in %.1f ms%s", sched.describe(t), (t.due - now) / 1000,
        t.period and (" every %.1f ms"):format(t.period / 1000) or "")
  end
end, "", "the timed tasks (sched.lua)" }

commands.tempo = { function(args)
  local what = args[1]
  if tonumber(what) then
    tempo.set_bpm(tonumber(what))
  elseif what == "start" or what == "stop" or what == "continue" then
    if not tempo[what]() then return nil, "the MIDI clock drives the beat" end
  elseif what and what:find("/", 1, true) then
    local ok, why = tempo.set_time_signature(what)
    if not ok then return nil, why end
  elseif what then
    return nil, Usage
  end
  log("tempo: %.1f bpm, %s, %s, beat %.2f, %s, %d tasks", tempo.bpm(), tempo.time_signature(), tempo.source(),
      tempo.beat(), tempo.running() and "running" or "stopped", #tempo.list())
  local device, coming, ms = tempo.follows()
  if coming then
    log("tempo: the MIDI clock is %s's%s", device, not tempo.moving() and ", and the beat waits (stopped)"
        or not tempo.running() and "; no Start or Continue from it yet, so its bar is not known" or "")
  elseif device then
    log("tempo: no MIDI clock from %s for %.1f s: %s", device, ms / 1000,
        tempo.source() == "midi" and "the beat waits" or "the internal tempo goes on")
  else
    log("tempo: no MIDI clock%s", config.get("tempo.source") == "internal" and " is followed (tempo.source)" or " has come")
  end
end, "[BPM|N/D|start|stop|continue]", "the tempo and beat, and whose MIDI clock is followed (tempo.lua); set the bpm or the time signature (3/4), or start or stop" }

commands.mod = { function(args, rest)
  local what = args[1]
  if what == "clear" then
    modmatrix.clear()
  elseif what == "add" then
    -- mod add SOURCE TARGET [DEPTH [TG]]
    local r, err = modmatrix.route { source = args[2], target = args[3],
             depth = tonumber(args[4]), tg = tonumber(args[5]) }
    if not r then return nil, err end
  elseif what == "lfo" then
    -- mod lfo N SHAPE RATE|RATEb (b: beats a cycle) | mod lfo N off
    local n = tonumber(args[2])
    if args[3] == "off" then return modmatrix.lfo(n, nil) end
    local rate, beats = args[4] or "", nil
    if rate:match("b$") then beats, rate = tonumber(rate:sub(1, -2)), nil
    else rate = tonumber(rate) end
    local ok, err = modmatrix.lfo(n, { shape = args[3], rate = rate, beats = beats })
    if not ok then return nil, err end
  elseif what == "set" then
    -- mod set { routes = { ... } }: a Lua table, as a performance has it
    local m, err = lua_value((rest:gsub("^%s*set%s*", "")), "mod")
    if type(m) ~= "table" then return nil, err or "not a table" end
    for _, w in ipairs(modmatrix.set(m)) do log("mod: %s: ignored", w) end
  elseif what then
    return nil, Usage
  end
  for i, r in ipairs(modmatrix.routes()) do
    local s = r.spec
    log("mod route %d: %s -> %s%s depth %g%s (%s)", i,
        type(s.source) == "function" and "(function)" or tostring(s.source), s.target,
        s.tg and (" TG " .. datafile.serialize(s.tg)) or "", s.depth or 1,
        s.channel and (" ch " .. s.channel) or "",
        r.owner == false and "performance" or tostring(r.owner))
  end
  for _, src in ipairs(modmatrix.sources()) do
    log("mod source %s (%s): longest call %d us%s", src.name, tostring(src.owner),
        src.max_us, src.off and ", turned off after an error" or "")
  end
  for _, t in ipairs(modmatrix.targets()) do
    log("mod target %s%s: %s (setting %.3f)", t[1], t[2] and (" TG" .. t[2]) or "",
        t[3] and ("%.3f"):format(t[3]) or "-", t[4] or 0)
  end
end, "[clear|add SOURCE TARGET [DEPTH [TG]]|lfo N SHAPE HZ|BEATSb|lfo N off|set TABLE]",
   "the modulation matrix (modmatrix.lua): its routes and what they move" }

commands.raw = { function(args)
  local device = args[1]
  if not device or not args[2] then return nil, Usage end
  local bytes, n = hex_bytes(args, 2)
  if not bytes then return nil, n end
  return inject(native.md_midi_inject_raw, device, bytes, n, nil, "raw input on device")
end, "DEVICE HEX...", "inject raw input: serial MIDI bytes (ttyS1), a key report (ukbd1)" }

commands.packet = { function(args)
  local device, cable = args[1], tonumber(args[2] or "")
  if not cable or not args[3] then return nil, Usage end
  local bytes, n = hex_bytes(args, 3)
  if not bytes then return nil, n end
  return inject(native.md_midi_inject_packet, device, bytes, n, cable, "packet input on device")
end, "DEVICE CABLE HEX...", "inject a USB MIDI packet's bytes (umidi1)" }

commands.menu = { function(args, rest)
  if args[1] == "goto" then
    return menu.go(rest:match("^goto%s+(.-)%s*$") or "")
  end
  local e = menu.Events[args[1] or ""]
  if not e then
    local names = {}
    for k in pairs(menu.Events) do names[#names + 1] = k end
    table.sort(names)
    return nil, "usage: menu EVENT [COUNT] | goto [/]NAME/NAME...; events: " .. table.concat(names, " ")
  end
  local count = tonumber(args[2]) or 1
  if count ~= count or count < 0 or count > M.MaxCount then
    return nil, ("COUNT is 0 to %d"):format(M.MaxCount)
  end
  for _ = 1, count do
    native.md_watchdog_kick()   -- each event timed on its own (a bank
    menu.event(e)                       -- is read when first shown)
  end
end, "EVENT [COUNT] | goto PATH", "send a menu event (select, up, ...), or go to an item by name" }

-- The levels (clock * 2 + data) a detent passes through, from rest (3)
local Detents = { cw = { 1, 0, 2, 3 }, ccw = { 2, 0, 1, 3 } }
local encoder_rest = {}         -- slot -> fed its rest position
commands.encoder = { function(args)
  local slot = tonumber(args[1]) or 1
  local i = tonumber(args[1]) and 2 or 1
  local levels = Detents[args[i] or ""]
  if not levels then return nil, Usage end
  if slot ~= slot or slot % 1 ~= 0 or slot < 1 or slot > config.platform.MaxEncoders then
    return nil, ("SLOT is 1 to %d"):format(config.platform.MaxEncoders)
  end
  local count = tonumber(args[i + 1]) or 1
  if count ~= count or count < 0 or count > M.MaxCount then
    return nil, ("COUNT is 0 to %d"):format(M.MaxCount)
  end
  local feed = native.test.md_test_control_encoder
  if not encoder_rest[slot] then
    feed(slot, 1, 1)    -- QEMU's pins read low: start at rest
    encoder_rest[slot] = true
  end
  for _ = 1, count do
    for _, l in ipairs(levels) do feed(slot, math.floor(l / 2), l % 2) end
  end
  events.drain()
end, "[SLOT] cw|ccw [COUNT]", "turn a controls encoder (default slot 1, the menu encoder)" }

commands.pin = { function(args)
  local pin, level = tonumber(args[1]), args[2]
  if not pin or not (level == "0" or level == "1" or level == "off") then
    return nil, Usage
  end
  local ok, why = ui.force(pin, tonumber(level))
  if not ok then return nil, why end
end, "PIN 0|1|off", "a GPIO input's level as the buttons see it (0: pressed; off: the pin's own)" }

commands.gen = { function(args)
  local device, ms, count = args[1], tonumber(args[2]), tonumber(args[3])
  if not (device and ms and count) then return nil, Usage end
  if native.test.md_test_midi_gen(device, ms, count) == 0 then
    return nil, "a generator is still running"
  end
end, "DEVICE MS COUNT", "send COUNT notes on/off from a timer IRQ, one every MS" }

commands.library = { function(args)
  local L = synth.library and synth.library()
  if not L then return nil, "this synth has no library" end
  local what, n = args[1], tonumber(args[2])
  if what == "read" then
    L.open()
  elseif what == "find" and args[2] then
    local text = table.concat(args, " ", 2)
    local ids, total = L.find(text, 20)
    for _, id in ipairs(ids) do log("%6d %s  %s:%d", id, L.name(id), L.where(id)) end
    log("%d with %s", total, text)
  elseif what == "play" and n and tonumber(args[3]) then
    return L.play(n, tonumber(args[3]))
  elseif what == "keep" and n then
    local bank, voice = synth.keep_voice(n)
    if not bank then return nil, voice end
    log("TG%d: kept, %d:%d %s", n, bank, voice, synth.voice_name(n))
  elseif what then
    return nil, Usage
  else
    log("%s", L.ready() and ("%d voices"):format(L.count()) or ("%d%% read"):format(L.progress() * 100))
  end
end, "[read|find TEXT|play TG N|keep TG]",
   "the library of voices (SD:/sysex/library): read it, look for voices by name, play one on a TG, keep a TG's voice in the favourites" }

-- Which performance plays, by number and name, and its bank's
local function perf_now()
  local at = performance.where()
  return ("%d %s, of bank %d %s"):format(at.id or 0, performance.name(), at.bank or 0, performance.bank_name(at.bank or 0)), at.path
end
-- How a load or a save ended
local function perf_done(word, path_too)
  return function(ok, why)
    local text, path = perf_now()
    if not ok then return log("perf: not %s: %s", word, tostring(why)) end
    log("perf: %s: %s%s", word, text, path_too and path and " (" .. path .. ")" or "")
  end
end

commands.perf = { function(args)
  local what, n = args[1], tonumber(args[2])
  if what == "load" and n then
    performance.select(n, perf_done "loaded")
  elseif what == "bank" and n then
    if not performance.bank_valid(n) then return nil, ("bank %d: no such bank"):format(n) end
    performance.bank_select(n, function(ok)
      if ok then log("perf: bank %d %s listed: perf list, perf load N", n, performance.bank_name(n)) end
    end)
  elseif what == "list" then
    local names = {}
    for id = 1, performance.last() do
      if performance.valid(id) then names[#names + 1] = ("%d %s"):format(id, performance.name(id)) end
    end
    log("bank %d %s: %d performances", performance.bank(), performance.bank_name(performance.bank()), #names)
    for i = 1, #names, 6 do log("%s", table.concat(names, ", ", i, math.min(i + 5, #names))) end
    return
  elseif what == "save" then
    local ok, why = performance.save_as(false, perf_done("saved", true))
    if not ok then return nil, why end
  elseif what == "start" then
    local ok, why = performance.save_as(true, function(ok, why)
      log("perf: %s", ok and "the Pi starts with this now: " .. performance.name() or "not saved: " .. tostring(why))
    end)
    if not ok then return nil, why end
  elseif what == "export" and args[2] then      -- the editor's JSON
    local tg = tonumber(args[3])
    if args[3] and not (tg and tg >= 1 and tg <= native.md_tg_count()) then return nil, Usage end
    local path = args[2]
    performance.export(path, tg, function(ok) log("%s %s", path, ok and "written" or "not written") end)
  elseif what == "import" and args[2] then      -- a file applied, a TG's or all
    local tg = tonumber(args[3])
    if args[3] then
      if not tg then return nil, Usage end
      return performance.load_tg(tg, args[2])
    end
    local text, err = datafile.read(args[2])
    local root = text
    if text then root, err = perffile.run(text, args[2]) end
    if not root then return nil, err end
    return performance.apply_table(root)
  elseif what == "take" and n and args[3] then  -- some of another's TGs
    local list = {}
    for i = 3, #args do
      local tg, to = args[i]:match("^(%d+)>?(%d*)$")
      if not tg then return nil, Usage end
      list[#list + 1] = { tg = tonumber(tg), to = tonumber(to) or tonumber(tg) }
    end
    return performance.peek(n, function(peek, why)
      local ok
      if peek then ok, why = performance.take(peek, list) end
      if not ok then log("perf take: %s", tostring(why)) end
    end)
  elseif what == "scripts" then -- the scripts it needs (load_scripts)
    if args[2] then
      local line = table.concat(args, " ", 2)
      for _, problem in ipairs(performance.set_load_scripts(line == "-" and "" or line)) do
        log("load_scripts: %s", problem)
      end
    end
    log("load_scripts: %s", performance.load_scripts ~= "" and performance.load_scripts or "(none)")
    return
  elseif what == "stats" then
    local names = {}
    for k in pairs(jobs.step_us) do names[#names + 1] = k end
    table.sort(names)
    for _, k in ipairs(names) do
      log("longest step %-12s %6d us", k, jobs.step_us[k])
    end
    if args[2] == "reset" then jobs.step_us = {} end
    return
  elseif what then
    return nil, Usage
  end
  if not what then
    log("performance %s%s", (perf_now()), performance.busy() and " (busy)" or "")
    log("the Pi starts with %s", performance.startup_name())
  end
end, "[list|load N|bank N|save|start|export PATH [TG]|import PATH [TG]|take N TG[>TG]...|scripts [NAME...|-]|stats [reset]]",
   "the current performance; the bank's; load one, or save over the current one; have the Pi start with it; export it (or a TG) as the editor's JSON, or import one; take TGs of another (take 5 2>1: its TG 2 into TG 1); the scripts it needs" }

commands.synth = { function(args)
  if args[1] ~= "dump" then return nil, Usage end
  for _, line in ipairs(synth.dump()) do log("dump %s", line) end
end, "dump", "the TG and global state, and the engine's" }

commands.net = { function(args)
  if args[1] == "link" then     -- tests: force the link state seen
    local state = ({ down = 0, up = 1, real = -1 })[args[2]]
    if not state then return nil, Usage end
    native.test.md_test_net_link(state)
    return
  elseif args[1] then
    return nil, Usage
  end
  local started, init, ready, ip = net.status()
  log("net: %s, services %s, %s%s", started and "started" or "not started",
      init and "started" or "not started", ready and "up" or "down",
      ip and (", " .. ip) or "")
end, "[link down|up|real]",
   "the network bring-up (lua/net.lua); force the link state (tests)" }

-- "set script.chance.piece 142444": a script's setting (performance.script_settings), kept with the performance as
-- its menu item's is. default: the script's own
local function script_set(path, text)
  local target, why = targets.find(path)
  if not target then return nil, why end
  why = targets.missing(path)
  if why then return nil, why end
  if text and text ~= "" then
    local value = targets.script_row(path)[3]
    if text ~= "default" then
      value, why = lua_value(text, "value")
      if value == nil then return nil, why or text .. " is not a value (a string needs quotes; default: the script's)" end
    end
    local ok
    ok, why = target.set(nil, value)
    if not ok then return nil, why end
    log("%s = %s (applied; saved with the performance)", path, datafile.serialize(target.get()))
    return
  end
  log("%s = %s", path, datafile.serialize(target.get()))
end

commands.set = { function(args, rest)
  local path = args[1]
  if not path then
    local changes = config.changes()
    local paths = {}
    for p in pairs(changes) do paths[#paths + 1] = p end
    table.sort(paths)
    for _, p in ipairs(paths) do log("%s = %s", p, datafile.serialize(changes[p])) end
    local scripted, by = {}, config.set_by_scripts()
    for p in pairs(by) do scripted[#scripted + 1] = p end
    table.sort(scripted)
    for _, p in ipairs(scripted) do
      log("%s = %s (the script %s's)", p, datafile.serialize(config.get(p)), by[p])
    end
    if #paths + #scripted == 0 then log("no settings changed since boot") end
    return
  end
  local text = rest:match("^%S+%s+(.-)%s*$")
  if path:find("^script%.") then return script_set(path, text) end
  if not text or text == "" then
    log("%s = %s (%s)", path, datafile.serialize(config.get(path)), config.whose(path))
    return
  end
  local value
  if text ~= "default" then
    local v, err = lua_value(text, "value")
    if v == nil then return nil, err or text .. " is not a value (a string needs quotes; default: the file's)" end
    value = v
  end
  local how, err = config.set(path, value)
  if not how then return nil, err end
  log("%s = %s (%s)", path, datafile.serialize(config.get(path)),
      -- (it said "from the next boot", but nothing keeps it: DOC-D2)
      how == "live" and (path == "sound.master_volume" and "applied"           -- (kept as it is left: asleft.lua)
      or "applied, till power off: to keep it, set it in SD:/minidexed.lua")
      or "not applied: read only at boot; set it in SD:/minidexed.lua")
end, "[PATH [VALUE|default]]", "show or change a setting while running, a script's too: script.NAME.KEY (no PATH: those changed)" }

-- Lua code run (the API block above)
function M.eval(text, name, env, brief)
  name = "=" .. (name or "console")
  local chunk, err = loadstring("return " .. text, name)
  if not chunk then
    chunk, err = loadstring(text, name)
  end
  if not chunk then return false, err, err:find("<eof>", 1, true) and "incomplete" or nil end
  jit.off(chunk, true)          -- interpreted: the watchdog can stop it
  if env then setfenv(chunk, env) end
  local results = { pcall(chunk) }
  if not results[1] then return false, tostring(results[2]) end
  if table.maxn(results) < 2 then return true, nil end  -- (not #: nil and why has a hole)
  local inspect = require "inspect"
  local out = {}
  for i = 2, table.maxn(results) do
    local v = results[i]
    local meta = brief and type(v) == "table" and getmetatable(v)
    out[#out + 1] = type(meta) == "table" and meta.__index and tostring(v) or inspect(v)
  end
  return true, table.concat(out, "\t")
end

commands.lua = { function(_, rest)
  local ok, out = M.eval(rest)
  if not ok then return nil, out end
  if out then log("%s", out) end
end, "CODE", "run Lua code (expressions are printed)" }

commands.script = { function(args)
  local what, name = args[1], args[2]
  if what == nil or what == "list" then
    log("scripts loaded: %s", table.concat(scripts.list(), " "))
    log("scripts on SD: %s", table.concat(scripts.files(), " "))
    for n, err in pairs(scripts.errors) do log("%s: %s", n, err:match("^[^\n]*")) end
    return
  elseif what == "status" and name then
    -- one line, for tools/live.py
    local s = scripts.loaded[scripts.known(name)]
    log("script %s: %s%s", name, s and (s.failed and "loaded, but a part of it failed and is stopped" or "loaded") or "not loaded",
        scripts.errors[name] and ("; error: " .. scripts.errors[name]) or "")
    return
  elseif what == "load" and name then
    local ok, err = scripts.load_file(name)
    if not ok then return nil, err end
  elseif what == "unload" and name then
    local ok, err = scripts.unload(name)
    if not ok then return nil, err end
  elseif what == "delete" and name then
    scripts.unload(name)
    local ok, err = scripts.delete(name)
    if not ok then return nil, err end
  elseif what == "reload" then         -- as at boot, the dashboard's and performance's too
    scripts.reset()
  else
    return nil, Usage
  end
end, "[list|status NAME|load NAME|unload NAME|delete NAME|reload]",
   "user scripts (scripts.Dir)" }

commands.hooks = { function()
  local list = hooks.list()
  local points = {}
  for point in pairs(list) do points[#points + 1] = point end
  table.sort(points)
  for _, point in ipairs(points) do
    log("hook %s: %s", point, table.concat(list[point], " "))
  end
  log("hooks: %d points, %d errors", #points, hooks.errors)
end, "", "the hook points in use and their handlers" }

commands.run = { function(args)
  if not args[1] then return nil, Usage end
  if depth >= M.MaxDepth then
    return nil, ("run: %d files deep (one runs itself?): %s not run"):format(depth, args[1])
  end
  local lines, err = read_script(args[1])
  if not lines then return nil, err end
  queue(lines, true)
end, "FILE", "run a command file (relative to console.ScriptDir, SD:/test)" }

commands.test = { function(args)
  local name = args[1]
  if not name then return nil, Usage end
  -- a test may take seconds in one go. (Loaded so too: the simulated Pi's clock, behind on a busy computer, catches up
  -- as the card is read)
  local watchdog = native.md_watchdog_enable(0)
  local ok, test = pcall(require, "tests." .. name)
  if not ok then
    native.md_watchdog_enable(watchdog)
    return nil, test
  end
  local start = clock_us()
  local has_left, left = pcall(require, "tests.left")   -- (what it leaves changed is a failure)
  local before = has_left and not test.leaves and left.state()
  -- (outside any handler: a test sets hooks.current to act as a script)
  local current = hooks.current
  hooks.current = nil
  local ok_run, passed = xpcall(test.run, debug.traceback, function(s) log("test %s: %s", name, s) end)
  hooks.current = current
  local changed = ok_run and before and left.since(before) or {}
  native.md_watchdog_enable(watchdog)
  if not ok_run then return nil, passed end
  for _, what in ipairs(changed) do
    log("test %s: FAILED left behind: %s", name, what)
    passed = false
  end
  log("test %s: %s (%.1f s)", name, passed and "PASS" or "FAIL",
      (clock_us() - start) / 1e6)
end, "NAME", "run the test SD:/lua/tests/NAME.lua" }

commands.reset = { function(args)
  if args[1] and args[1] ~= "safe" then return nil, Usage end
  native.md_system_reset(args[1] == "safe" and 1 or 0)
end, "[safe]", "full reset: Lua starts again (safe: without the SD card's Lua files)" }

commands.watchdog = { function(args)
  local on = ({ on = 1, off = 0 })[args[1] or ""]
  if not on then return nil, Usage end
  native.md_watchdog_enable(on)
end, "on|off", "the Lua watchdog (see lua.watchdog_stop)" }

commands.quit = { function(args)
  native.md_exit(tonumber(args[1]) or 0)
end, "[CODE]", "exit QEMU (reboots real hardware)" }

commands.ins = { function(args)
  local path = args[1] or require("inslist").File
  return require("inslist").write(path, function(ok) log("%s %s", path, ok and "written" or "not written") end)
end, "[PATH]", "write the banks, voices and performances as an instrument list for a DAW (.ins)" }

commands.synths = { function(args)
  if args[2] then return synth.play_synth(tonumber(args[1]), args[2]) end
  for _, x in ipairs(synth.synths()) do
    local tgs = {}
    for tg = 1, synth.tg_count() do if synth.synth(tg) == x.name then tgs[#tgs + 1] = "TG" .. tg end end
    log("%-10s %-12s %s", x.name, x.label, table.concat(tgs, " "))
  end
end, "[TG NAME]", "the synths in this kernel and the TGs that play each; or: the TG plays that one" }

commands.sync = { function(args)
  local sdram = require "sdram"
  if args[1] == "state" then
    local s = sdram.status()
    log("the SD card: %s; %d KB held, room for %d KB", sdram.text(), s.held, s.room)
    return
  elseif args[1] then
    return nil, Usage
  end
  if sdram.status().state ~= "on" and card.mode() == "normal" then log("the SD card is in use: all is on it") return end
  return sdram.sync(function(ok) if ok then log("synced: all is on the SD card") end end)
end, "[state]", "the card in RAM (boot.sdram): what has changed written to the SD card; state: how much that is" }

commands.reboot = { function(args)
  local minutes = tonumber(args[2])
  if args[2] and not minutes then return nil, Usage end
  local ok, why = card.reboot(args[1], minutes)
  if not ok then return nil, why end
end, "[" .. table.concat(card.Modes, "|") .. " [MINUTES]]", "reboot (the kernel starts again); with a mode: into it for that boot only, whatever boot.mode says (normal: the SD card can be written again); with minutes, that boot ends by itself after so long, to try a mode there may be no way out of" }

-- (a command runs once, when asked: its time is its own)
for _, c in pairs(commands) do c.timed = false end

-- Runs one command line
function M.execute(line)
  line = line:gsub("^%s+", ""):gsub("%s+$", "")
  if line == "" or line:sub(1, 1) == "#" then return end

  log("> %s", line)

  local name, rest = line:match("^(%S+)%s*(.*)$")
  local command = commands[name]
  if not command then
    log("unknown command '%s' (try 'help')", name)
    return
  end
  -- (run as its owner's; a script's command that fails goes, as its hooks
  -- would, and the one it replaced is back)
  local ok, result, err = hooks.call(command, "console " .. name, command[1], words(rest), rest)
  native.md_trace_flush()               -- the trace lines of this command, before the next
  if not ok then
    if command.owner then commands[name] = util.unstack(commands[name], command.owner) end
  elseif result == nil and err == Usage then
    log("usage: %s %s", name, command[2])
  elseif result == nil and err then
    log("%s: %s", name, err)
  end
end

-- Adds a command: fn(args, rest) returns nothing, or nil and an error
-- message (console.Usage: "usage: NAME USAGE"). A script's goes when it
-- is unloaded, or fails (an error: hooks.call reports it); the command it
-- replaced is back.
M.Usage = Usage
function M.add(name, fn, usage, description)
  local owner = hooks.owner_now()
  commands[name] = { fn, usage or "", description or "", owner = owner,
         replaced = util.unstack(commands[name], owner), timed = false }
end
hooks.on_release("console", function(owner)
  for name, c in pairs(commands) do commands[name] = util.unstack(c, owner) end
end)

function M.start()
  -- at the boot only: not after a full reset (a "reset" in it reset for
  -- ever), nor in safe mode (a "reboot" in it would never be got past)
  if native.safe or native.restarted then
    local f = io.open(script_path("boot.cmd"), "r")
    if f then
      f:close()
      log("%s not run (%s)", script_path("boot.cmd"), native.safe and "safe mode" or "a reset, not a boot")
    end
    return
  end
  local lines, path = read_script("boot.cmd")
  if lines then
    log("Running %s", path)
    queue(lines)
  end
end

-- Before a full reset (kernel.cpp): the commands not yet run go back to
-- C++, for the new Lua state's console
function M.before_reset()
  -- (whole lines only, M.MaxUnread bytes at most: C++ cut the text at any
  -- byte, and a cut line was run joined to the next one typed)
  local keep, size = {}, 0
  for _, line in ipairs(pending) do
    if size + #line + 1 > M.MaxUnread then break end
    keep[#keep + 1] = line
    size = size + #line + 1
  end
  if #keep < #pending then
    log("console: %d commands not run after the reset (too many)", #pending - #keep)
  end
  local text = table.concat(keep, "\n") .. (keep[1] and "\n" or "")
  if size + #partial <= M.MaxUnread then text = text .. partial end
  pending, depths, partial, held, until_fn = {}, {}, "", "", nil
  native.md_con_unread(text, #text)
end

-- Reads the serial console and runs the commands that are due
function M.poll()
  local n = native.md_con_read(readbuf, 256)
  if n > 0 then
    -- (a line begun on one console is not finished by the other's)
    local from = native.md_con_source()
    if from ~= partial_from then partial, held, partial_from = held, partial, from end
    local text = partial .. ffi.string(readbuf, n)
    local last = nil
    for at in text:gmatch("()\3") do last = at end
    if last then
      text = text:sub(last + 1)
      M.cancel()
    end
    local lines, done = {}, 1
    for line, after in text:gmatch("([^\r\n]*)[\r\n]()") do
      lines[#lines + 1] = line  -- "\r\n" adds an empty line: ignored
      done = after
    end
    partial = text:sub(done)
    if #partial > M.MaxLine then                -- (bytes with no end of line: noise on the port)
      log("console: a line of over %d characters dropped", M.MaxLine)
      partial = ""
    end
    queue(lines)
  end

  if until_fn then
    if until_fn() then
      until_fn, resume_at = nil, 0
    elseif clock_us() >= resume_at then
      log("wait until: still false after its time: going on")
      until_fn = nil
    else
      return
    end
  end
  while pending[1] and clock_us() >= resume_at and not until_fn do
    native.md_watchdog_pass()   -- each command is timed on its own (the
                                -- hard stop too: a test's batch of them)
    depth = table.remove(depths, 1) or 0
    M.execute(table.remove(pending, 1))
    depth = 0
    -- a load or import is applied over the next passes: the rest waits
    -- for it (main.lua holds back the console while it is busy)
    if performance.busy() then break end
  end
end

require("features").console(commands)

return M
