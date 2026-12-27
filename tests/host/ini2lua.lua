-- For ini2lua.sh. Arguments: the repository, then
--   settings FILE       the settings in FILE that are not as in
--                       src/config/minidexed.lua: "path = value", sorted
--   performances LIST   each file named in LIST is what perffile.serialize
--                       writes for it
--   boards              each board preset loads with no warning
-- lualint: globals print (what the modules print is kept; or left out)
local repo, what, file = arg[1], arg[2], arg[3]
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua"
package.preload.lfs = function() return {} end
package.preload.native = function() return { constants = {},
  md_voice_byte_max = function() return 127 end, md_op_ext_max = function() return 0 end } end

if what == "settings" then
  local function text(v)
    if type(v) ~= "table" then return type(v) == "string" and ("%q"):format(v) or tostring(v) end
    local keys, parts = {}, {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
      if type(a) == type(b) then return a < b end
      return type(a) == "number"
    end)
    for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. " = " .. text(v[k]) end
    return "{ " .. table.concat(parts, ", ") .. " }"
  end
  -- { [path] = text }, for each row of the schema: its default, or as the file has it
  local util = require "util"
  local function settings(path)
    local env = { platform = { Model = 4, MultiCore = true } }
    for _, row in ipairs(require("configschema").schema) do util.put(env, row[1], util.copy(row[3])) end
    setfenv(assert(loadfile(path)), env)()
    local out = {}
    for _, row in ipairs(require("configschema").schema) do
      out[row[1]] = text(util.lookup(env, row[1]))
    end
    return out
  end
  local default, now, paths = settings(repo .. "/src/config/minidexed.lua"), settings(file), {}
  for path in pairs(now) do paths[#paths + 1] = path end
  table.sort(paths)
  for _, path in ipairs(paths) do
    if now[path] ~= default[path] then print(path .. " = " .. now[path]) end
  end

elseif what == "performances" then
  local perffile, datafile = require "perffile", require "datafile"
  -- ini2lua.py writes a voice as hex, where MiniDexed writes a voice table
  require("patch").text = function() return nil end
  local count, failed = 0, 0
  for name in io.lines(file) do
    local text = datafile.read(name)
    local ok = perffile.serialize(perffile.load(name, 16), #perffile.run(text, name).tg) == text:match("^(.-\n}\n)")
    count = count + 1
    if not ok then
      failed = failed + 1
      print("FAILED: " .. name .. ": not as perffile.serialize writes it")
    end
  end
  print(("ini2lua: %d performances, %d not as MiniDexed writes them"):format(count, failed))
  os.exit(failed == 0 and count > 0 and 0 or 1)

elseif what == "boards" then
  local config = require "config"
  config.BoardDir = repo .. "/hwconfig/"
  local say, count, failed = print, 0, 0
  print = function() end        -- (the loader's log lines)
  for name in io.popen("cd '" .. repo .. "/hwconfig' && ls *.lua"):lines() do
    local path = os.tmpname()
    local f = io.open(path, "w")
    f:write(("board = %q\n"):format((name:gsub("%.lua$", ""))))
    f:close()
    config.load(path, { Model = 5, MinToneGenerators = 8, AllToneGenerators = 32,
                        DefToneGenerators = 32, MaxNotes = 32, DefaultNotes = 32, MultiCore = true })
    os.remove(path)
    count = count + 1
    if config.error or #config.warnings > 0 then
      failed = failed + 1
      say(("FAILED: board %s: %s"):format(name, config.error or table.concat(config.warnings, "; ")))
    end
  end
  say(("ini2lua: %d board presets, %d with warnings"):format(count, failed))
  os.exit(failed == 0 and count > 0 and 0 or 1)
end
