-- See card.sh. Argument: the repository
-- lualint: globals print (what the modules print is left out)
local repo = arg[1]
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua"
print = function() end

local failed = 0
local function check(label, ok)
  if not ok then
    failed = failed + 1
    io.stderr:write("card: " .. label .. ": FAILED\n")
  end
end

-- What they ask, made up
local did = {}                          -- what was done, in order
local function note(what) return function(...) did[#did + 1] = table.concat({ what, ... }, " ") end end
local clock, tasks = 0, {}
local boot = { level = 0, locked = false, devices = 1 }
package.loaded.native = {
  md_boot_mode = function() return 0 end,
  md_card_locked = function() return boot.locked and 1 or 0 end,
  md_sdram_state = function() return boot.sdram or 0 end,
  md_boot_level = function() return boot.level end,
  md_reboot = note "reboot",
  md_reboot_as = note "reboot as",
  constants = { RebootLatest = 330 },
}
package.loaded.sched = {
  now = function() return clock end,
  every = function(ms, fn)
    local t = { ms = ms, fn = fn, at = clock + ms * 1000 }
    tasks[#tasks + 1] = t
    return t
  end,
  cancel = function(t) t.gone = true end,
}
package.loaded.sched.own = package.loaded.sched
package.loaded.fault = { call = function(_, fn, ...) return pcall(fn, ...) end }
package.loaded.net = { goodbye = note "goodbye" }
package.loaded.display = { message = function(a, b, c) did[#did + 1] = table.concat({ a, b, c }, " ") end }
local saving, busy = false, false
package.loaded.record = { status = function() return { saving = saving } end }
package.loaded.performance = { busy = function() return busy end }

local function run(seconds)             -- so long, a tenth at a time
  for _ = 1, seconds * 10 do
    clock = clock + 100000
    for i = #tasks, 1, -1 do
      local t = tasks[i]
      if t.gone then table.remove(tasks, i) elseif clock >= t.at then t.at = clock + t.ms * 1000 t.fn() end
    end
  end
end
local function done()                   -- what was done since the last look
  local text = table.concat(did, ", ")
  did = {}
  return text
end

local card = require "card"

-- A reboot, and a recording or a performance being saved
check("nothing being saved: at once", card.reboot() and done() == "goodbye, reboot")
package.loaded.venue = { finish = function() busy = true end }  -- (a change that waits to be saved: it is now)
check("a change of the venue EQ is saved first", card.reboot() and done() == "Restart Saving first a file")
package.loaded.venue, busy = nil, false
run(1)
check("... then it reboots", done() == "goodbye, reboot")
run(400)
check("into a mode", card.reboot("iron", 5) and done() == "goodbye, reboot as 2 5")
check("no such mode", card.reboot("steel") == nil and card.reboot("iron", 1.5) == nil and done() == "")
saving = {}
check("a recording being saved: true, and why it waits", card.reboot("normal") == true
  and done() == "Restart Saving first a recording")
run(60)
check("... it waits", done() == "")
saving = false
run(1)
check("... and reboots once, into that mode", done() == "goodbye, reboot as 0 0")
run(400)
check("... only once", done() == "")
busy = true
card.reboot_asked()                     -- (C++: over MIDI, FTP, by the button)
check("a performance too", done() == "Restart Saving first a file")
card.reboot_asked()
check("asked again: at once", done() == "goodbye, reboot")
run(400)
check("... and not again", done() == "")
card.reboot()
done()
run(card.RebootWait - 1)
check("a save without end: waited for", done() == "")
run(2)
check("... so long at most", done() == "goodbye, reboot")
busy = false
package.loaded.record.status = function() error "broken" end
check("no answer: at once", card.reboot() and done() == "goodbye, reboot")

-- main.lua's part of the boot-loop guard. (All that it loads is a stand-in that takes any call)
local Any = { __index = function() return function() end end }
local real = { card = true, util = true, sched = true, native = true, ffi = true, fault = true }
local hooked = {}
package.loaded.hooks = setmetatable({
  on = function(point, fn) hooked[point] = fn end,
  off = function(point) hooked[point] = nil end,
  run = note "hook",
}, Any)
package.loaded.screen = setmetatable({ size = function() return 0 end }, Any)
package.loaded.midi = setmetatable({ device_count = function() return boot.devices end }, Any)
package.loaded.config = setmetatable({ keep = note "kept", LastGood = "last" }, Any)
local there = false
package.loaded.lfs = setmetatable({ attributes = function(p) return p == "last" and there end }, Any)
local source = assert(io.open(repo .. "/src/lua/main.lua")):read("*a")
for name in source:gmatch('require "([%w_.]+)"') do
  if not real[name] and not package.loaded[name] then package.loaded[name] = setmetatable({}, Any) end
end
package.loaded.native.restarted = false
local main = require "main"

main.stable()
check("a minute: the settings kept if there are no last good ones", done() == "kept, hook system.stable")
there = true
main.stable()
check("... else not", done() == "hook system.stable")
main.settled_down()
check("10 minutes: kept", done() == "kept")
for what, set in pairs { ["a safe boot"] = { level = 1 }, ["a locked card"] = { locked = true } } do
  there = false
  for k, v in pairs(set) do boot[k] = v end
  main.stable()
  main.settled_down()
  check(what .. ": never", done() == "hook system.stable")
  boot.level, boot.locked = 0, false
end
package.loaded.native.restarted = true
main.stable()
main.settled_down()
check("after a full reset: never (C++ has the old ones)", done() == "hook system.stable")

local Wait = main.SafeBootMs / 1000
main.leave_safe_boot()
run(Wait - 5)
check("a safe boot nobody uses", done() == "")
boot.devices = 2
run(Wait - 5)
check("... a device plugged in: longer", done() == "")
run(10)
check("... restarts", done() == "goodbye, reboot")
run(3 * Wait)
check("... once", done() == "")
for _, point in ipairs { "ui.input", "ui.event", "midi.note_on" } do
  main.leave_safe_boot()
  run(Wait - 5)
  hooked[point]()
  check(point .. ": the hooks go", next(hooked) == nil)
  run(5 * Wait)
  check(point .. ": used once, it stays", done() == "")
end

io.write(("card: %s\n"):format(failed == 0 and "reboots, last good settings and safe boots as they should be"
  or failed .. " failed"))
os.exit(failed == 0 and 0 or 1)
