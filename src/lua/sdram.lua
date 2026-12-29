-- sdram.lua: the SD card in RAM (the setting boot.sdram; docs/configuring.md, The card in RAM).
--
--   sdram.start(cfg)     the boot step: loads what matters of the card, a part in each pass of the
--                        main loop, while it plays; then the card is let go, and all files are
--                        read and written in RAM. If they do not fit, the card is used on, and a problem says so
--   sdram.status()       { state = "off", "loading" or "on", held = , room = (what it can still take),
--                        unwritten = (what the card has not yet), in KB, total = , done = (loading) }
--   sdram.text()         that as a few words: "in RAM, 12 KB not on the card"
--   sdram.sync([done])   writes to the card what has changed: true, or nil and why it cannot be asked
--                        for (a mode whose card is read-only). After the saves asked for before it. The
--                        display and the log say how it went; then done(true), or done(nil, why)
--   sdram.left(path)     true if that file is not to be loaded (SD:/kernel8.img)
--
-- C++ does it below FatFs, by sectors (src/support/ramcard.h), so nobody else has to know. This names what is
-- loaded, folder by folder. What is written meanwhile goes to the card, or is refused, as without it.

local native = require "native"
local card = require "card"
local config = require "config"
local display = require "display"
local fault = require "fault"
local jobs = require "jobs"
local lfs = require "lfs"
local ffi = require "ffi"
local util = require "util"
local sched = require("sched").own
local log = util.logger("sdram")

local M = {}

-- What is of no use once MiniDexed runs: Lua patterns for the path from the card's root, in lower case.
-- (A file left out is in the listings still, and can be written whole; not read.) The Wi-Fi's firmware/ is loaded
M.LeaveOut = { "^kernel[^/]*%.img$", "^start[^/]*%.elf$", "^fixup[^/]*%.dat$", "^bootcode%.bin$", "^[^/]*%.dtb$",
  "^overlays/", "^recordings/", "%.md%-tmp$" }
M.Sectors = 64                  -- read at once (32 KB: about 3 ms; so a pass, and a note, waits 5 at the most)
M.KeepFree = 0.25               -- of the memory for large blocks: for recordings and samples, and for what is written

local progress = {}             -- { total = , done = }, in KB, while it loads

function M.left(path)
  local name = path:gsub("^%w+:/*", ""):lower()
  local own = config.get("record.path")      -- (record.naming "custom")
  if type(own) == "string" and own:match("%S") then
    own = own:gsub("^[/\\]+", ""):gsub("[/\\]+$", ""):lower()
    if name:sub(1, #own + 1) == own .. "/" then return true end
  end
  for _, pattern in ipairs(M.LeaveOut) do
    if name:find(pattern) then return true end
  end
  return false
end

local States = { [0] = "off", "loading", "on" }

function M.status()
  return { state = States[native.md_sdram_state()], held = native.md_sdram_kb(0), room = native.md_sdram_kb(1),
    unwritten = native.md_sdram_kb(2), total = progress.total, done = progress.done }
end

local function size_text(kb)
  if kb < 1024 then return ("%d KB"):format(kb) end
  return ("%.1f MB"):format(kb / 1024)
end

function M.text()
  local s = M.status()
  if s.state == "off" then return "in use" end
  if s.state == "loading" then
    return s.total and ("loading, %d %%"):format(100 * s.done / math.max(s.total, 1)) or "loading"
  end
  if s.unwritten == 0 or card.mode() ~= "normal" then return "in RAM" end
  return ("in RAM, %s not on the card"):format(size_text(s.unwritten))
end

-- A folder's or file's sectors (step: a pass ends in it, once it has taken its time): how many KB were read; or nil, why, and FatFs's error
local function hold(path, step)
  local kb = native.md_sdram_hold(path)
  if kb < 0 then return nil, ("%s: %s"):format(path, lfs.error_text(-kb)), -kb end
  local sectors = 0
  while true do
    while native.md_card_busy() ~= 0 do coroutine.yield() end   -- (another task's transfer: FTP's)
    local n = native.md_sdram_step(M.Sectors)
    if n < 0 then return nil, n == -2 and "no memory" or "the SD card failed, or was changed" end
    if n == 0 then return sectors / 2 end
    sectors = sectors + n
    step()
  end
end

-- All folders (first: their names are then read from RAM), and the files to load: { path, KB of memory }
local function look(step)
  local folders, files, kb = { "SD:/" }, {}, 0
  local i = 1
  while folders[i] do
    local dir = folders[i]
    local ok, why = hold(dir, step)
    if not ok then return nil, why end
    local base = dir:gsub("/$", "")
    ok, why = lfs.each(dir, function(name, attrs)
      if name == "." or name == ".." then return end
      local path = base .. "/" .. name
      if attrs.mode == "directory" then
        folders[#folders + 1] = path
      elseif attrs.size > 0 and not M.left(path) then
        files[#files + 1] = path
        kb = kb + math.ceil(attrs.size / 4096) * 4 + 4
      end
    end, step)
    if not ok then return nil, why end
    i = i + 1
  end
  return files, kb
end

-- STEPS: 1 begun: what others write goes to both, 2 all read, 3 let go; cut: none (RAM); retry: again until nothing is left to read, else the card is used as ever
local function load_all(step)
  local why = native.md_sdram_begin()
  if why ~= nil then return nil, ffi.string(why) end
  local room = native.md_sdram_kb(1) * (1 - M.KeepFree)
  local size = native.md_sdram_hold("")
  if size > room then return nil, ("its file table of %s does not fit"):format(size_text(size)) end
  local ok, err = hold("", step)
  if not ok then return nil, err end
  -- (again until there is nothing left to read: a folder may be renamed as this goes on)
  for pass = 1, 5 do
    local files, kb = look(step)
    if not files then return nil, kb end
    if kb > room then
      return nil, ("its files take %s, and there is memory for %s"):format(size_text(kb), size_text(room))
    end
    progress = { total = kb, done = 0 }
    local read, first = 0, pass == 1
    for _, path in ipairs(files) do
      local n, bad, code = hold(path, step)
      -- (4, 5: removed since. 16: a script is writing it. Its own handle goes on, but nobody reads it after)
      if code == 16 and first then log.warn("%s: open, and left out", path) end
      if not n and code ~= 4 and code ~= 5 and code ~= 16 then return nil, bad end
      n = n or 0
      read = read + n
      progress.done = math.min(progress.done + n, kb)
      step()
    end
    if read == 0 then break end
  end
  why = native.md_sdram_let_go()
  if why ~= nil then return nil, ffi.string(why) end
  return true
end

function M.start(cfg)
  if not cfg.boot.sdram or native.md_sdram_state() == 2 then return end
  native.md_sdram_give_up()             -- (what a Lua that was reset had begun)
  local t0 = sched.now()
  sched.work(load_all, function(ran, ok, why)
    progress = {}
    if ran and ok then
      log("the SD card is let go: %s in RAM after %.1f s", size_text(native.md_sdram_kb(0)), (sched.now() - t0) / 1e6)
      return
    end
    native.md_sdram_give_up()
    fault.warn("sdram", "the SD card is not put in RAM (boot.sdram), and used as ever: " .. tostring(ran and why or ok))
  end)
end

function M.sync(done)
  if card.mode() ~= "normal" then return nil, ("read-only SD card (boot.mode %s)"):format(card.mode()) end
  local kb = native.md_sdram_kb(2)
  display.message("SD", kb > 0 and "Writing" or "All written", kb > 0 and size_text(kb) or "", card.ShowTime)
  return jobs.add { kind = "sync", where = "sdram", fn = function()
    for _ = 1, 3 do coroutine.yield("sync") end          -- (the display says so first)
    kb = native.md_sdram_kb(2)
    local t0 = sched.now()
    local why = native.md_sdram_sync()
    if why ~= nil then return nil, "not synced: " .. ffi.string(why) end
    if kb > 0 then log("synced: %s written to the SD card in %.1f s", size_text(kb), (sched.now() - t0) / 1e6) end
    return true
  end, done = function(ok, why)
    if not ok then
      display.message("SD", "Not written", (tostring(why):gsub("^not synced: ", "")), card.ShowTime)
    elseif kb > 0 then
      display.message("SD", "Written", size_text(kb), card.ShowTime)
    end
    if done then done(ok, why) end
  end }
end

return M
