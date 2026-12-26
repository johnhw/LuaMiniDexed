-- cores.lua: the synth cores on the card, and a restart into another (the menus' Synth, the console's core).
--
-- A synth core is a kernel. The one of this Pi's usual name (kernel8-rpi4.img on a Pi 4) is the DX7's;
-- another's has its core's name after it (kernel8-rpi4-sid.img), and is there to be chosen.
--
--   cores.list()        those there are for this Pi, the DX7's first: { { name = "sid", label = "SID",
--                       file = "kernel8-rpi4-sid.img", now = true (the one playing) }, ... }
--   cores.choose(name)  restarts into it: nil and why, if it cannot
--   cores.start(level)  at the boot (level: a safe boot's): what became of the one chosen
--
-- A core chosen is tried first: the firmware boots it once (its tryboot flag), from tryboot.txt, a
-- copy of config.txt that names it. Once it has run M.TrialSeconds it is written into config.txt, and
-- is what the Pi starts with from then on. If it hangs, stops or is turned off before
-- that, the Pi starts with the one from before, and says so. A Pi whose firmware knows
-- no such flag does the same.
--
-- config.txt gets a block at its end, with the line that names the kernel and a comment to fill it up to
-- a fixed length, within one sector of the card: a change of it is one sector written, so a
-- power cut leaves the old line or the new. A second safe boot (bootguard.h) puts the DX7's back.

local card = require "card"
local config = require "config"
local core = require "synthcore"
local datafile = require "datafile"
local fault = require "fault"
local lfs = require "lfs"
local sched = require "sched"
local log = require("util").logger("cores")

local M = {}

M.Root = "SD:/"
M.TrialSeconds = 20
M.SafeLevel = 2                 -- the safe boot that puts the DX7's back
-- The kernels' names by the Pi's model, and its sections in config.txt
M.Kernels = { "kernel", "kernel7", "kernel8", "kernel8-rpi4", "kernel_2712" }
M.Sections = { { "pi1", "pi0" }, { "pi2" }, { "pi3", "pi02" }, { "pi4" }, { "pi5" } }
M.Labels = { dexed = "DX7", square = "Pulse wave", sid = "SID", sampler = "Sampler", pad = "Pad" }
M.Default = "dexed"

local Sector = 512
local Head = "# LuaMiniDexed: the synth core chosen in its menus. Leave these lines as they are\n"
local Trial = "# LuaMiniDexed: trial of "
local BlockSize = 260           -- (the longest: two sections, and names of 24)

local function base() return M.Kernels[config.platform.Model] end
local function file_of(name)
  return base() .. (name == M.Default and "" or "-" .. name) .. ".img"
end
local function label_of(name)
  return name == core.Name and core.spec.label or M.Labels[name] or name
end

function M.list()
  local first = base()
  if not first then return {} end
  local found = {}
  lfs.each(M.Root, function(entry)
    local name = entry:lower()
    if name == first .. ".img" then found[M.Default] = true
    elseif name:sub(1, #first + 1) == first .. "-" then
      local own = name:sub(#first + 2):match("^([%w_]+)%.img$")
      -- (kernel8's: not the Pi 4's kernel8-rpi4.img, nor a kernel on trial from a computer)
      if own and own ~= "try" and own ~= "rpi4" then found[own] = true end
    end
  end)
  found[core.Name] = true
  local list = {}
  for name in pairs(found) do
    list[#list + 1] = { name = name, label = label_of(name), file = file_of(name), now = name == core.Name or nil }
  end
  table.sort(list, function(a, b)
    if (a.name == M.Default) ~= (b.name == M.Default) then return a.name == M.Default end
    return a.label < b.label
  end)
  return list
end

---------------------------------------------------------------------------
-- config.txt

-- The block that names the kernel, always BlockSize long
local function block(name)
  local t = { Head }
  for _, section in ipairs(M.Sections[config.platform.Model]) do
    t[#t + 1] = ("[%s]\nkernel=%s\n"):format(section, file_of(name))
  end
  t[#t + 1] = "[all]\n"
  local text = table.concat(t)
  return text .. "#" .. ("."):rep(BlockSize - #text - 2) .. "\n"
end

-- config.txt's text with name's kernel in it, and where the block is (from 0). A text without one gets it at
-- its end, after a comment that puts it within a sector
local function with(text, name)
  local at = text:find(Head, 1, true)
  if at and #text >= at - 1 + BlockSize and text:byte(at - 1 + BlockSize) == 10 then
    return text:sub(1, at - 1) .. block(name) .. text:sub(at + BlockSize), at - 1
  end
  if at then text = text:sub(1, at - 1) end     -- (cut short by an editor: made again)
  if #text > 0 and text:sub(-1) ~= "\n" then text = text .. "\n" end
  local left = Sector - #text % Sector
  if left < BlockSize then text = text .. "#" .. ("."):rep(left - 2) .. "\n" end
  return text .. block(name), #text
end
M.with = with                   -- (for its test)

local function write_config(name)
  local path = M.Root .. "config.txt"
  local text, why = datafile.read(path)
  if not text then return nil, why end
  local new, at = with(text, name)
  if new == text then return true end
  if #new ~= #text or math.floor(at / Sector) ~= math.floor((at + BlockSize - 1) / Sector) then
    return datafile.write(path, new)            -- (the first time: the block is new)
  end
  local f
  f, why = io.open(path, "r+b")
  if not f then return nil, why end
  local ok
  ok, why = f:seek("set", at)
  if ok then ok, why = f:write(new:sub(at + 1, at + BlockSize)) end
  local closed, close_why = f:close()
  if not ok or not closed then return nil, why or close_why end
  return true
end

---------------------------------------------------------------------------

function M.choose(name)
  if name == core.Name then return nil, label_of(name) .. " is playing" end
  local there
  for _, x in ipairs(M.list()) do if x.name == name then there = x end end
  if not there then return nil, ("no synth %s on the card"):format(tostring(name)) end
  if card.locked() then return nil, "the SD card is read-only (boot.mode)" end
  local text, why = datafile.read(M.Root .. "config.txt")
  if not text then return nil, why end
  local ok
  ok, why = datafile.write(M.Root .. "tryboot.txt", Trial .. name .. "\n" .. with(text, name))
  if not ok then return nil, why end
  log("restarting into %s (%s)", name, there.file)
  if not card.reboot_trial() then
    os.remove(M.Root .. "tryboot.txt")
    return nil, "this Pi's firmware cannot try a kernel"
  end
  return true
end

function M.start(level)
  local path = M.Root .. "tryboot.txt"
  local f = io.open(path, "rb")
  local first = f and f:read("*l")
  if f then f:close() end
  local name = first and first:sub(1, #Trial) == Trial and first:sub(#Trial + 1):match("^[%w_]+")
  if (level or 0) >= M.SafeLevel and core.Name ~= M.Default and not card.locked() then
    local ok, why = write_config(M.Default)
    fault.warn("cores", ok and ("%s stopped time after time: the next start is with the DX7"):format(label_of(core.Name)) or why)
    if name then os.remove(path) end
    return
  end
  if not name or card.locked() then return end
  if name ~= core.Name then
    os.remove(path)
    fault.warn("cores", ("%s did not start, or was turned off within %d s: %s again"):format(label_of(name), M.TrialSeconds,
      label_of(core.Name)))
    return
  end
  log("%s on trial: kept if it runs %d s", name, M.TrialSeconds)
  local task = sched.after(M.TrialSeconds * 1000, function()
    local ok, why = write_config(name)
    if not ok then return fault.warn("cores", "not kept: config.txt: " .. tostring(why)) end
    os.remove(path)
    log("%s is what this Pi starts with now", name)
  end)
  task.keep = true
end

return M
