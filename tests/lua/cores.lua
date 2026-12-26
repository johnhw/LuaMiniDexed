-- Test of the choice of a synth core (cores.lua; the menus' Synth). Run with the console command "test cores".
--
-- In a folder of its own in place of the card's, with the restart faked: the cores there are, by their
-- kernels' names; one chosen: tryboot.txt, and config.txt as it was; the trial kept (config.txt
-- names it, in one sector, the rest as it was) or not (it did not start; it stopped); back to the DX7's; a
-- safe boot; the texts of config.txt: with no end of line, as long as a sector, the block cut short. The
-- menu's item. (What the firmware does with them only a Pi shows: notes/testing.md.)

local card = require "card"
local config = require "config"
local core = require "synthcore"
local cores = require "cores"
local datafile = require "datafile"
local fault = require "fault"
local lfs = require "lfs"
local N = require "native"
local sched = require "sched"
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local h, failed = hash.new(), 0
  local function check(ok, what, more)
    h:add(what .. (ok and " ok" or " FAILED"))
    if not ok then
      failed = failed + 1
      log(("FAILED %s: %s"):format(what, tostring(more)))
    end
  end
  local root, seconds, name, reboot, locked = cores.Root, cores.TrialSeconds, core.Name, card.reboot_trial, card.locked
  local problems = fault.problem_count
  local rebooted, firmware = 0, true
  card.reboot_trial = function() rebooted = rebooted + 1 return firmware end
  cores.Root, cores.TrialSeconds = "SD:/test/cores/", 0.05
  lfs.mkdirs("SD:/test/cores")
  local base = cores.Kernels[config.platform.Model]
  local function path(f) return cores.Root .. f end
  local Config = "[all]\nboot_delay=0\n\n[pi4]\nkernel=kernel8-rpi4.img\n"
  local function put(f, text)
    local x = assert(io.open(path(f), "wb"))
    x:write(text)
    x:close()
  end
  for _, f in ipairs { base .. ".img", base .. "-sid.img", base .. "-SAMPLER.IMG", base .. "-try.img", "kernel9-x.img", base .. "-a-b.img" } do put(f, "x") end
  put("config.txt", Config)
  os.remove(path("tryboot.txt"))
  local function names()
    local t = {}
    for _, x in ipairs(cores.list()) do t[#t + 1] = (x.now and "*" or "") .. x.name .. "=" .. x.label end
    return table.concat(t, " ")
  end
  local function kernel()               -- (the last line that names one, as the firmware takes it)
    local last
    for k in datafile.read(path("config.txt")):gmatch("\nkernel=([^\n]+)") do last = k end
    return last
  end
  local function wait(ms)
    local limit = N.md_clock_us() + ms * 1000
    while N.md_clock_us() < limit do N.md_watchdog_kick() sched.run() end
  end

  core.Name = "dexed"
  check(names() == "*dexed=" .. core.spec.label .. " sid=Quad SID sampler=Sampler", "the cores there are", names())
  check(not cores.choose("dexed") and not cores.choose("moog") and rebooted == 0, "refused")
  card.locked = function() return true end
  check(not cores.choose("sid") and rebooted == 0, "refused: a read-only card")
  card.locked = locked
  firmware = false
  check(not cores.choose("sid") and lfs.attributes(path("tryboot.txt")) == nil, "refused: no trial in the firmware")
  firmware = true
  check(cores.choose("sid") and rebooted == 2, "chosen")
  local try = datafile.read(path("tryboot.txt"))
  check(try:find("kernel=" .. base .. "-sid.img", 1, true) and try:find(Config, 1, true) and datafile.read(path("config.txt")) == Config,
        "tryboot.txt has it, config.txt is as it was")

  -- it did not start: the old one is back
  cores.start(0)
  check(fault.problem_count == problems + 1 and lfs.attributes(path("tryboot.txt")) == nil and datafile.read(path("config.txt")) == Config,
        "it did not start: said")
  cores.start(0)
  check(fault.problem_count == problems + 1, "once")

  -- it did
  cores.choose("sid")
  core.Name = "sid"
  cores.start(0)
  check(kernel() == "kernel8-rpi4.img", "not kept at once")
  wait(150)
  check(kernel() == base .. "-sid.img" and lfs.attributes(path("tryboot.txt")) == nil, "kept", kernel())
  local kept = datafile.read(path("config.txt"))
  check(kept:sub(1, #Config) == Config and names():find("*sid", 1, true), "the rest as it was")
  cores.start(0)
  wait(100)
  check(datafile.read(path("config.txt")) == kept, "the next start: nothing")
  -- another, then the DX7's: the same length, the same place, and one sector only
  local at = kept:find("# LuaMiniDexed", 1, true) - 1
  for _, to in ipairs { "sampler", "dexed", "sid" } do
    cores.choose(to)
    core.Name = to
    cores.start(0)
    wait(100)
    local now = datafile.read(path("config.txt"))
    check(#now == #kept and now:sub(1, at) == kept:sub(1, at)
          and kernel() == base .. (to == "dexed" and "" or "-" .. to) .. ".img", "then " .. to, kernel())
  end
  -- it stops time after time
  core.Name = "sid"
  cores.start(1)
  check(kernel() == base .. "-sid.img", "a first safe boot: it stays")
  cores.start(2)
  check(kernel() == base .. ".img" and fault.problem_count == problems + 2, "a second: the DX7's")

  -- texts of config.txt
  local good = true
  for n = 0, 1100 do
    local text = ("x"):rep(n)
    local new, from = cores.with(text, "sid")
    local again, from2 = cores.with(new, "sampler")
    if #new ~= #again or from ~= from2 or math.floor(from / 512) ~= math.floor((#new - 1) / 512) or new:sub(1, n) ~= text
       or cores.with(again, "sid") ~= new then good = n end
    N.md_watchdog_kick()
  end
  check(good == true, "the block in one sector, whatever comes before", good)
  local new, from = cores.with(Config, "sid")
  check(cores.with(new:sub(1, from + 90), "sid") == new, "a block cut short is made again")
  check(cores.with(new .. "gpu_mem=32\n", "dexed"):sub(-11) == "gpu_mem=32\n", "what was put after it stays")

  core.Name = name
  cores.Root, cores.TrialSeconds, card.reboot_trial = root, seconds, reboot
  check(#cores.list() >= 1, "the card's own")
  lfs.each("SD:/test/cores", function(f) os.remove("SD:/test/cores/" .. f) end)
  lfs.rmdir("SD:/test/cores")
  log(("hash %s"):format(h:hex()))
  return failed == 0
end

return M
