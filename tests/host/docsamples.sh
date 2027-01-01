#!/bin/bash
#
# The documentation's examples work, and the menus it describes are those there are:
#   - each ```lua block of docs/, README.md and examples/ is Lua (a script, or lines of a performance)
#   - each that sets settings is taken by config.lua, on a Pi 3, 4 and 5, with no word of a wrong one
#   - each item of the menus (menu/layout.lua, the core's dx7menus.lua, and those that modules add) is named in
#     docs/configuring.md, The menus: the top menu, a TG's, and those they open, but not a voice's parameters
# Exit status 0 if so.
#
# Usage: tests/host/docsamples.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
. "$HOST/luajit.sh"
cd "$REPO" || exit 1
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
cat > "$T/docsamples.lua" <<'LUA'
package.path = "src/lua/?.lua;src/cores/dexed/lua/?.lua;" .. package.path
local said, bad = {}, 0
package.preload.lfs = function() return { attributes = function() end, absent = function() return true end, dir = function() return function() end end } end
package.preload.fault = function()
  return { warn = function(where, text) said[#said + 1] = where .. ": " .. tostring(text) end,
           call = function(_, fn, ...) return fn(...) end }
end
local say = print
print = function(...) said[#said + 1] = table.concat({ ... }, " ") end
local config, schema = require "config", require "configschema"
config.BoardDir = "hwconfig"
local function no(text) bad = bad + 1 say("FAILED: " .. text) end
local function read(path) local f = assert(io.open(path)) local s = f:read("*a") f:close() return s end

local sections = {}
for _, s in ipairs(schema.sections) do sections[s[1]] = true end
-- What a sample may be told: the text beside it says so (an ST7789's pins are the default knob's)
local Expected = { "pin %d+ is used by SPI 0" }
local function told()
  for _, text in ipairs(said) do
    local fine = false
    for _, p in ipairs(Expected) do fine = fine or text:find(p) end
    if not fine then return text end
  end
end

local blocks, settings = 0, 0
for i = 2, #arg do
  local text, at = read(arg[i]), 1
  while true do
    local from, to, body = text:find("\n *```lua\n(.-)\n *```", at)
    if not from then break end
    at, blocks = to, blocks + 1
    local where = ("%s:%d"):format(arg[i], select(2, text:sub(1, from + 1):gsub("\n", "")) + 1)
    if not (loadstring(body) or loadstring("return {" .. body .. "\n}")) then
      no(where .. ": " .. select(2, loadstring(body)))
    end
    local sets = false                          -- (a line "section.name = ", "section = {" or "section.name[...] =")
    for line in body:gmatch("[^\n]+") do
      local name = line:match("^([%w_]+)[%w_.]*%s*=") or line:match("^([%w_]+)%.[%w_.]+%[.-%]%s*=")
      sets = sets or name and sections[name]
    end
    if sets and not body:find("require", 1, true) then
      settings = settings + 1
      local f = assert(io.open(arg[1], "w"))
      f:write(body) f:close()
      for _, model in ipairs { 3, 4, 5 } do
        said = {}
        local ok, why = pcall(config.load, arg[1], { Model = model, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true,
          ThruRoutes = 32, MaxEncoders = 16, MaxPanes = 16, BlockFrames = 64 })
        local word = not ok and tostring(why) or told()
        if word then no(("%s: on a Pi %d: %s"):format(where, model, word)) end
      end
    end
  end
end

-- The menus' items, by name, from the tables' own text
local items = {}
local function gather(path, from, to)
  local text = read(path)
  local first = assert(text:find(from, 1, true), path .. ": no " .. from)
  for name in text:sub(first, assert(text:find(to, first, true), path .. ": no " .. to)):gmatch('{%s+"([^"]+)", [@"{m]') do
    items[name] = path
  end
end
gather("src/lua/menu/layout.lua", "\n  main = { wrap = true,", "\n}\n")
gather("src/cores/dexed/lua/dx7menus.lua", "\n  M.insert(Menus.tg,", "\n  -- An operator's TX81Z items")
for _, x in ipairs { { "src/lua/record.lua", "submenu_item%(\"([^\"]+)\"" }, { "src/lua/record.lua", "command_item { name = \"([^\"]+)\"" },
                     { "src/lua/tempo.lua", "target_item%(\"([^\"]+)\"" }, { "src/lua/tempo.lua", "value_item {%s+name = \"([^\"]+)\"" },
                     { "src/lua/coreasked.lua", "{ \"(Library)\", menu" } } do
  local n = 0
  for name in read(x[1]):gmatch(x[2]) do items[name], n = x[1], n + 1 end
  if n == 0 then no(x[1] .. ": no menu item found") end
end
local menus = assert(read("docs/configuring.md"):match("\n### The menus\n(.-)\n### "), "no section The menus")
local count = 0
for name, path in pairs(items) do
  count = count + 1
  if not menus:lower():find(name:lower(), 1, true) then no(("%s: the menu item %s is not in docs/configuring.md, The menus"):format(path, name)) end
end
-- The example of a startup.lua takes out what it says
do
  local menus = setmetatable({}, { __index = function(t, name)
    local out = {}
    local body = assert(read("src/lua/menu/layout.lua"):match("\n  " .. name .. " = {(.-)\n  }"), name)
    for item, screen, param in body:gmatch('{ "([^"]+)", "(@[^"]+)",? ?"?([%w_]*)') do out[#out + 1] = { item, screen, param } end
    t[name] = out
    return out
  end })
  local gone = {}
  package.loaded["menu.layout"] = { Menus = menus, remove = function(list, what)
    for i, x in ipairs(list) do
      if x[2] == what or x[2] .. " " .. x[3] == what then gone[#gone + 1] = table.remove(list, i)[1] return true end
    end
    no("examples/startup/classroom.lua: no item " .. what)
  end }
  dofile "examples/startup/classroom.lua"
  if table.concat(gone, ", ") ~= "Overwrite, Use at start, SD Card" then no("classroom.lua took out " .. table.concat(gone, ", ")) end
end
if blocks < 80 or settings < 30 or count < 60 then no("too few found") end
say(("docsamples: %d samples, %d of settings, %d menu items: %d wrong"):format(blocks, settings, count, bad))
os.exit(bad == 0 and 0 or 1)
LUA
"$LUAJIT" "$T/docsamples.lua" "$T/minidexed.lua" README.md docs/*.md examples/README.md examples/scripts/README.md
