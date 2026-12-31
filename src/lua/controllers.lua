-- controllers.lua: controller files, SD:/controllers/NAME.lua: what is on a keyboard or a box of knobs, by plain
-- names. One is used by itself when that device is plugged in:
--
--   return {
--     usb = "Oxygen 61",               -- what the device calls itself (or a list: { "Oxygen 61", "Oxygen 49" })
--     about = "Knobs C1 to C8, and the nine faders",
--     feedback = true,                 -- it has LED rings or motor faders: the values go back to it, as they change
--     controls = {
--       knob1 = { cc = 20 },                             -- on any channel
--       knob2 = { cc = 21, channel = 1, mode = "relative" },     -- (or "offset": learn.lua's; none: absolute)
--       button1 = { cc = 50, button = true },            -- (it sends 127 and 0)
--       fader9 = { cc = 48, path = "reverb.size" },      -- this one's target, whatever the table says
--     },
--   }
--
-- What a name does is the setting midi.controls, one table for every device: knob1 to knob8 are macro1 to macro8,
-- fader1 to fader8 the TGs' volumes. A name that has nothing there, and no path, is as if it were not in the file.
-- What the owner has learnt (learn.lua) goes before a file, and a file before midi.cc. The serial input has no name:
-- midi.din_controller is its file's.
--
-- Feedback: the CC of each control goes back with its value as it is now (0-127), when something else has moved it: the
-- menus, another performance, another knob. Of what is learnt from the device too. On its channel, or the one it last sent
-- on. At most M.MostAtOnce each M.EveryMs, so that a slow controller is not overrun. What the control sends it shows already.
--
--   controllers.start(cfg)             reads the files
--   controllers.entry(ch, cc, device)  what learn.lua moves for that CC (its bind), or nil
--   controllers.file(device)           the file in use for a device: { file =, usb =, about = }, or nil
--   controllers.look()                 looks which devices are there that want their values back (M.LookMs)
--   controllers.make(usb [, done])     writes the file of a device, from what was learnt of it: its name, or nil and why.
--                                      One that is there goes to NAME.lua.bak first

local config = require "config"
local datafile = require "datafile"
local events = require "events"
local fault = require "fault"
local filelist = require "filelist"
local hooks = require "hooks"
local inputnames = require "inputnames"
local native = require "native"
local sched = require("sched").own
local targets = require "targets"
local util = require "util"
local log = util.logger "controllers"

local M = {}

M.Folder = "SD:/controllers"
M.LookMs = 2000
M.EveryMs = 50
M.MostAtOnce = 8
M.Serial = "ttyS1"

local Modes = { absolute = true, relative = true, offset = true }
local files = {}                -- { file =, usb = { names, in capitals }, about =, controls =, map = [ch * 128 + cc] (ch 0: any) }
local by_usb, by_name = {}, {}  -- [a device's name in capitals], [a file's name, in capitals, with no .lua] = its file
local serial                    -- the serial input's, or nil

-- What the names do: the setting, and what it says nothing of as ever
local Ever = config.row("midi.controls")[3]
local function table_now()
  local does = {}
  for name, path in pairs(Ever) do does[name] = path end
  for name, path in pairs(config.get("midi.controls") or {}) do does[name] = path or nil end
  return does
end

-- Its CCs and what they move now (midi.controls may have changed)
local function bind(f)
  local learn, does = require "learn", table_now()
  f.map = {}
  for name, c in pairs(f.controls) do
    local path = c.path or does[name]
    if path then
      local e, why = learn.bind(path, path, c.mode)
      if e then
        e.button = c.button
        f.map[(c.channel or 0) * 128 + c.cc] = e
      elseif path ~= Ever[name] then            -- (fader8 with four TGs is no mistake)
        fault.warn("controllers", ("%s: %s: %s"):format(f.file, name, why))
      end
    end
  end
end

local function whole(v, from, to) return type(v) == "number" and v % 1 == 0 and v >= from and v <= to end

-- What is wrong with a control, or nil
local function wrong(name, c)
  if type(name) ~= "string" or type(c) ~= "table" then return "not a name and { cc = }" end
  if not whole(c.cc, 0, 119) then return "cc: 0-119" end
  if c.channel ~= nil and not whole(c.channel, 1, 16) then return "channel: 1-16, or none for any" end
  if c.mode ~= nil and not Modes[c.mode] then return "mode: absolute, relative or offset" end
  if c.path ~= nil and type(c.path) ~= "string" then return "path: a target's name" end
end

local function read(file, dir)
  local text, why = datafile.read(dir .. "/" .. file)
  local t
  if text then t, why = datafile.run(text, file, {}) end
  if t and type(t.controls) ~= "table" then t, why = nil, "no controls = { ... }" end
  if not t then return nil, tostring(why) end
  local f = { file = file, names = t.usb, usb = {}, about = type(t.about) == "string" and t.about or nil,
              feedback = t.feedback == true or nil, controls = {} }
  for _, usb in ipairs(type(t.usb) == "table" and t.usb or { t.usb }) do
    if type(usb) == "string" then f.usb[#f.usb + 1] = usb:upper() end
  end
  for name, c in pairs(t.controls) do
    local bad = wrong(name, c)
    if bad then
      fault.warn("controllers", ("%s: %s: %s"):format(file, tostring(name), bad))
    else
      f.controls[name] = { cc = c.cc, channel = c.channel, mode = c.mode, path = c.path, button = c.button == true or nil }
    end
  end
  return f
end

local function choose_serial()
  local name = config.get("midi.din_controller")
  serial = name ~= "" and by_name[name:gsub("%.[Ll][Uu][Aa]$", ""):upper()] or nil
  if name ~= "" and not serial then fault.warn("controllers", ("midi.din_controller: no %s/%s.lua"):format(M.Folder, name)) end
end

function M.start()
  files, by_usb, by_name = {}, {}, {}
  local dirs = { M.Folder }
  for _, d in ipairs(require("stick").dirs("controllers")) do dirs[#dirs + 1] = d.path end
  for _, dir in ipairs(dirs) do for _, file in ipairs(filelist.read(dir, ".lua", "controllers")) do
    local f, why = read(file, dir)
    if f then
      bind(f)
      files[#files + 1] = f
      local name = file:gsub("%.%w+$", ""):upper()
      by_name[name] = by_name[name] or f        -- (the card's before a USB drive's)
      for _, usb in ipairs(f.usb) do
        if by_usb[usb] then log.warn("%s: %s has that device already", file, by_usb[usb].file) end
        by_usb[usb] = by_usb[usb] or f
      end
    else
      fault.warn("controllers", ("%s: %s"):format(file, why))
    end
  end end
  choose_serial()
  if #files > 0 then log("%d files", #files) end
  M.look()
end

local capitals = {}             -- [a device's name] = in capitals (asked with each CC: no garbage)
function M.file(device)
  if device == M.Serial then return serial end
  local usb = inputnames.product(device)
  if not usb then return nil end
  local name = capitals[usb]
  if not name then
    name = usb:upper()
    capitals[usb] = name
  end
  return by_usb[name]
end

function M.entry(ch, cc, device)
  if #files == 0 then return nil end
  local f = M.file(device)
  return f and (f.map[ch * 128 + cc] or f.map[cc])
end

-- The same by the device's name (nil: another input's)
function M.of_usb(ch, cc, usb)
  local f = usb and by_usb[usb:upper()]
  return f and (f.map[ch * 128 + cc] or f.map[cc]) or nil
end

---------------------------------------------------------------------------
-- Feedback

local back = {}                 -- { device =, ch =, any = (on any channel), cc =, t = its target, last = what the device has }
local ticking                   -- the task, while there is one

local function heard(ch, cc, value, msg)
  for _, k in ipairs(back) do
    if k.cc == cc and k.device == msg.device and (k.ch == ch or k.any) then k.ch, k.last = ch, value end
  end
end

local at = 0
local function give()
  local sent = 0
  for _ = 1, #back do
    at = at % #back + 1
    local k = back[at]
    local v = targets.position(k.t)
    -- (a value set by a CC may read as one less or more, rounded: that is no change)
    if v and (k.last == nil or math.abs(v - k.last) > 1 or v ~= k.last and (v == 0 or v == 127)) then
      k.last = v
      require("midi").send(k.device, string.char(0xB0 + k.ch - 1, k.cc, v))
      sent = sent + 1
      if sent >= M.MostAtOnce then return end
    end
  end
end

function M.look()
  local list, was = {}, {}
  for _, k in ipairs(back) do was[k.device .. ":" .. k.cc .. ":" .. (k.any and 0 or k.ch) .. ":" .. k.t.path] = k end
  local function add(device, x, path)
    local t = path and targets.find(path)
    if not t or targets.position(t) == nil then return end      -- (the mod wheel, a pedal: nothing to show)
    local k = was[device .. ":" .. x.cc .. ":" .. (x.channel or 0) .. ":" .. path]
    list[#list + 1] = k or { device = device, ch = x.channel or 1, any = x.channel == nil, cc = x.cc, t = t }
  end
  local wanted = false
  for _, f in ipairs(files) do wanted = wanted or f.feedback end
  if wanted then
    local learnt = require("learn").list()
    for _, device in ipairs(events.devices()) do
      local f = M.file(device)
      if f and f.feedback and (device == M.Serial or native.md_device_present(device) ~= 0) then
        local usb, own = inputnames.product(device), {}
        for _, x in ipairs(learnt) do
          if x.usb == usb then
            own[x.cc] = true
            add(device, x, x.path)
          end
        end
        local does = table_now()
        for name, x in pairs(f.controls) do if not own[x.cc] then add(device, x, x.path or does[name]) end end
      end
    end
  end
  back = list
  if #back > 0 and not ticking then
    ticking = sched.every(M.EveryMs, give)
    hooks.on("midi.cc", heard, { name = "controllers", owner = false })
  elseif #back == 0 and ticking then
    sched.cancel(ticking)
    ticking = nil
    hooks.off("midi.cc", "controllers", false)
  end
end

-- The names for what was learnt: a knob whose target the table has is that one (macro3: knob3); the others are the first
-- that are free, by their CCs. A target that the table does not give the name goes with it
-- (was: the file's that there is: what it has beside them stays)
local function named(list, was)
  local does, name_of, used, controls = table_now(), {}, {}, {}
  for name, c in pairs(was) do
    local again = false
    for _, x in ipairs(list) do again = again or x.cc == c.cc and (c.channel or x.channel) == x.channel end
    if not again then controls[name], used[name] = c, true end
  end
  for name, path in pairs(does) do name_of[path] = name end
  local function put(name, x)
    used[name] = true
    controls[name] = { cc = x.cc, channel = x.channel, mode = x.mode, button = x.button,
                       path = does[name] ~= x.path and x.path or nil }
  end
  local rest = {}
  for _, x in ipairs(list) do
    local name = name_of[x.path]
    if name and not used[name] then put(name, x) else rest[#rest + 1] = x end
  end
  for _, x in ipairs(rest) do
    local kind, n = x.button and "button" or "knob", 1
    while used[kind .. n] or does[kind .. n] do n = n + 1 end
    put(kind .. n, x)
  end
  return controls
end

function M.make(usb, done)
  local list = {}
  for _, x in ipairs(require("learn").list()) do if x.usb == usb then list[#list + 1] = x end end
  if #list == 0 then return nil, "nothing learnt of it" end
  local was = by_usb[usb:upper()]
  local file = was and was.file or usb:gsub("[^%w%-]+", "_"):gsub("^_+", ""):gsub("_+$", "") .. ".lua"
  if file == ".lua" then file = "controller.lua" end
  local path = M.Folder .. "/" .. file
  local text = "-- A controller file (controllers.lua): what is on this device. Made from what MIDI learn had\nreturn "
    .. datafile.serialize({ usb = was and was.names or usb, about = was and was.about, feedback = was and was.feedback, controls = named(list, was and was.controls or {}) }, "") .. "\n"
  local lfs = require "lfs"
  if not lfs.attributes(M.Folder) then
    local ok, why = lfs.mkdir(M.Folder)
    if not ok then return nil, why end
  end
  local old = datafile.read(path)
  if old then
    local ok, why = datafile.write(path .. ".bak", old)
    if not ok then return nil, why end
  end
  local ok, why = datafile.write(path, text)
  if not ok then return nil, why end
  M.start()
  if done then done(file) end
  return file
end

-- (one that comes over FTP is used from then on)
hooks.on("file.changed", function(path)
  if path:sub(1, #M.Folder + 1):lower() == M.Folder:lower() .. "/" and path:lower():match("%.lua$") then M.start() end
end, { name = "controllers", owner = false })
config.on_change("midi.controls", function()
  for _, f in ipairs(files) do bind(f) end
  M.look()
end)
config.on_change("midi.din_controller", function()
  choose_serial()
  M.look()
end)
hooks.on("storage.changed", function() M.start() end, { name = "controllers", owner = false })
hooks.on("performance.applied", function() M.look() end, { name = "controllers", owner = false })
hooks.on("learn.learnt", function() sched.after(0, M.look) end, { name = "controllers", owner = false })
sched.every(M.LookMs, function() if #files > 0 then M.look() end end)

return M
