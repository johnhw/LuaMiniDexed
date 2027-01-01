-- main.lua: MiniDexed's Lua main program.
--
-- The kernel calls main.start() once the synthesizer is running, then
-- main.tick() on every pass of its main loop (core 0). tick() must return
-- quickly: the main loop also polls the USB devices and refreshes the UI.
-- User scripts (scripts.lua) load at boot, before the start-up
-- performance, and hook in through hooks.lua; "tick" hooks run here.
--
-- Each part of tick() and each boot step runs through fault.call: an error
-- is logged and the rest goes on, so Lua never stops.
--
--   main.start()               the boot: SD:/lua/startup.lua, then M.boot
--   main.tick()                one pass of the main loop: M.tasks
--   main.interrupted([owner])  the watchdog stopped a handler (or a
--                              script) where nothing put back whose it was
--                              (hooks.current: owner again): what was left
--                              half done is put right, and a script goes
--                              (scripts.stopped). C++ calls it after a
--                              pass it stopped, tick after a part that
--                              failed or left it so
--   main.boot                  the boot steps, { name, fn(cfg) } (below)
--   main.tasks                 the main loop's parts, { name, fn [, wait] }
--   main.restore_modules()     lua.restore_modules (below)
--   main.set_constants(modules)  the modules setting: { module = {
--                              Constant = value } }, each checked
--   main.loop                  the main loop's timing (below);
--                              main.reset_loop() starts it again

local ffi = require "ffi"
local native = require "native"
local lfs = require "lfs"               -- (first: it makes io and os kick the watchdog)
local card = require "card"
local bootmodes = require "bootmodes"
local events = require "events"
local console = require "console"
local midi = require "midi"
local ui = require "ui"
local menu = require "menu"
local learn = require "learn"
local display = require "display"
local performance = require "performance"
local synth = require "synth"
local config = require "config"
local actions = require "actions"
local net = require "net"
local hooks = require "hooks"
local scripts = require "scripts"
local fault = require "fault"
local sched = require("sched").own
local tempo = require "tempo"
local modmatrix = require "modmatrix"
local live = require "live"
local osc = require "osc"
local cores = require "cores"
local collector = require "collector"
local cpuguard = require "cpuguard"
local blackbox = require "blackbox"
local sdram = require "sdram"
local fx = require "fx"
local datafile = require "datafile"
local logging = require "logging"
local screen = require "screen"
local screenui = require "screenui"
if screen.size() > 0 then       -- (without one the screen's UI is not loaded: 180 KB of Lua)
  require "help"                -- (the action help: F1; it loads the panels, the menus' view and keys)
  require "consoleview"         -- (the action console_view: F11)
end
local tuning = require "tuning"
local venue = require "venue"
local record = require "record"
-- (no prefix: tools/deploy.py and the tests look for "Lua main started",
-- "Safe mode" and "restored")
local log = require("util").logger()
-- Demo and pinsafe are required where used: the boot does not load them.

local M = {}

-- lua.restore_modules: each built-in module whose file is not in SD:/lua/
-- at all is written there, as the release has it (lua/embed.py --sd), to
-- be edited; files that are there, changed or not, are left alone. Each one's
-- last line lets C++ tell whether it was edited: it is used only then. Returns how many were written.
function M.restore_modules()
  local root = "SD:/lua"
  local written = 0
  local i = 0
  while true do
    local cname = native.md_lua_builtin_name(i)
    if cname == nil then break end
    local name = ffi.string(cname)
    local path = root .. "/" .. name:gsub("%.", "/") .. ".lua"
    if lfs.absent(path) then
      lfs.mkdirs(path:match("^(.*)/"))          -- (foo.bar: SD:/lua/foo/bar.lua)
      local size = native.md_lua_builtin_source(i, nil, 0)
      local buf = size >= 0 and ffi.new("char[?]", size)
      local ok, err = false, "built-in module is corrupt"
      if buf and native.md_lua_builtin_source(i, buf, size) == size then
        ok, err = datafile.write(path, ffi.string(buf, size))
      end
      if ok then
        log("restored %s", path)
        written = written + 1
      else
        log.error("cannot restore %s: %s", path, tostring(err))
      end
    end
    i = i + 1
  end
  return written
end

-- modules = { name = { Constant = value, ... } }: each module's constant
-- (an M.Name field of the same type) set, others warned of. Live: those
-- set before go back to their own values first.
local originals = {}            -- { module, name, value }, in the order set
function M.set_constants(modules)
  for i = #originals, 1, -1 do
    local o = originals[i]
    o[1][o[2]], originals[i] = o[3], nil
  end
  for name, fields in pairs(modules or {}) do
    local ok, mod = pcall(require, name)       -- (a name in the settings: may be wrong)
    if not ok or type(mod) ~= "table" then
      local why = "no such module"
      if not ok and not tostring(mod):find("not found", 1, true) then
        why = tostring(mod):match("^[^\n]*")     -- (one that fails as it loads)
      end
      fault.warn(config.File:match("[^/]*$"), ("modules.%s: %s"):format(tostring(name), why))
    else
      for k, v in pairs(fields) do
        if type(mod.Fixed) == "table" and mod.Fixed[k] then
          -- (a C++ limit, or the size of a buffer made as it loaded:
          -- more would write past it)
          fault.warn(config.File:match("[^/]*$"), ("modules.%s.%s: fixed, not set")
                     :format(name, tostring(k)))
        elseif type(mod.Ranges) == "table" and type(v) == "number" and mod.Ranges[k]
               and not (v == math.floor(v) and v >= mod.Ranges[k][1] and v <= mod.Ranges[k][2]) then
          -- (a channel of 17 sent another kind of message: D-O5)
          fault.warn(config.File:match("[^/]*$"), ("modules.%s.%s: %s is not %d to %d, not set")
                     :format(name, k, tostring(v), mod.Ranges[k][1], mod.Ranges[k][2]))
        elseif type(k) == "string" and k:match("^%u") and type(mod[k]) == type(v)
           and type(v) ~= "function" then
          originals[#originals + 1] = { mod, k, mod[k] }
          mod[k] = v
        else
          fault.warn(config.File:match("[^/]*$"), ("modules.%s.%s: not a constant of that module, or not "
                     .. "its type"):format(name, tostring(k)))
        end
      end
    end
  end
end

M.Latest = 3000                 -- ms: what comes after the start-up performance, at the latest

-- A late boot step (below), run once: M[step.wait] ms (none: 0) after the start-up performance
-- plays, or M[step.latest] ms after its place in the boot, whichever is first. (Each task is
-- MiniDexed's own, kept through a System Reset.)
local function once_playing(step, cfg)
  local done, applied = false, nil
  local function go()
    if done then return end
    done = true
    hooks.off("performance.applied", applied)
    fault.call("boot " .. step[1], step[2], cfg)
  end
  applied = function() sched.after(M[step.wait] or 0, go) end
  hooks.on("performance.applied", applied, { owner = false })
  sched.after(M[step.latest], go)
end

-- The start-up sequence. C++ has read the settings (config.lua) and made
-- the hardware objects: the sound device, the display, the MIDI devices;
-- it set none of the state. Each step is { name, function(cfg) }, run in
-- order (each a boot mark: the console's boot command lists them);
-- SD:/lua/startup.lua may add, remove or replace steps before they run.
-- One with latest = "NAME" is not needed for the first notes: it runs once the start-up
-- performance plays, or M.NAME ms on (and wait = "NAME": so long after it plays).
M.boot = {
  { "log", function(cfg)                -- debug.log; then the build
    logging.set_level(cfg.debug.log)
    local ok, b = pcall(require, "buildinfo")   -- (made at build time)
    if ok and type(b) == "table" then
      log("MiniDexed %s (%s, %s)", b.describe or "?", (b.sha or "?"):sub(1, 12), b.date or "?")
    end
    local hw = require "hardware"
    log("board %s (%s)", hw.serial or "serial unknown", hw.animal or "no animal")
    local without = bootmodes.missing(cfg.boot.mode)
    if without[1] then log("boot.mode %s: without %s", cfg.boot.mode, table.concat(without, ", ")) end
  end },
  { "uploads", latest = "Latest", function()    -- FTP uploads (or files written here) a power cut stopped
    -- between their two renames, put back before the network's or the next
    -- boot's (config.txt, the kernel) are read. At power on only: at a
    -- reset an upload may be under way
    if card.locked() or native.restarted then return end
    local back, removed = datafile.recover_dir("SD:")
    for _, name in ipairs(back) do log.warn("%s put back (an upload a power cut stopped)", name) end
    if removed > 0 then log("%d uploads cut short removed", removed) end
  end },
  { "constants", function(cfg)  -- modules: module constants (before the steps that use them)
    M.set_constants(cfg.modules)
    config.on_change("modules", function(c) M.set_constants(c.modules) end)
  end },
  { "as-left", function() require("asleft").start() end },      -- the volume, and what the menus set, as the box was left
  { "display", function(cfg)    -- (at power on it is there already: display.boot)
    display.start(cfg)
    local function auxiliary(c)
      if c.display.segments or package.loaded.segments then require("segments").start(c) end
    end
    config.on_change({ "display.segments", "display.type", "hd44780.i2c_address",
      "ssd1306.i2c_address" }, auxiliary)
    auxiliary(cfg)
  end },
  -- HDMI: the rate, the log's colours, the layout (the splash came before:
  -- screen.boot_splash)
  { "screen", function(cfg)
    screen.configure(cfg)
    screenui.configure(cfg)     -- (blanked when no one is at it)
  end },
  { "restore", function(cfg)    -- lua.restore_modules (not in safe mode)
    if cfg.lua.restore_modules and not native.safe then
      M.restore_modules()
    end
  end },
  { "state", function(cfg)      -- the TGs' state; loads the voice banks
    synth.start(cfg)
  end },
  { "midi", function(cfg)               -- all MIDI, from every device
    midi.start(cfg)
  end },
  { "pinguard", function(cfg)   -- bad wiring kept from doing harm (controls.guard)
    require("pinguard").start(cfg)
  end },
  { "controls", function(cfg)   -- the buttons and encoders (controls)
    ui.start(cfg)
  end },
  { "gamepad", function(cfg)    -- USB game controllers (gamepad.lua)
    require("gamepad").start(cfg)
  end },
  { "menu", function(cfg)
    menu.start(cfg)
  end },
  { "learn", latest = "Latest", function(cfg)     -- the CCs learnt before, and the controller files
    learn.start(cfg)
    require("controllers").start()
  end },
  { "tempo", function(cfg)      -- tempo, MIDI clock
    tempo.configure(cfg)
  end },
  { "performances", function(cfg)       -- the start-up performance's file; the banks are listed after it
    performance.start(cfg)
  end },
  { "tuning", function(cfg)     -- tuning.scale, .keymap, .offset
    tuning.start(cfg)
  end },
  { "synth", function(cfg)      -- the defaults and program 0
    synth.boot(cfg)
  end },
  { "scripts", function(cfg)    -- SD:/lua/scripts/*.lua (scripts.lua)
    scripts.start(cfg)
    live.configure(cfg)
  end },
  { "dashboard", latest = "Latest", function(cfg) screenui.dashboard(cfg) end },        -- screen.dashboard: a script lays the screen out
  { "osc", function(cfg) osc.configure(cfg) end },      -- (it opens its port once the network is up)
  { "network", latest = "NetworkDelay", function(cfg)   -- (late: USB and Wi-Fi take a second each to
    -- start, which would hold up the first notes.) USB first: the Pi 3's Ethernet is on it
    local function start()
      if native.md_usb_started() == 0 then
        native.md_usb_start()           -- after this tick
        sched.after(1, start)
        return
      end
      if native.md_usb_started() < 0 then
        fault.warn("usb", "not started: no USB MIDI, keyboard or drive")
      end
      net.start(cfg)
    end
    start()
  end },
  { "console", function()
    if config.has("console") then console.start() end
  end },
  { "demo", function(cfg)               -- debug.demo: a scale until a note on
    -- (the walkthrough plays it itself, when it asks if it is heard)
    if cfg.debug.demo and not cfg.debug.walkthrough then
      require("demo").start()
    end
  end },
  { "pinsafe", function(cfg)    -- debug.pinsafe: wiring faults found, and what to do
    -- (not in a safe boot: its own fault may be the cause)
    if cfg.debug.pinsafe and native.md_boot_level() == 0 then
      require("pinsafe").start(cfg)
    end
  end },
  { "storage", function()       -- USB drives mounted as they come (storage.lua)
    if config.has("usb_other") then require("storage").boot() end
  end },
  { "record", latest = not native.restarted and "Latest" or nil, function(cfg)  -- recording the output (record.lua)
    -- (it sets its memory aside: that waits, but at a reset a save may still
    -- run, to be watched from the start)
    record.boot(cfg)
  end },
  { "cpuguard", function(cfg)   -- engine.cpu_guard: fewer notes while the CPU is slowed
    cpuguard.configure(cfg)
  end },
  { "devices", function()       -- the sound: a device that did not start, an effect cleared
    if native.md_audio_failed() ~= 0 then
      fault.warn("sound", ("%s (sound.device) did not start: no sound"):format(config.current.sound.device))
    end
    fx.watch()
    require("usbsound").start(config.current)   -- (sound.also_usb)
    require("features").start(config.current)
  end },
  { "venue", function() venue.start() end },    -- the EQ for the room (venue.lua)
  { "problems", latest = "PlayingDelay", wait = "ProblemWait", function(cfg)    -- what went wrong, without a serial console
    -- (fault.problems: a setting, a performance or a script not
    -- valid): the log is written to the card
    -- (logging.File; not a read-only one) and the display says how many,
    -- and the first
    M.settled = true
    fault.call("actions.check", actions.check, cfg)
    if fault.problem_count == 0 then return end
    if not card.locked() then logging.save() end
    menu.show_problems()
  end },
  { "last-boot", function(cfg)  -- why the boot before ended, if it did not end well
    -- (the boot-loop guard's record: a panic's message; a problem, shown)
    local why = ffi.string(native.md_boot_reason())
    if why ~= "" then
      fault.warn("boot", "the last boot ended: " .. why)
    end
    if native.md_boot_button() == 1 then
      fault.warn("boot", "a safe boot: the reset button was held (or its pin is low: reset_button.pin, its wiring)")
    elseif native.md_boot_level() >= 2 then
      M.leave_safe_boot()
    end
    if cfg.boot.mode ~= "normal" and card.mode() == "normal" then
      fault.warn("boot", ("boot.mode %s: the card is not locked: SD:/data/boot.dat cannot be written (a full card?)")
                 :format(cfg.boot.mode))
    end
  end },
  { "blackbox", function() blackbox.start() end },      -- late sound said
  { "last-box", latest = "PlayingDelay", wait = "ProblemWait", function() blackbox.keep_last() end },   -- what came before a crash, to the card
  { "sdram", latest = "PlayingDelay", wait = "SDRAMWait", function(cfg) sdram.start(cfg) end },        -- the card in RAM, and let go
  { "profile", function(cfg)    -- debug.profile: the longest audio chunk
    if cfg.debug.profile then
      sched.every(1000, function()
        log("GetChunk: Maximum duration was %dus", native.md_audio_chunk_max(3))
      end)
    end
  end },
  -- the start-up performance, whole, before the main loop starts and takes
  -- the first notes: what it need not wait for is a late step
  { "performance", function()
    performance.apply_startup()
  end },
}

M.NetworkDelay = 3000           -- ms: the network started, at the latest
M.PlayingDelay = 5000           -- ms: the boot's problems shown, at the latest
M.settled = false               -- true once the boot's problems are shown (if any): the
                                -- start-up done (tests: "wait until MS require('main').settled")
M.SDRAMWait = 1500              -- ... and before the card is read into RAM (what the others write is on it then)
M.ProblemWait = 500             -- ms after the start-up performance plays (its redraw first)

-- A safe boot from level 2 has no network: nobody can reach the Pi. If nobody
-- plays it or touches it for M.SafeBootMs it restarts, and the next boot
-- is a normal one (this one ran its minute: the count is back at 0). Once
-- somebody has, it stays until it is switched off: the fault may still be there,
-- and a break between two sets is no time to go back to it. Nor if
-- the reset button asked for it.
M.SafeBootMs = 600000

function M.leave_safe_boot()
  local Points = { "ui.input", "ui.event", "midi.note_on" }
  local last, seen, task = sched.now(), midi.device_count(""), nil
  local function used()
    sched.cancel(task)
    for _, point in ipairs(Points) do hooks.off(point, used) end
    log("the safe boot is used: it stays until MiniDexed is switched off")
  end
  for _, point in ipairs(Points) do     -- (first: it only watches)
    hooks.on(point, used, { name = "safe boot", owner = false, order = -2000 })
  end
  task = sched.every(1000, function()
    local n = midi.device_count("")
    if n ~= seen then
      last, seen = sched.now(), n
    elseif sched.now() - last >= M.SafeBootMs * 1000 then
      log("a safe boot not used for %d s: a normal boot is tried", M.SafeBootMs / 1000)
      sched.cancel(task)
      card.reboot()
    end
  end)
end

-- C++ calls it once the boot has run CBootGuard::StableSeconds (60 s)
-- without a halt or Lua failing: the hook point "system.stable" runs. And if
-- there are no last good settings yet, those that ran are kept (config.keep)
function M.stable()
  if not lfs.attributes(config.LastGood) then M.keep_settings() end
  hooks.run("system.stable")
end

-- And after CBootGuard::SettledSeconds (10 min): they take the place of the last
-- good ones. (Not after the minute: a fault that comes later would find
-- itself among those that a safe boot uses.)
function M.settled_down() M.keep_settings() end

-- Not in a safe boot, which did not run the file, nor on a read-only card, nor
-- after a full reset: C++ and the hardware still have the settings of the power on
function M.keep_settings()
  if native.md_boot_level() == 0 and not card.locked() and not native.restarted then
    config.keep()
  end
end

-- SD:/lua/startup.lua, if it exists, runs before the boot steps: it may
-- change them (M.boot). An error in it is a problem
-- (fault.report) and the boot goes on.
M.StartupFile = "SD:/lua/startup.lua"

local function run_startup()
  if native.safe then
    log.warn("Safe mode: %s not run", M.StartupFile)
    return
  end
  if not config.has("scripts") then return end
  -- (one look on the card: one that is not there takes ms to look for)
  local f = io.open(M.StartupFile, "rb")
  if not f then return end
  local text, why = f:read("*a")
  f:close()
  -- (there and not read is not empty: said, as a broken one is)
  if not text then fault.report("startup.lua", "cannot be read: " .. tostring(why)) return end
  text = text:gsub("^#[^\n]*", "--")    -- (a first "#" line, as loadfile skips)
  local chunk, err = load(text, "@" .. M.StartupFile, "t")    -- (no bytecode: see scripts.lua)
  if not chunk then fault.report("startup.lua", err) return end   -- it is there, but broken
  log("Running %s", M.StartupFile)
  jit.off(chunk, true)          -- interpreted: the watchdog can stop it
  fault.call("startup.lua", chunk)
end

function M.start()
  local cfg = config.current or config.resolve({})
  local mark = native.md_boot_mark
  mark("lua main")
  fault.call("rng", require("rng").start, cfg)  -- (before startup.lua, which may draw)
  run_startup()
  for _, step in ipairs(M.boot) do
    if step.latest then once_playing(step, cfg) else fault.call("boot " .. step[1], step[2], cfg) end
    mark(step[1])
  end
  log("Lua main started")
end

-- Main loop timing, in microseconds: the longest gap between two ticks
-- (time spent outside Lua), how many gaps were over M.LongGap (ms), and
-- the longest tick
M.LongGap = 5           -- ms
M.loop = { ticks = 0, max_gap = 0, max_tick = 0, long_gaps = 0 }
local loop = M.loop
local last_end = 0

function M.reset_loop()
  loop.ticks, loop.max_gap, loop.max_tick, loop.long_gaps = 0, 0, 0, 0
end

console.add("latency", function(args)
  if args[1] == "reset" then
    midi.reset_latency()
    M.reset_loop()
    return
  end
  log("latency: %s", midi.latency_report())
  log("main loop: %d ticks, longest gap %d us (%d over %g ms), longest tick %d us",
      loop.ticks, loop.max_gap, loop.long_gaps, M.LongGap, loop.max_tick)
end, "[reset]", "note latency of the notes Lua played")

local call = fault.call

-- What each main-loop pass runs, in order: { name, fn [, wait = true] }.
-- Each runs through fault.call (its name is the fault's); a task with wait
-- is skipped while a performance is loaded or saved (in steps): the menus
-- do not redraw, and the console and the network services wait (their IP
-- address screen would be redrawn over), so the load or save looks like
-- one step from outside. A script or SD:/lua/startup.lua may add or
-- replace tasks.
-- (Each calls its module's function as it is then: one a test or a
-- script replaced is the one that runs.)
local tick_start = 0            -- this pass's start (us), for the tick hooks
M.tasks = {
  { "events", function() events.drain() end },
  { "sched", function() sched.run() end },      -- timed tasks (sched.lua)
  { "tempo", function() tempo.run() end },      -- tasks timed in beats, MIDI clock out (tempo.lua)
  { "modmatrix", function() modmatrix.run() end },      -- modulation (modmatrix.lua)
  { "performance", function() performance.tick() end },
  { "cores", function() for _, c in ipairs(cores.list) do if c.tick then c.tick() end end end }, -- what a voice needs, got ready
  { "ui", function() ui.tick() end },
  { "tick", function()          -- the scripts' tick hooks
    if hooks.lists.tick then hooks.run("tick", tick_start) end
  end },
  { "learn", function() learn.tick() end },     -- a learning that is due
  { "menu", function() menu.tick() end, wait = true },
  { "net", function() net.tick() end, wait = true },
  { "live", function() live.poll() end, wait = true },  -- scripts sent over FTP (live.lua)
  { "scripts", function() scripts.poll() end, wait = true },    -- failed replacements undone
  { "osc", function() osc.poll() end, wait = true },    -- OSC over UDP (osc.lua)
  { "console", function() console.poll() end, wait = true },
  { "display", function() display.flush() end },        -- a write that waited for the display
  { "collector", function() collector.tick() end },     -- Lua's garbage, a little at a time (last: what this pass made)
}

local function is_busy() return performance.busy() end

function M.interrupted(owner)
  local who = hooks.current
  hooks.current = owner
  call("sched", sched.recover)
  call("midi", midi.recover)
  call("logging", logging.recover)
  if who and who ~= owner then call("scripts", scripts.stopped, who) end
end

function M.tick()
  local t0 = tonumber(native.md_clock_us())
  if last_end > 0 then
    local gap = t0 - last_end
    if gap > loop.max_gap then loop.max_gap = gap end
    if gap > M.LongGap * 1000 then loop.long_gaps = loop.long_gaps + 1 end
  end
  tick_start = t0
  local busy = nil              -- performance.busy(), asked once a pass
  local owner = hooks.current   -- (nil, but in a test that runs a pass)
  for _, task in ipairs(M.tasks) do
    if task.wait and busy == nil then
      local ok, b = call("performance", is_busy)
      busy = ok and b or false
    end
    if not (task.wait and busy) then
      local ok = call(task[1], task[2])
      if not ok or hooks.current ~= owner then M.interrupted(owner) end
    end
  end
  last_end = tonumber(native.md_clock_us())
  loop.ticks = loop.ticks + 1
  local d = last_end - t0
  if d > loop.max_tick then loop.max_tick = d end
end

return M
