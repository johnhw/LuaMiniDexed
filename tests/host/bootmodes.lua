-- See bootmodes.sh. Arguments: the repository; a scratch folder
-- lualint: globals print (what the modules print is kept; or left out)
local repo, dir = arg[1], arg[2]
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua"
package.preload.fault = function() return { warn = function() end } end
local write_out = io.write
print = function() end
local config = require "config"
local modes = require "bootmodes"

local failed = 0
local function check(label, ok)
  if not ok then
    failed = failed + 1
    io.stderr:write("bootmodes: " .. label .. ": FAILED\n")
  end
end
local function read(path)
  local f = assert(io.open(repo .. "/" .. path, "rb"))
  local text = f:read("*a")
  f:close()
  return text
end
local function quoted(text)
  local out = {}
  for name in text:gmatch('"([^"]*)"') do out[#out + 1] = name end
  return table.concat(out, " ")
end

-- The names, everywhere the same
local names = table.concat(modes.names(), " ")
local cpp = quoted(read("src/support/bootmode.cpp"):match("Names%[%] = (%b{})"))
check("bootmode.cpp's names: " .. cpp, cpp == names .. " unknown")
local enum = read("src/support/bootmode.h"):match("enum TMode (%b{})"):gsub("%W+", " "):lower()
check("bootmode.h's enum: " .. enum, enum == " " .. names:gsub("-", "") .. " unknown ")
check("the schema's choices", table.concat(config.row("boot.mode").choices, " ") == names)
check("deploy.py", quoted(read("tools/deploy.py"):match('"mode".-choices=(%b[])')) == names)
check("lua-sysex.py", quoted(read("tools/lua-sysex.py"):match("MODES = (%b[])")) == names)
local actions = read("src/lua/actions.lua")
for _, name in ipairs(modes.names()) do
  check("an action for " .. name, actions:find(('reboot_%s = function() card.reboot("%s") end'):format(name:gsub("-", "_"), name), 1, true))
end

-- The capabilities: settings that are there, and used
local known, asked = {}, {}
for _, c in ipairs(modes.Capabilities) do known[c[1]] = c end
for name in read("src/core/config.h"):gmatch('"boot%.has%.([%w_]+)"') do asked[name] = "config.h" end
local list = assert(io.popen(("grep -rhoE 'config\\.has\\(\"[a-z_]+\"\\)' '%s/src/lua'"):format(repo)))
for name in list:read("*a"):gmatch('"([%w_]+)"') do asked[name] = "Lua" end
list:close()
for name, where in pairs(asked) do check(where .. "'s " .. name, known[name]) end
for _, c in ipairs(modes.Capabilities) do
  check(c[1] .. ": nothing asks for it", c.off or asked[c[1]] or c[1] == "card")
  for path, value in pairs(c.off or {}) do
    check(path .. ": a setting", config.row(path))
    config.current, config.loaded = config.resolve({}), config.resolve({})
    check(path .. ": its value", value == modes.None or config.set(path, value))
  end
end

-- The documentation's table: a column a mode, "off" where it is without
local rows = 0
for line in read("docs/configuring.md"):match("### Read%-only, iron and lockdown.-\n### "):gmatch("[^\n]+") do
  local name = line:match("^| .-<!%-%- ([%w_ ]+) %-%->")
  if name then
    rows = rows + 1
    local cells = {}
    for cell in line:gmatch("|([^|]*)") do cells[#cells + 1] = cell end
    for one in name:gmatch("%S+") do
      check("the docs' " .. one, known[one])
      known[one] = nil
      for i, mode in ipairs(modes.names()) do
        check(("the docs: %s, %s"):format(one, mode), (cells[i + 1]:find("off", 1, true) == nil) == modes.has(mode)[one])
      end
    end
  end
end
check("the docs' table", rows > 0)
for name in pairs(known) do check("the docs' table has no " .. name, false) end

-- What each comes to: all asked for, in the file and (network.ftp, the display, whose value held
-- is the default, which a board's stands over) by a board
config.File, config.LastGood = dir .. "/minidexed.lua", dir .. "/last.lua"
config.BoardDir = dir
local function put(name, text)
  local f = assert(io.open(dir .. "/" .. name, "wb"))
  f:write(text)
  f:close()
end
put("full.lua", [[network = { enabled = true, ftp = true, telnet = true }
display.type = "ssd1306"
controls.buttons = { { pin = 5, click = "home" } }
fault_led.pin = 12]])
local function load(mode, safe)
  put("minidexed.lua", ([[board = "full"
boot.mode = %q
network.osc = true
record.mode = "loop"
sound = { device = "i2s", also_hdmi = true }
midi_led.pin = 13
reset_button.pin = 6
gamepad.enabled = true
debug = { demo = true, pinsafe = true, walkthrough = true }
lua.restore_modules = true
midi.thru = { { from = "umidi1", to = "ttyS1" } }]]):format(mode))
  return assert(config.load(config.File, { Model = 4, AllToneGenerators = 64, MaxNotes = 64,
    MultiCore = true, SafeLevel = safe or 0 }))
end
for _, mode in ipairs(modes.names()) do
  for safe = 0, 3 do
    local c, has = load(mode, safe), modes.has(mode)
    local label = ("%s, safe level %d"):format(mode, safe)
    check(label .. ": its number", modes.names()[c.boot.mode_id + 1] == mode and c.boot.mode == mode)
    for path, value in pairs(modes.held(mode)) do
      local v = config.get(path)
      if value == modes.None then value = nil end
      check(("%s: %s is %s"):format(label, path, tostring(v)), type(value) == "table" and next(v) == nil or v == value)
    end
    if safe == 0 then
      check(label .. ": the rest as asked for", c.network.enabled == has.network and c.network.ftp == has.ftp
        and (c.display.type == "ssd1306") == has.display and (c.controls.buttons[1] ~= nil) == has.controls
        and (c.midi_led.pin == 13) == has.leds and (c.fault_led.pin == 12) == has.leds
        and (c.record.mode == "loop") == has.record and c.sound.also_hdmi == has.screen and c.lua.scripts == has.scripts)
      check(label .. ": what every mode keeps", c.sound.device == "i2s" and c.reset_button.pin == 6
        and c.midi.thru[1] and c.midi.cc[74] == "cutoff" and c.controls.guard)
    end
    for name in pairs(has) do check(label .. ": has " .. name, config.has(name) == has[name]) end
  end
end
check("none of that name: it has it", config.has("no such thing"))

-- The two lockdowns, in words: a capability added later is off in both until it is named there
check("lockdown has", table.concat((function()
  local out = {}
  for _, c in ipairs(modes.Capabilities) do if modes.has("lockdown")[c[1]] then out[#out + 1] = c[1] end end
  return out
end)(), " ") == "controls menus display leds console")
check("headless-lockdown has nothing", #modes.missing("headless-lockdown") == #modes.Capabilities)

write_out(("bootmodes: %s\n"):format(failed == 0 and "the table, C++, the tools and the docs agree" or failed .. " failed"))
os.exit(failed == 0 and 0 or 1)
