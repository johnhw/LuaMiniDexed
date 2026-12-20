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

-- A card can stall a write for a second: that is not Lua stuck. After each
-- file operation the watchdog's time starts again (lua.watchdog_stop is
-- for code that computes too long), so a slow card does not stop the code
-- that writes, or code after it (so before the other modules load).
local traceback = debug.traceback  -- (a script may set the global debug to anything)
local native = require "native"
do
  local kick = native.md_watchdog_kick
  local function after(...) kick() return ... end
  for _, name in ipairs { "remove", "rename" } do
    local fn = os[name]
    os[name] = function(...) return after(fn(...)) end
  end
  local open = io.open
  local file
  io.open = function(...)
    local f, err, code = open(...)
    kick()
    if f and not file then
      file = getmetatable(f).__index
      for _, name in ipairs { "write", "read", "close", "flush", "seek" } do
        local fn = file[name]
        file[name] = function(...) return after(fn(...)) end
      end
    end
    return f, err, code
  end
end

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
local net = require "net"
local hooks = require "hooks"
local scripts = require "scripts"
local fault = require "fault"
local sched = require "sched"
local tempo = require "tempo"
local modmatrix = require "modmatrix"
local live = require "live"
local osc = require "osc"
local cpuguard = require "cpuguard"
local datafile = require "datafile"
local lfs = require "lfs"
local logging = require "logging"
local screen = require "screen"
local screenui = require "screenui"
local tuning = require "tuning"
-- (no prefix: tools/deploy.py and the tests look for "Lua main started",
-- "Safe mode" and "restored")
local log = require("util").logger()
-- Demo is required where used: the boot does not load it.

local M = {}

-- lua.restore_modules: each built-in module whose file is not in SD:/lua/
-- at all is written there, as the release has it (lua/embed.py --sd), to
-- be edited; files that are there, changed or not, are left alone. If none
-- was there, SD:/lua/BUILD is written too. Returns how many were written.
function M.restore_modules()
  local ffi = require "ffi"
  local root = "SD:/lua"
  lfs.mkdir(root)
  local written, count = 0, 0
  local i = 0
  while true do
    local cname = native.md_lua_builtin_name(i)
    if cname == nil then break end
    local name = ffi.string(cname)
    local path = root .. "/" .. name:gsub("%.", "/") .. ".lua"
    count = count + 1
    if not lfs.attributes(path) then
      local dir = root
      for part in name:gmatch("([^.]+)%.") do   -- foo.bar: SD:/lua/foo/
        dir = dir .. "/" .. part
        lfs.mkdir(dir)
      end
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
  if written == count and not lfs.attributes(root .. "/BUILD") then
    datafile.write(root .. "/BUILD", ffi.string(native.md_lua_build()) .. "\n")
  end
  return written
end

-- modules = { name = { Constant = value, ... } }: each module's constant
-- (an M.Name field of the same type) set, others warned of
function M.set_constants(modules)
  for name, fields in pairs(modules or {}) do
    local ok, mod = pcall(require, name)       -- (a name in the settings: may be wrong)
    if not ok or type(mod) ~= "table" then
      local why = "no such module"
      if not ok and not tostring(mod):find("not found", 1, true) then
        why = tostring(mod):match("^[^\n]*")     -- (one that fails as it loads)
      end
      fault.warn("minidexed.lua", ("modules.%s: %s"):format(tostring(name), why))
    else
      for k, v in pairs(fields) do
        if type(k) == "string" and k:match("^%u") and type(mod[k]) == type(v)
           and type(v) ~= "function" then
          mod[k] = v
        else
          fault.warn("minidexed.lua", ("modules.%s.%s: not a constant of that module, or not "
                     .. "its type"):format(name, tostring(k)))
        end
      end
    end
  end
end

-- screen.dashboard: the script that lays the screen out (scripts.choose),
-- none without a screen; one that cannot be loaded is a problem, and the
-- screen stays as screen.panes has it
function M.dashboard(cfg)
  local name = screen.size() > 0 and cfg.screen.dashboard or ""
  local ok, err = scripts.choose("screen.dashboard", name)
  if not ok then fault.warn("screen.dashboard", err) end
end

-- The start-up sequence. C++ has read the settings (config.lua) and made
-- the hardware objects: the sound device, the display, the MIDI devices;
-- it set none of the state. Each step is { name, function(cfg) }, run in
-- order (each a boot mark: the console's boot command lists them);
-- SD:/lua/startup.lua may add, remove or replace steps before they run.
M.boot = {
  { "log", function(cfg)                -- debug.log; then the build
    logging.set_level(cfg.debug.log)
    local ok, b = pcall(require, "buildinfo")   -- (made at build time)
    if ok and type(b) == "table" then
      log("MiniDexed %s (%s, %s)", b.describe or "?", (b.sha or "?"):sub(1, 12), b.date or "?")
    end
  end },
  { "constants", function(cfg)  -- modules: module constants (before the steps that use them)
    M.set_constants(cfg.modules)
  end },
  -- HDMI: the rate, the log's colours, the layout (the splash came before:
  -- screen.boot_splash)
  { "screen", function(cfg)
    screen.configure(cfg)
    screenui.configure(cfg)     -- (blanked when no one is at it)
  end },
  { "restore", function(cfg)    -- lua.restore_modules (not in safe mode)
    if cfg.lua.restore_modules and not MINIDEXED_SAFE then
      M.restore_modules()
    end
  end },
  { "state", function(cfg)      -- the TGs' state; loads the voice banks
    synth.start(cfg)
  end },
  { "midi", function(cfg)               -- all MIDI, from every device
    midi.start(cfg)
  end },
  { "controls", function(cfg)   -- the buttons and encoders (controls)
    ui.start(cfg)
  end },
  { "menu", function(cfg)
    menu.start(cfg)
  end },
  { "learn", function(cfg)      -- the CCs learnt before
    learn.start(cfg)
  end },
  { "tempo", function(cfg)      -- tempo, MIDI clock
    tempo.configure(cfg)
  end },
  { "performances", function(cfg)       -- the banks and the start-up performance's file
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
  { "dashboard", function(cfg)  -- screen.dashboard: a script lays the screen out
    M.dashboard(cfg)
    config.on_change("screen.dashboard", M.dashboard)
  end },
  { "performance", function()   -- the start-up performance (in steps)
    performance.apply_startup()
  end },
  { "network", function(cfg)    -- once the start-up performance plays: USB
    -- and Wi-Fi take a second each to start, which would hold up the
    -- first notes. USB first (the Pi 3's Ethernet is on USB). Without
    -- a performance applied, after M.NetworkDelay ms.
    local started = false
    osc.configure(cfg)          -- (it opens its port once the network is up)
    local function start()
      if started then return end
      if native.md_usb_started() == 0 then
        native.md_usb_start()           -- after this tick
        sched.after(1, start).keep = true       -- (each of MiniDexed's own tasks
        return                                  -- is kept through a System Reset)
      end
      started = true
      net.start(cfg)
    end
    hooks.on("performance.applied", start)
    sched.after(M.NetworkDelay, start).keep = true
  end },
  { "console", function()
    console.start()
  end },
  { "demo", function(cfg)               -- debug.demo: a scale until a note on
    if cfg.debug.demo then
      require("demo").start()
    end
  end },
  { "cpuguard", function(cfg)   -- engine.cpu_guard: fewer notes while the CPU is slowed
    cpuguard.configure(cfg)
  end },
  { "problems", function()      -- what went wrong, without a serial console
    -- (fault.problems: a setting, a performance or a script not
    -- valid): once the start-up performance plays (or after
    -- M.ProblemDelay ms), the log is written to the card
    -- (logging.File) and the display says how many, and the first
    local shown, show = false, nil
    local function applied() sched.after(M.ProblemWait, show).keep = true end
    show = function()
      if shown then return end
      shown = true
      hooks.off("performance.applied", applied)
      if fault.problem_count == 0 then return end
      logging.save()
      menu.show_problems()
    end
    hooks.on("performance.applied", applied)
    sched.after(M.ProblemDelay, show).keep = true
  end },
  { "last-good", function()     -- the settings file that ran kept (config.keep),
    -- once the start-up performance plays (or after M.ProblemDelay ms):
    -- reading the copy would hold up the boot
    local kept = false
    local function keep()
      if kept then return end
      kept = true
      hooks.off("performance.applied", keep)
      config.keep()
    end
    hooks.on("performance.applied", keep)
    sched.after(M.ProblemDelay, keep).keep = true
  end },
  { "profile", function(cfg)    -- debug.profile: the longest audio chunk
    if cfg.debug.profile then
      sched.every(1000, function()
        log("GetChunk: Maximum duration was %dus", native.md_audio_chunk_max(0))
      end).keep = true
    end
  end },
}

M.NetworkDelay = 3000           -- ms
M.ProblemDelay = 5000           -- ms: the boot's problems shown, at the latest
M.ProblemWait = 500             -- ms after the start-up performance plays (its redraw first)

-- SD:/lua/startup.lua, if it exists, runs before the boot steps: it may
-- change them (M.boot). An error in it is logged and the boot goes on.
M.StartupFile = "SD:/lua/startup.lua"

local function run_startup()
  if rawget(_G, "MINIDEXED_SAFE") then
    log.warn("Safe mode: %s not run", M.StartupFile)
    return
  end
  -- (one look on the card: one that is not there takes ms to look for)
  local f = io.open(M.StartupFile, "rb")
  if not f then return end
  local text = f:read("*a")
  f:close()
  text = (text or ""):gsub("^#[^\n]*", "--")    -- (a first "#" line, as loadfile skips)
  local chunk, err = load(text, "@" .. M.StartupFile)
  if not chunk then log.error("%s", err) return end       -- it is there, but broken
  log("Running %s", M.StartupFile)
  jit.off(chunk, true)          -- interpreted: the watchdog can stop it
  local ok, run_err = xpcall(chunk, traceback)
  if not ok then log.error("%s", run_err) end
end

function M.start()
  local cfg = config.current or config.resolve({})
  local mark = native.md_boot_mark
  mark("lua main")
  run_startup()
  for _, step in ipairs(M.boot) do
    fault.call("boot " .. step[1], step[2], cfg)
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
  { "ui", function() ui.tick() end },
  { "tick", function()          -- the scripts' tick hooks
    if hooks.lists.tick then hooks.run("tick", tick_start) end
  end },
  { "learn", function() learn.tick() end },     -- a learning that is due
  { "menu", function() menu.tick() end, wait = true },
  { "net", function() net.tick() end, wait = true },
  { "live", function() live.poll() end, wait = true },  -- scripts sent over FTP (live.lua)
  { "osc", function() osc.poll() end, wait = true },    -- OSC over UDP (osc.lua)
  { "console", function() console.poll() end, wait = true },
  { "display", function() display.flush() end },        -- a write that waited for the display
}

local function is_busy() return performance.busy() end

function M.tick()
  local t0 = tonumber(native.md_clock_us())
  if last_end > 0 then
    local gap = t0 - last_end
    if gap > loop.max_gap then loop.max_gap = gap end
    if gap > M.LongGap * 1000 then loop.long_gaps = loop.long_gaps + 1 end
  end
  tick_start = t0
  local busy = nil              -- performance.busy(), asked once a pass
  for _, task in ipairs(M.tasks) do
    if task.wait and busy == nil then
      local ok, b = call("performance", is_busy)
      busy = ok and b or false
    end
    if not (task.wait and busy) then call(task[1], task[2]) end
  end
  last_end = tonumber(native.md_clock_us())
  loop.ticks = loop.ticks + 1
  local d = last_end - t0
  if d > loop.max_tick then loop.max_tick = d end
end

return M
