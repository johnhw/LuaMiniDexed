-- filelist.lua: the files of a kind in a folder of the card, and in the folders in it.
--
--   filelist.read(dir, suffix, what)   their paths in dir ("pianos/grand.sf2"), by name, whatever
--                       the case; none if there is no such folder. what: who says, in Problems, that
--                       a name is too long or that a folder cannot be read. What a write cut short left (.md-tmp) is removed
--   filelist.title(path)               "pianos/grand_1.sf2": "grand 1"

local M = {}

M.MaxDepth = 3          -- folders in folders
M.MaxPath = 100

function M.read(dir, suffix, what)
  local fault, lfs = require "fault", require "lfs"
  local list = {}
  local cut = {}        -- (what a write or an upload that was cut short left. One that is being written is open, and stays)
  local tmp = require("datafile").Tmp
  local function scan(folder, prefix, depth)
    if lfs.attributes(folder, "mode") ~= "directory" then return end
    local ok, why = lfs.each(folder, function(name, attrs)
      local path = prefix .. name
      if name:sub(1, 1) == "." then return
      elseif attrs.mode == "directory" then
        if depth < M.MaxDepth then scan(folder .. "/" .. name, path .. "/", depth + 1) end
      elseif name:sub(-#tmp) == tmp then cut[#cut + 1] = folder .. "/" .. name
      elseif #name > #suffix and name:sub(-#suffix):lower() == suffix then
        if #path > M.MaxPath then fault.warn(what, path .. ": its name is too long") return end
        list[#list + 1] = path
      end
    end)
    if not ok then fault.warn(what, why) end
  end
  scan(dir, "", 0)
  for _, path in ipairs(cut) do os.remove(path) end
  table.sort(list, function(a, b) return a:lower() < b:lower() end)
  return list
end

function M.title(path) return (path:match("([^/]*)%.%w+$"):gsub("_", " ")) end

return M
